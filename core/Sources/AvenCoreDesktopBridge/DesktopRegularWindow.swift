import AvenCore
import Foundation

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

private extension WindowPlacement {
    var isUsableDesktopPlacement: Bool {
        let right = x + width
        let bottom = y + height
        return x.isFinite && y.isFinite && right.isFinite && bottom.isFinite && right > x && bottom > y
    }
}

final class DesktopRegularWindow {
    private(set) weak var owner: DesktopWorkspace?
    let id: UUID

    init(owner: DesktopWorkspace, id: UUID) {
        self.owner = owner
        self.id = id
    }

    deinit { owner?.closeRegularWindow(id) }

    static func fromHandle(_ handle: OpaquePointer) -> DesktopRegularWindow {
        Unmanaged<DesktopRegularWindow>.fromOpaque(UnsafeRawPointer(handle)).takeUnretainedValue()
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
