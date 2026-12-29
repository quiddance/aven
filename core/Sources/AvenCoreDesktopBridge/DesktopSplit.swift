import AvenCore
import Foundation

enum DesktopSplitOperation: Int32 {
    case open, layout, moveLeft, moveRight, moveUp, moveDown, rotate, detach, dissolve
    // Values 9 through 14 are already used by the private split bridge.
    case closeGroup = 15
}

extension Workspace {
    mutating func openDesktopSplit(_ id: UUID, in index: Int, isPrivate: Bool = false) throws -> UUID {
        let space = spaces[index]
        guard let selected = space.selectedTabID,
            let tab = space.tabs.first(where: { $0.id == id })
        else { throw WorkspaceStatus.invalid }
        if space.activeSplit == nil, selected == id {
            guard tab.folioID == nil else { throw WorkspaceStatus.unsupported }
            let binding = websiteProfile(for: tab.url, isPrivate: isPrivate) ?? tab.profileID
            let copy = appendNavigationTab(tab.url, profileID: binding, inSpace: index)
            spaces[index].tabs[spaces[index].tabs.count - 1].title = tab.title
            try addDesktopSplitPane(
                copy, beside: id, layout: SplitLayout.sideBySide.rawValue, in: index, focus: id, isPrivate: isPrivate)
            return copy
        }
        if space.visibleTabIDs.contains(id) {
            guard permitsDesktopSplitPane(tab, in: space, isPrivate: isPrivate) else {
                throw WorkspaceStatus.unsupported
            }
            if selected != id { _ = selectTab(id, visitedAt: Date()) }
            return id
        }
        try addDesktopSplitPane(id, beside: selected, layout: "", in: index, isPrivate: isPrivate)
        return id
    }

    mutating func appendDesktopSplitPage(_ url: URL, beside anchor: UUID, in index: Int) throws -> UUID {
        let profile = spaces[index].profileID
        guard isDesktopPage(url), redirectProfile(for: url, originatingProfile: profile, isPrivate: false) == nil
        else { throw WorkspaceStatus.unsupported }
        let tab = appendNavigationTab(url, profileID: websiteProfile(for: url, isPrivate: false), inSpace: index)
        try addDesktopSplitPane(tab, beside: anchor, layout: "", in: index)
        return tab
    }

    func permitsDesktopSplitPane(_ tab: AvenTab, in space: AvenSpace, isPrivate: Bool = false) -> Bool {
        if tab.folioID != nil { return !isPrivate && !tab.pinned && tab.pendingWebNavigation != true }
        let profile = tab.profileID ?? space.profileID
        guard isDesktopPage(tab.url),
            (!isPrivate || tab.profileID == nil || tab.profileID == space.profileID),
            case .load = navigationAction(tab: tab.id, to: tab.url, originatingProfile: profile, isPrivate: isPrivate)
        else { return false }
        return true
    }

    mutating func addDesktopSplitPane(
        _ candidate: UUID, beside anchor: UUID, layout choice: String, in index: Int, focus: UUID? = nil,
        isPrivate: Bool = false
    ) throws {
        let space = spaces[index]
        guard let moving = space.tabs.first(where: { $0.id == candidate }),
            space.tabs.contains(where: { $0.id == anchor })
        else { throw WorkspaceStatus.invalid }
        let members = space.split(containing: anchor)?.tabIDs ?? [anchor]
        guard !members.contains(candidate), space.split(containing: candidate) == nil else {
            throw WorkspaceStatus.invalid
        }
        let panes = members + [candidate]
        guard panes.count <= SplitLayout.limit else { throw WorkspaceStatus.unsupported }
        let layout = choice.isEmpty ? .automatic(tileCount: panes.count) : SplitLayout(rawValue: choice)
        guard let layout, layout.tileCount == panes.count else { throw WorkspaceStatus.invalid }
        let tabs = members.compactMap { id in space.tabs.first(where: { $0.id == id }) } + [moving]
        guard tabs.allSatisfy({ permitsDesktopSplitPane($0, in: space, isPrivate: isPrivate) })
        else { throw WorkspaceStatus.unsupported }
        let selected = focus ?? candidate
        guard spaces[index].applySplit(panes, layout: layout, focus: selected, beside: anchor),
            selectTab(selected, visitedAt: Date())
        else { throw WorkspaceStatus.invalid }
    }
}

public typealias DesktopSplitVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32,
        UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void

@c(aven_core_workspace_visit_splits)
public func visitWorkspaceSplits(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSplitVisitor?
) {
    guard let handle, let visitor else { return }
    Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().visitSplits(visitor, context: context)
}

extension DesktopWorkspace {
    func visitSplits(_ visitor: DesktopSplitVisitor, context: UnsafeMutableRawPointer?, in child: UUID? = nil) {
        visitSnapshot(in: child) { workspace in
            guard let index = workspace.spaceIndex(workspace.selectedSpaceID) else { return }
            visitSplitRows(in: workspace.spaces[index], context: context, visitor: visitor)
        }
    }
}

func visitSplitRows(in space: AvenSpace, context: UnsafeMutableRawPointer?, visitor: DesktopSplitVisitor) {
    for group in space.splits {
        let selected = space.selectedTabID.flatMap { group.tabIDs.contains($0) ? $0.uuidString : nil } ?? ""
        group.id.uuidString.withCString { id in
            group.anchor.uuidString.withCString { anchor in
                selected.withCString { selected in
                    for (index, pane) in group.tabIDs.enumerated() {
                        pane.uuidString.withCString { pane in
                            visitor(context, id, anchor, desktopSplitLayout(group.layout), selected, pane, Int32(index))
                        }
                    }
                }
            }
        }
    }
}

private func desktopSplitLayout(_ layout: SplitLayout) -> Int32 {
    switch layout {
    case .sideBySide: 0
    case .stacked: 1
    case .columns: 2
    case .leadingColumn: 3
    case .trailingColumn: 4
    case .topRow: 5
    case .bottomRow: 6
    case .grid: 7
    }
}

extension Workspace {
    mutating func applyScopedDesktopSplit(
        _ operation: DesktopSplitOperation, target: UUID, layout: String, in index: Int, isPrivate: Bool = false
    ) throws -> UUID? {
        guard operation == .layout || layout.isEmpty else { throw WorkspaceStatus.invalid }
        let space = spaces[index]
        switch operation {
        case .open:
            if space.selectedTabID == nil {
                guard selectTab(target, visitedAt: Date()) else { throw WorkspaceStatus.invalid }
            }
            return try openDesktopSplit(target, in: index, isPrivate: isPrivate)
        case .detach:
            guard let remaining = spaces[index].removeSplitTab(target) else { throw WorkspaceStatus.invalid }
            if space.selectedTabID == target { _ = selectTab(remaining, visitedAt: Date()) }
        case .closeGroup:
            guard let group = space.splits.first(where: { $0.id == target }),
                (2...SplitLayout.limit).contains(group.tabIDs.count),
                Set(group.tabIDs).count == group.tabIDs.count
            else { throw WorkspaceStatus.invalid }
            // The caller holds the whole draft until every native document consents.
            for id in group.tabIDs {
                guard let tab = space.tabs.first(where: { $0.id == id }),
                    tab.folioID == nil,
                    finishClosing(tab.liveItem == nil ? tab : tab.removedPin(), selectNext: true) != nil
                else { throw WorkspaceStatus.invalid }
            }
        case .dissolve:
            guard dissolveSplit(target, inSpace: space.id) else { throw WorkspaceStatus.invalid }
        case .layout:
            guard let group = space.splits.first(where: { $0.id == target }),
                let choice = SplitLayout(rawValue: layout),
                spaces[index].applySplit(group.tabIDs, layout: choice, focus: group.anchor, beside: group.anchor)
            else { throw WorkspaceStatus.invalid }
        case .moveLeft, .moveRight, .moveUp, .moveDown, .rotate:
            guard space.activeSplit?.id == target, let selected = space.selectedTabID else {
                throw WorkspaceStatus.invalid
            }
            let command: BrowserCommand
            switch operation {
            case .moveLeft: command = .moveSplitLeft
            case .moveRight: command = .moveSplitRight
            case .moveUp: command = .moveSplitUp
            case .moveDown: command = .moveSplitDown
            default: command = .rotateSplits
            }
            let context = BrowserCommandContext(selectedTab: selected, canControlSplit: true)
            switch commandIntent(command, context: context, isPrivate: isPrivate) {
            case .moveSplit(let row, let column):
                if let move = space.paneMove(row: row, column: column) {
                    guard
                        spaces[index].applySplit(
                            move.ids, layout: move.layout, focus: move.focus, beside: space.activeSplit?.anchor)
                    else { throw WorkspaceStatus.invalid }
                }
            case .rotateSplit(let ids, let choice, let focus):
                guard spaces[index].applySplit(ids, layout: choice, focus: focus, beside: space.activeSplit?.anchor)
                else { throw WorkspaceStatus.invalid }
            default: throw WorkspaceStatus.invalid
            }
        }
        return spaces[index].selectedTabID
    }

    mutating func appendScopedDesktopSplitPage(_ url: URL, beside anchor: UUID, in index: Int) throws -> UUID {
        guard isDesktopPage(url) else { throw WorkspaceStatus.unsupported }
        let binding = websiteProfile(for: url, isPrivate: false)
        guard binding.map({ id in profiles.contains { $0.id == id } }) ?? true else {
            throw WorkspaceStatus.invalid
        }
        let tab = appendNavigationTab(url, profileID: binding, inSpace: index)
        try addDesktopSplitPane(tab, beside: anchor, layout: "", in: index)
        return tab
    }
}

@c(aven_core_workspace_split_in_window)
public func splitDesktopWorkspaceInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ phase: Int32, _ operation: Int32,
    _ space: UnsafePointer<CChar>?, _ selected: UnsafePointer<CChar>?, _ target: UnsafePointer<CChar>?,
    _ layout: UnsafePointer<CChar>?, _ workspaceRevision: UnsafeMutablePointer<UInt64>?,
    _ rowsRevision: UnsafeMutablePointer<UInt64>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let workspace, phase == 0 || phase == 1, let operation = DesktopSplitOperation(rawValue: operation),
            let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
            let selectedValue = selected.map({ String(validatingCString: $0) }) ?? "",
            selectedValue.isEmpty || UUID(uuidString: selectedValue) != nil,
            let target, let targetID = String(validatingCString: target).flatMap(UUID.init(uuidString:)),
            let layout = layout.map({ String(validatingCString: $0) }) ?? "", let workspaceRevision, let rowsRevision
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        let result = try owner.splitRegularWindow(
            in: window, expectedSpace: spaceID, selected: UUID(uuidString: selectedValue), target: targetID,
            operation: operation,
            layout: layout, workspaceRevision: &workspaceRevision.pointee, rowsRevision: &rowsRevision.pointee,
            commit: phase == 1)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_drop_split_in_window)
public func dropDesktopWorkspaceSplitInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ phase: Int32,
    _ space: UnsafePointer<CChar>?, _ selected: UnsafePointer<CChar>?, _ moving: UnsafePointer<CChar>?,
    _ layout: UnsafePointer<CChar>?, _ panes: UnsafePointer<UnsafePointer<CChar>?>?, _ count: Int,
    _ workspaceRevision: UnsafeMutablePointer<UInt64>?, _ rowsRevision: UnsafeMutablePointer<UInt64>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let workspace, phase == 0 || phase == 1, (2...SplitLayout.limit).contains(count),
            let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
            let selected, let selectedID = String(validatingCString: selected).flatMap(UUID.init(uuidString:)),
            let moving, let movingID = String(validatingCString: moving).flatMap(UUID.init(uuidString:)),
            let layout, let choice = String(validatingCString: layout).flatMap(SplitLayout.init(rawValue:)),
            let panes, let workspaceRevision, let rowsRevision
        else { throw WorkspaceStatus.invalid }
        let order = try (0..<count).map { index -> UUID in
            guard let pane = panes[index], let id = String(validatingCString: pane).flatMap(UUID.init(uuidString:))
            else { throw WorkspaceStatus.invalid }
            return id
        }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        let result = try owner.dropRegularWindowSplit(
            in: window, expectedSpace: spaceID, selected: selectedID, moving: movingID, layout: choice, order: order,
            workspaceRevision: &workspaceRevision.pointee, rowsRevision: &rowsRevision.pointee, commit: phase == 1)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

public typealias DesktopSplitShortcutVisitor =
    @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UInt64) -> Void

@c(aven_core_workspace_drop_split_tab_in_window)
public func dropDesktopSplitTabInWindow(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ phase: Int32,
    _ space: UnsafePointer<CChar>?, _ selected: UnsafePointer<CChar>?, _ moving: UnsafePointer<CChar>?,
    _ placement: Int32, _ anchor: UnsafePointer<CChar>?,
    _ workspaceRevision: UnsafeMutablePointer<UInt64>?, _ rowsRevision: UnsafeMutablePointer<UInt64>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let workspace, phase == 0 || phase == 1, (0...11).contains(placement),
            let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
            let selected, let selectedID = String(validatingCString: selected).flatMap(UUID.init(uuidString:)),
            let moving, let movingID = String(validatingCString: moving).flatMap(UUID.init(uuidString:)),
            let anchorText = anchor.map({ String(validatingCString: $0) }) ?? "",
            anchorText.isEmpty || UUID(uuidString: anchorText) != nil,
            let workspaceRevision, let rowsRevision
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        var window: UUID?
        if let child {
            guard let requester = owner.regularWindow(for: child) else { throw WorkspaceStatus.invalid }
            window = requester.id
        }
        let result = try owner.dropRegularSplitTab(
            in: window, expectedSpace: spaceID, selected: selectedID, moving: movingID,
            placement: placement, anchor: UUID(uuidString: anchorText),
            workspaceRevision: &workspaceRevision.pointee, rowsRevision: &rowsRevision.pointee, commit: phase == 1)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_visit_split_shortcuts)
public func visitDesktopSplitShortcuts(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSplitShortcutVisitor?
) {
    guard let handle, let visitor else { return }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard let snapshot = owner.snapshot else { return }
    let resolved = desktopWindowsShortcuts(snapshot.shortcutOverrides(for: .windows), scope: .regular)
    for (command, action): (BrowserCommand, Int32) in [
        (.addSplit, 0), (.moveSplitLeft, 1), (.moveSplitRight, 2), (.moveSplitUp, 3), (.moveSplitDown, 4),
        (.rotateSplits, 5), (.closeSplit, 6),
    ] {
        for binding in resolved[command] ?? [] {
            binding.key.withCString { visitor(context, action, $0, UInt64(binding.modifiers)) }
        }
    }
}
