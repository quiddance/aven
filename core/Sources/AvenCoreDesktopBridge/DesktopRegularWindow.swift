import AvenCore
import Foundation

private enum DesktopSelectedCloseAction: Int32 {
    case unavailable = -1, none, window, commandBar, library, tab
}

public typealias DesktopTabLoaded =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>) -> Int32

private func visitCloseWorkspace(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ visit: (Workspace) -> Void
) {
    guard let handle else { return }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    var window: UUID?
    if let child {
        let source = DesktopRegularWindow.fromHandle(child)
        guard source.owner === owner else { return }
        window = source.id
    }
    owner.visitSnapshot(in: window, visit)
}

@c(aven_core_workspace_matches_opener)
public func desktopMatchesOpener(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?,
    _ tab: UnsafePointer<CChar>?, _ opener: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let tab = closeUUID(tab), let opener = closeUUID(opener) else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.flatMap(owner.regularWindow(for:))
    guard child == nil || window != nil else { return 0 }
    return owner.matchesOpener(for: tab, opener: opener, in: window?.id) ? 1 : 0
}

@c(aven_core_workspace_selected_close_action)
public func desktopSelectedCloseAction(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ expectedTab: UnsafePointer<CChar>?,
    _ commandBar: Int32, _ library: Int32
) -> Int32 {
    guard commandBar == 0 || commandBar == 1, library == 0 || library == 1 else {
        return DesktopSelectedCloseAction.unavailable.rawValue
    }
    var expected: UUID?
    if let expectedTab {
        guard let id = closeUUID(expectedTab) else { return DesktopSelectedCloseAction.unavailable.rawValue }
        expected = id
    }
    var result = DesktopSelectedCloseAction.unavailable
    visitCloseWorkspace(handle, child) { workspace in
        guard let index = workspace.spaceIndex(workspace.selectedSpaceID),
            workspace.spaces[index].selectedTabID == expected,
            expected.map({ workspace.tabLocation($0) != nil }) ?? true
        else { return }
        switch SelectedCloseAction.resolve(
            releaseNotes: false, commandBar: commandBar != 0, library: library != 0,
            selectedTab: expected, canCloseWindow: true)
        {
        case .window: result = .window
        case .commandBar: result = .commandBar
        case .library: result = .library
        case .tab: result = .tab
        case .none, .releaseNotes: result = .none
        }
    }
    return result.rawValue
}

@c(aven_core_workspace_has_open_tabs)
public func desktopHasOpenTabs(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ excluding: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ isLoaded: DesktopTabLoaded?
) -> Int32 {
    guard let isLoaded else { return -1 }
    var excluded: UUID?
    if let excluding {
        guard let id = closeUUID(excluding) else { return -1 }
        excluded = id
    }
    var result: Int32 = -1
    visitCloseWorkspace(handle, child) { workspace in
        var valid = true
        let hasOpen = workspace.hasOpenTabs(excluding: excluded) { id in
            let loaded = id.uuidString.withCString { isLoaded(context, $0) }
            if loaded != 0 && loaded != 1 { valid = false }
            return loaded == 1
        }
        if valid { result = hasOpen ? 1 : 0 }
    }
    return result
}

@c(aven_core_workspace_get_primary_window_placement)
public func getDesktopPrimaryWindowPlacement(
    _ handle: UnsafeMutableRawPointer?, _ x: UnsafeMutablePointer<Double>?, _ y: UnsafeMutablePointer<Double>?,
    _ width: UnsafeMutablePointer<Double>?, _ height: UnsafeMutablePointer<Double>?
) -> Int32 {
    guard let handle, let x, let y, let width, let height,
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot
    else { return WorkspaceStatus.invalid.rawValue }
    guard workspace.preferences?.restoreSession != false, let placement = workspace.primaryWindowPlacement
    else { return WorkspaceStatus.unsupported.rawValue }
    guard placement.isUsableDesktopPlacement else { return WorkspaceStatus.invalid.rawValue }
    x.pointee = placement.x
    y.pointee = placement.y
    width.pointee = placement.width
    height.pointee = placement.height
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_workspace_set_primary_window_placement)
public func setDesktopPrimaryWindowPlacement(
    _ handle: UnsafeMutableRawPointer?, _ x: Double, _ y: Double, _ width: Double, _ height: Double,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let placement = WindowPlacement(x: x, y: y, width: width, height: height)
    let result: WorkspaceStatus
    do {
        guard let handle, placement.isUsableDesktopPlacement else { throw WorkspaceStatus.invalid }
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try workspace.savePrimaryWindowPlacement(placement)
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}

extension WindowPlacement {
    var isUsableDesktopPlacement: Bool {
        let right = x + width
        let bottom = y + height
        return x.isFinite && y.isFinite && right.isFinite && bottom.isFinite && right > x && bottom > y
    }
}

final class DesktopRegularWindow {
    private(set) weak var owner: DesktopWorkspace?
    let id: UUID
    let restorationID: UUID

    init(owner: DesktopWorkspace, id: UUID, restorationID: UUID? = nil) {
        self.owner = owner
        self.id = id
        self.restorationID = restorationID ?? id
    }

    deinit { owner?.closeRegularWindow(id) }

    static func fromHandle(_ handle: OpaquePointer) -> DesktopRegularWindow {
        Unmanaged<DesktopRegularWindow>.fromOpaque(UnsafeRawPointer(handle)).takeUnretainedValue()
    }
}

func restorableRegularWindowStates(_ workspace: Workspace) -> [RegularWindowState] {
    var seen: Set<UUID> = []
    // Match Aven's existing regular-window restoration order and duplicate policy.
    return (workspace.regularWindowStates ?? []).prefix(32).filter { seen.insert($0.id).inserted }
}

public typealias DesktopRegularWindowLayoutVisitor =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<Double>?, Int32) -> Void

@c(aven_core_workspace_visit_saved_regular_windows)
public func visitDesktopSavedRegularWindows(
    _ workspace: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopRegularWindowLayoutVisitor?
) -> Int32 {
    guard let workspace, let visitor else { return WorkspaceStatus.invalid.rawValue }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    var result = WorkspaceStatus.invalid
    owner.visitSnapshot { snapshot in
        guard snapshot.preferences?.restoreSession != false else { result = .unsupported; return }
        let records = restorableRegularWindowStates(snapshot)
        func emit(_ id: String?, _ placement: WindowPlacement?, _ flags: Int32) {
            let visit: (UnsafePointer<CChar>?) -> Void = { value in
                if let placement, placement.isUsableDesktopPlacement {
                    [placement.x, placement.y, placement.width, placement.height].withUnsafeBufferPointer {
                        visitor(context, value, $0.baseAddress, flags)
                    }
                } else {
                    visitor(context, value, nil, flags)
                }
            }
            if let id { id.withCString(visit) } else { visit(nil) }
        }
        emit(
            nil, snapshot.primaryWindowPlacement, 1 | (snapshot.primaryWindowHidden == true && !records.isEmpty ? 2 : 0)
        )
        for record in records { emit(record.id.uuidString, record.placement, 0) }
        result = .ok
    }
    return result.rawValue
}

@c(aven_core_workspace_regular_window_sidebar_action)
public func desktopRegularWindowSidebarAction(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?, _ kind: Int32,
    _ item: UnsafePointer<CChar>?, _ anchor: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        guard let workspace, let space = closeUUID(space),
            let itemText = item.map({ String(validatingCString: $0) }) ?? "",
            let anchorText = anchor.map({ String(validatingCString: $0) }) ?? ""
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let source = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = source.id
        }
        let item = itemText.isEmpty ? nil : UUID(uuidString: itemText)
        let anchor = anchorText.isEmpty ? nil : UUID(uuidString: anchorText)
        guard itemText.isEmpty || item != nil, anchorText.isEmpty || anchor != nil
        else { throw WorkspaceStatus.invalid }
        try owner.regularSidebarAction(in: window, expectedSpace: space, kind: kind, item: item, anchor: anchor)
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}

@c(aven_core_workspace_duplicate_tab_in_window)
public func desktopDuplicateTabInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?, _ operation: Int32, _ address: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ resolvedProfile: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    resolvedProfile?.pointee = nil
    do {
        guard let workspace, let space = closeUUID(space), let tab = closeUUID(tab),
            operation == 0 || operation == 1, let resolvedProfile
        else { throw WorkspaceStatus.invalid }
        let expectedURL = address.flatMap { String(validatingCString: $0) }
        let expectedProfile = closeUUID(profile)
        guard operation == 0 ? address == nil && profile == nil : expectedURL != nil && expectedProfile != nil
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let source = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = source.id
        }
        let result = try owner.duplicateTab(
            in: window, expectedSpace: space, tab: tab, expectedURL: expectedURL,
            expectedProfile: expectedProfile, commit: operation == 1)
        resolvedProfile.pointee = copyString(result.profile.uuidString)
        outcome(.ok, status: status, error: error)
        return copyString(result.value)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_regular_window_pinned_return_url)
public func desktopRegularWindowPinnedReturnURL(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?,
    _ space: UnsafePointer<CChar>?, _ tab: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let workspace, let spaceID = closeUUID(space), let tabID = closeUUID(tab) else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    var window: UUID?
    if let child {
        guard let source = owner.regularWindow(for: child) else { return nil }
        window = source.id
    }
    var result: UnsafeMutablePointer<CChar>?
    owner.visitSnapshot(in: window) { snapshot in
        if let destination = desktopPinnedReturnURL(in: snapshot, spaceID: spaceID, tabID: tabID) {
            result = copyString(destination)
        }
    }
    return result
}

@c(aven_core_workspace_return_unloaded_pin_in_window)
public func returnDesktopUnloadedPinInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?, _ expectedURL: UnsafePointer<CChar>?, _ destination: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let workspace, let space = closeUUID(space), let tab = closeUUID(tab),
            let expectedURL, let expectedURL = String(validatingCString: expectedURL),
            let destination, let destination = String(validatingCString: destination), let profile = closeUUID(profile)
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        try owner.returnUnloadedPin(
            in: window, expectedSpace: space, tab: tab, expectedURL: expectedURL,
            expectedDestination: destination, profile: profile)
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

@c(aven_core_regular_window_restore)
public func restoreDesktopRegularWindow(
    _ workspace: UnsafeMutableRawPointer?, _ savedID: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> OpaquePointer? {
    do {
        guard let workspace, let savedID = closeUUID(savedID) else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        let window = try owner.restoreRegularWindow(savedID)
        outcome(.ok, status: status, error: error)
        return OpaquePointer(Unmanaged.passRetained(window).toOpaque())
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_save_regular_window_layout)
public func saveDesktopRegularWindowLayout(
    _ workspace: UnsafeMutableRawPointer?, _ handles: UnsafePointer<OpaquePointer?>?,
    _ framePresent: UnsafePointer<Int32>?, _ frames: UnsafePointer<Double>?, _ count: Int32,
    _ primaryFrame: UnsafePointer<Double>?, _ primaryHidden: Int32,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        guard let workspace, count >= 0, primaryHidden == 0 || primaryHidden == 1 else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        guard Int(count) == owner.regularWindowCount, !Int(count).multipliedReportingOverflow(by: 4).overflow,
            count == 0 || (handles != nil && framePresent != nil && frames != nil)
        else { throw WorkspaceStatus.invalid }
        func placement(_ values: UnsafePointer<Double>) -> WindowPlacement {
            WindowPlacement(x: values[0], y: values[1], width: values[2], height: values[3])
        }
        var windows: [(DesktopRegularWindow, WindowPlacement?)] = []
        for index in 0..<Int(count) {
            guard let handle = handles?[index], let window = owner.regularWindow(for: handle),
                let present = framePresent?[index], present == 0 || present == 1
            else { throw WorkspaceStatus.invalid }
            var frame: WindowPlacement?
            if present == 1 {
                guard let frames else { throw WorkspaceStatus.invalid }
                frame = placement(frames.advanced(by: 4 * index))
            }
            windows.append((window, frame))
        }
        try owner.saveRegularWindowLayout(
            windows, primaryFrame: primaryFrame.map(placement), primaryHidden: primaryHidden == 1)
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}

@c(aven_core_workspace_regular_window_page_host)
public func desktopRegularWindowPageHost(
    _ workspace: UnsafeMutableRawPointer?, _ tab: UnsafePointer<CChar>?,
    _ handles: UnsafePointer<OpaquePointer?>?, _ count: Int32,
    _ visible: UnsafePointer<Int32>?, _ focusedIndex: Int32, _ hostIndex: UnsafeMutablePointer<Int32>?
) -> Int32 {
    hostIndex?.pointee = -1
    do {
        guard let workspace, let tab = closeUUID(tab), let hostIndex, count >= 0 else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        guard Int(count) == owner.regularWindowCount, !Int(count).addingReportingOverflow(1).overflow,
            let visible, count == 0 || handles != nil, focusedIndex >= -1, focusedIndex <= count
        else { throw WorkspaceStatus.invalid }
        var windows: [DesktopRegularWindow] = []
        for index in 0..<Int(count) {
            guard let handle = handles?[index], let window = owner.regularWindow(for: handle) else {
                throw WorkspaceStatus.invalid
            }
            windows.append(window)
        }
        var visibility: [Bool] = []
        for index in 0...Int(count) {
            guard visible[index] == 0 || visible[index] == 1 else { throw WorkspaceStatus.invalid }
            visibility.append(visible[index] == 1)
        }
        let host = try owner.regularWindowPageHost(
            tab: tab, windows: windows, visible: visibility, focused: focusedIndex >= 0 ? Int(focusedIndex) : nil)
        hostIndex.pointee = host.map(Int32.init) ?? -1
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        return (failure as? WorkspaceStatus ?? .ioError).rawValue
    }
}

@c(aven_core_regular_window_open)
public func openDesktopRegularWindow(
    _ workspace: UnsafeMutableRawPointer?, _ source: OpaquePointer?
) -> OpaquePointer? {
    guard let workspace else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    let parent = source.map(DesktopRegularWindow.fromHandle)
    guard let window = owner.openRegularWindow(from: parent) else { return nil }
    return OpaquePointer(Unmanaged.passRetained(window).toOpaque())
}

@c(aven_core_regular_window_close)
public func closeDesktopRegularWindow(_ handle: OpaquePointer?) {
    if let handle { Unmanaged<DesktopRegularWindow>.fromOpaque(UnsafeRawPointer(handle)).release() }
}

@c(aven_core_regular_window_selection)
public func desktopRegularWindowSelection(
    _ handle: OpaquePointer?, _ space: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    _ tab: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    space?.pointee = nil
    tab?.pointee = nil
    guard let handle, let space, let tab else { return WorkspaceStatus.invalid.rawValue }
    let window = DesktopRegularWindow.fromHandle(handle)
    guard let snapshot = window.owner?.regularWindowSnapshot(window.id),
        let index = snapshot.spaceIndex(snapshot.selectedSpaceID)
    else { return WorkspaceStatus.invalid.rawValue }
    space.pointee = copyString(snapshot.selectedSpaceID.uuidString)
    tab.pointee = snapshot.spaces[index].selectedTabID.map { copyString($0.uuidString) }
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_regular_window_select)
public func selectDesktopRegularWindow(
    _ handle: OpaquePointer?, _ action: Int32, _ target: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var status = WorkspaceStatus.invalid.rawValue
    guard let handle, let target, let target = String(validatingCString: target) else {
        outcome(.invalid, status: &status, error: error)
        return status
    }
    let window = DesktopRegularWindow.fromHandle(handle)
    do {
        guard let owner = window.owner else { throw WorkspaceStatus.invalid }
        try owner.selectRegularWindow(id: window.id, action: action, target: target)
        outcome(.ok, status: &status, error: error)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: &status, error: error)
    }
    return status
}

@c(aven_core_regular_window_visit)
public func visitDesktopRegularWindow(
    _ child: OpaquePointer?, _ context: UnsafeMutableRawPointer?, _ visitor: WorkspaceVisitor?
) {
    guard let child, let visitor else { return }
    let window = DesktopRegularWindow.fromHandle(child)
    window.owner?.visit(visitor, context: context, in: window.id)
}

@c(aven_core_regular_window_visit_splits)
public func visitDesktopRegularWindowSplits(
    _ child: OpaquePointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSplitVisitor?
) {
    guard let child, let visitor else { return }
    let window = DesktopRegularWindow.fromHandle(child)
    window.owner?.visitSplits(visitor, context: context, in: window.id)
}

@c(aven_core_regular_window_check_navigation_profile)
public func checkDesktopRegularWindowNavigationProfile(
    _ child: OpaquePointer?, _ address: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?
) -> Int32 {
    guard let child else { return NavigationProfileDecision.invalid.rawValue }
    let window = DesktopRegularWindow.fromHandle(child)
    guard let owner = window.owner else { return NavigationProfileDecision.invalid.rawValue }
    return desktopNavigationProfile(owner, address: address, profile: profile, tab: tab, child: window.id)
}

@c(aven_core_regular_window_apply)
public func applyDesktopRegularWindowNavigation(
    _ child: OpaquePointer?, _ action: Int32, _ id: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?,
    _ title: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let child, let id, let id = String(validatingCString: id),
        let address = address.map({ String(validatingCString: $0) }) ?? "",
        let title = title.map({ String(validatingCString: $0) }) ?? "",
        let profile, let profile = String(validatingCString: profile).flatMap(UUID.init(uuidString:))
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    let window = DesktopRegularWindow.fromHandle(child)
    do {
        guard let owner = window.owner else { throw WorkspaceStatus.invalid }
        let tab = try owner.applyRegularWindowNavigation(
            in: window.id, action: action, id: id, address: address, title: title, profile: profile)
        outcome(.ok, status: status, error: error)
        return tab.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_begin_tab_close_in_window)
public func beginWorkspaceTabCloseInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let workspace, let tab = closeUUID(tab), let page = closeUUID(page)
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let source = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = source.id
        }
        let token = try owner.beginTabClose(in: window, tab: tab, page: page)
        closeOutcome(.ok, status: status, error: error)
        return copyString(token.uuidString)
    } catch let failure {
        closeOutcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_finish_tab_close_in_window)
public func finishWorkspaceTabCloseInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ token: UnsafePointer<CChar>?, _ allowed: Int32,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var status = WorkspaceStatus.invalid.rawValue
    do {
        guard let workspace, let tab = closeUUID(tab), let page = closeUUID(page), let token = closeUUID(token),
            allowed == 0 || allowed == 1
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let source = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = source.id
        }
        try owner.finishTabClose(in: window, tab: tab, page: page, token: token, allowed: allowed == 1)
        closeOutcome(.ok, status: &status, error: error)
    } catch let failure {
        closeOutcome(failure as? WorkspaceStatus ?? .ioError, status: &status, error: error)
    }
    return status
}

@c(aven_core_regular_window_begin_tab_close)
public func beginDesktopRegularTabClose(
    _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let child, let tab = closeUUID(tab), let page = closeUUID(page) else {
        closeOutcome(.invalid, status: status, error: error)
        return nil
    }
    let window = DesktopRegularWindow.fromHandle(child)
    do {
        guard let owner = window.owner else { throw WorkspaceStatus.invalid }
        let token = try owner.beginRegularTabClose(in: window.id, tab: tab, page: page)
        closeOutcome(.ok, status: status, error: error)
        return copyString(token.uuidString)
    } catch let failure {
        closeOutcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_regular_window_finish_tab_close)
public func finishDesktopRegularTabClose(
    _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?,
    _ token: UnsafePointer<CChar>?, _ allowed: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var status = WorkspaceStatus.invalid.rawValue
    guard let child, let tab = closeUUID(tab), let page = closeUUID(page), let token = closeUUID(token),
        allowed == 0 || allowed == 1
    else {
        closeOutcome(.invalid, status: &status, error: error)
        return status
    }
    let window = DesktopRegularWindow.fromHandle(child)
    do {
        guard let owner = window.owner else { throw WorkspaceStatus.invalid }
        try owner.finishRegularTabClose(in: window.id, tab: tab, page: page, token: token, allowed: allowed == 1)
        closeOutcome(.ok, status: &status, error: error)
    } catch let failure {
        closeOutcome(failure as? WorkspaceStatus ?? .ioError, status: &status, error: error)
    }
    return status
}

@c(aven_core_regular_window_close_unloaded_tab)
public func closeUnloadedDesktopRegularTab(
    _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?, _ removePin: Int32,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var status = WorkspaceStatus.invalid.rawValue
    guard let child, let tab = closeUUID(tab), removePin == 0 || removePin == 1 else {
        closeOutcome(.invalid, status: &status, error: error)
        return status
    }
    let window = DesktopRegularWindow.fromHandle(child)
    do {
        guard let owner = window.owner else { throw WorkspaceStatus.invalid }
        try owner.closeRegularTab(in: window.id, tab: tab, removePin: removePin == 1)
        closeOutcome(.ok, status: &status, error: error)
    } catch let failure {
        closeOutcome(failure as? WorkspaceStatus ?? .ioError, status: &status, error: error)
    }
    return status
}

private func closeUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:))
}

private func closeOutcome(
    _ result: WorkspaceStatus, status: UnsafeMutablePointer<Int32>?,
    error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) {
    if result == .busy {
        status?.pointee = result.rawValue
        error?.pointee = copyString("Finish the pending tab close or close its Quick View first.")
    } else {
        outcome(result, status: status, error: error)
    }
}

@c(aven_core_regular_window_create)
public func createDesktopRegularWindowEntry(
    _ child: OpaquePointer?, _ expectedSpace: UnsafePointer<CChar>?, _ expectedProfile: UnsafePointer<CChar>?,
    _ action: Int32, _ targetProfile: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ icon: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let child, let expectedSpace = argumentText(expectedSpace).flatMap(UUID.init(uuidString:)),
            let expectedProfile = argumentText(expectedProfile).flatMap(UUID.init(uuidString:)),
            let action = Action(rawValue: action), let targetProfile = argumentText(targetProfile),
            let name = argumentText(name),
            let icon = argumentText(icon)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw WorkspaceStatus.invalid }
        let window = DesktopRegularWindow.fromHandle(child)
        guard let owner = window.owner else { throw WorkspaceStatus.invalid }
        let result = try owner.createRegularWindowEntry(
            in: window.id, expectedSpace: expectedSpace, expectedProfile: expectedProfile,
            action: action, targetProfile: targetProfile, name: name, icon: icon)
        outcome(.ok, status: status, error: error)
        return copyString(result.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_open_background_link_in_window)
public func desktopOpenBackgroundLinkInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ opener: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let workspace, let space = closeUUID(space), let opener = closeUUID(opener),
            let profile = closeUUID(profile), let address = address.flatMap({ String(validatingCString: $0) })
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let source = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = source.id
        }
        let result = try owner.openBackgroundLink(
            in: window, expectedSpace: space, opener: opener, sourceProfile: profile, address: address)
        outcome(.ok, status: status, error: error)
        return copyString(result.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_adopt_renderer_tab_in_window)
public func desktopAdoptRendererTabInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ opener: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?,
    _ address: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?, _ foreground: Int32,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let workspace, let space = closeUUID(space), let opener = closeUUID(opener),
            let profile = closeUUID(profile), let page = closeUUID(page),
            let address = address.flatMap({ String(validatingCString: $0) }),
            let title = title.flatMap({ String(validatingCString: $0) }), foreground == 0 || foreground == 1
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        let result = try owner.adoptRendererTab(
            in: window, expectedSpace: space, opener: opener, sourceProfile: profile, page: page,
            address: address, title: title, foreground: foreground == 1)
        outcome(.ok, status: status, error: error)
        return copyString(result.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_replace_renderer_tab_for_profile_in_window)
public func desktopReplaceRendererTabForProfileInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ space: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ source: UnsafePointer<CChar>?,
    _ destination: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let workspace, let tab = closeUUID(tab), let space = closeUUID(space),
            let profile = closeUUID(profile), let source = source.flatMap({ String(validatingCString: $0) }),
            let destination = destination.flatMap({ String(validatingCString: $0) })
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        let result = try owner.replaceRendererTabForProfile(
            in: window, tab: tab, owningSpace: space, sourceProfile: profile,
            sourceAddress: source, destination: destination)
        outcome(.ok, status: status, error: error)
        return copyString(result.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_place_tab_in_window)
public func desktopPlaceTabInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ operation: Int32,
    _ space: UnsafePointer<CChar>?, _ tab: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ action: Int32, _ folder: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let workspace, operation == 0 || operation == 1,
            let space = closeUUID(space), let tab = closeUUID(tab), let profile = closeUUID(profile),
            let folder = folder.map({ String(validatingCString: $0) }) ?? ""
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        try owner.placeRegularTab(
            in: window, expectedSpace: space, tab: tab, sourceProfile: profile,
            action: action, folder: folder, commit: operation == 1)
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

@c(aven_core_workspace_visit_folder_in_window)
public func visitDesktopFolderInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ folder: UnsafePointer<CChar>?, _ revision: UnsafeMutablePointer<UInt64>?,
    _ rowsRevision: UnsafeMutablePointer<UInt64>?, _ context: UnsafeMutableRawPointer?, _ visitor: FolderVisitor?
) -> Int32 {
    revision?.pointee = 0
    rowsRevision?.pointee = 0
    do {
        guard let workspace, let space = closeUUID(space), let profile = closeUUID(profile),
            let folder = closeUUID(folder), let revision, let rowsRevision, let visitor
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        let snapshot = try owner.visitFolder(
            in: window, expectedSpace: space, expectedProfile: profile, folder: folder,
            context: context, visitor: visitor)
        revision.pointee = snapshot.workspace
        rowsRevision.pointee = snapshot.rows
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        return (failure as? WorkspaceStatus ?? .ioError).rawValue
    }
}

@c(aven_core_workspace_edit_folder_in_window)
public func editDesktopFolderInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ folder: UnsafePointer<CChar>?, _ revision: UInt64,
    _ rowsRevision: UInt64, _ operation: Int32, _ value: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let workspace, let space = closeUUID(space), let profile = closeUUID(profile),
            let folder = closeUUID(folder), let value, let value = String(validatingCString: value)
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        try owner.editFolder(
            in: window, expectedSpace: space, expectedProfile: profile, folder: folder,
            expectedRevision: revision, expectedRowsRevision: rowsRevision, operation: operation, value: value)
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

@c(aven_core_workspace_visit_placement_folders_in_window)
public func desktopVisitPlacementFoldersInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: WorkspaceVisitor?
) -> Int32 {
    do {
        guard let workspace, let space = closeUUID(space), let visitor else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        try owner.visitPlacementFolders(in: window, expectedSpace: space, context: context, visitor: visitor)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        return (failure as? WorkspaceStatus ?? .ioError).rawValue
    }
}

@c(aven_core_workspace_can_clear_tab_in_window)
public func desktopCanClearTabInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ mediaFlags: UInt32,
    _ eligible: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    eligible?.pointee = 0
    do {
        guard let workspace, let eligible, let space = closeUUID(space), let tab = closeUUID(tab),
            let profile = closeUUID(profile), mediaFlags & ~UInt32(7) == 0
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        eligible.pointee =
            try owner.canClearTab(
                in: window, expectedSpace: space, tab: tab, sourceProfile: profile, mediaFlags: mediaFlags) ? 1 : 0
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

@c(aven_core_workspace_transfer_window_tab)
public func transferDesktopWindowTab(
    _ workspace: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ target: OpaquePointer?,
    _ tab: UnsafePointer<CChar>?, _ before: UnsafePointer<CChar>?, _ commit: Int32
) -> Int32 {
    guard let workspace, let tab = closeUUID(tab), commit == 0 || commit == 1 else {
        return WorkspaceStatus.invalid.rawValue
    }
    let beforeID: UUID?
    if let before, before.pointee != 0 {
        guard let parsed = closeUUID(before) else { return WorkspaceStatus.invalid.rawValue }
        beforeID = parsed
    } else {
        beforeID = nil
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    do {
        try owner.transferWindowTab(
            from: source.map(DesktopRegularWindow.fromHandle),
            to: target.map(DesktopRegularWindow.fromHandle), tab: tab,
            before: beforeID, commit: commit == 1)
        return WorkspaceStatus.ok.rawValue
    } catch { return (error as? WorkspaceStatus ?? .invalid).rawValue }
}
