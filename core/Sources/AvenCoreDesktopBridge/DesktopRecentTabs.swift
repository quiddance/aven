import AvenCore
import Foundation

private final class DesktopRecentTabs {
    private weak var workspace: DesktopWorkspace?
    private var recent = RecentTabs(ids: [], index: 0)
    private var visiting = false

    init?(workspace: DesktopWorkspace, backward: Bool) {
        guard let snapshot = workspace.snapshot, let active = snapshot.spaceIndex(snapshot.selectedSpaceID) else {
            return nil
        }
        self.workspace = workspace
        recent.advance(in: snapshot, selected: snapshot.spaces[active].selectedTabID, backward: backward)
        guard !recent.ids.isEmpty else { return nil }
    }

    func advance(backward: Bool) -> Bool {
        guard !visiting, let snapshot = workspace?.snapshot else { return false }
        prune(in: snapshot)
        guard !recent.ids.isEmpty else { return false }
        recent.advance(in: snapshot, selected: nil, backward: backward)
        return true
    }

    func choice(_ id: UUID?) -> UUID? {
        guard !visiting, let snapshot = workspace?.snapshot, id.map(recent.ids.contains) ?? true else { return nil }
        return recent.choice(id, in: snapshot)
    }

    func removeClosedTab(_ id: UUID) -> Bool {
        !visiting && workspace != nil && recent.remove(id)
    }

    private func prune(in snapshot: Workspace) {
        for id in recent.ids where snapshot.tabLocation(id) == nil { _ = recent.remove(id) }
    }

    func visit(_ visitor: DesktopRecentTabsVisitor, context: UnsafeMutableRawPointer?) {
        guard !visiting, let snapshot = workspace?.snapshot else { return }
        prune(in: snapshot)
        visiting = true
        defer { visiting = false }
        for (index, id) in recent.ids.enumerated() {
            guard let location = snapshot.tabLocation(id) else { continue }
            let space = snapshot.spaces[location.space]
            let tab = space.tabs[location.tab]
            id.uuidString.withCString { id in
                space.id.uuidString.withCString { spaceID in
                    (tab.profileID ?? space.profileID).uuidString.withCString { profile in
                        tab.displayTitle.withCString { title in
                            space.name.withCString { spaceName in
                                visitor(context, id, spaceID, profile, title, spaceName, index == recent.index ? 1 : 0)
                            }
                        }
                    }
                }
            }
        }
    }
}

public typealias DesktopRecentTabsVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void

@c(aven_core_recent_tabs_open)
public func openRecentTabs(_ handle: UnsafeMutableRawPointer?, _ backward: Int32) -> UnsafeMutableRawPointer? {
    guard let handle else { return nil }
    let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard let recent = DesktopRecentTabs(workspace: workspace, backward: backward != 0) else { return nil }
    return Unmanaged.passRetained(recent).toOpaque()
}

@c(aven_core_recent_tabs_close)
public func closeRecentTabs(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopRecentTabs>.fromOpaque(handle).release() }
}

@c(aven_core_recent_tabs_advance)
public func advanceRecentTabs(_ handle: UnsafeMutableRawPointer?, _ backward: Int32) -> Int32 {
    guard let handle else { return 0 }
    return Unmanaged<DesktopRecentTabs>.fromOpaque(handle).takeUnretainedValue().advance(backward: backward != 0)
        ? 1 : 0
}

@c(aven_core_recent_tabs_choice)
public func recentTabsChoice(_ handle: UnsafeMutableRawPointer?, _ value: UnsafePointer<CChar>?)
    -> UnsafeMutablePointer<CChar>?
{
    guard let handle else { return nil }
    var id: UUID?
    if let value, value.pointee != 0 {
        guard let explicit = String(validatingCString: value).flatMap(UUID.init(uuidString:)) else { return nil }
        id = explicit
    }
    return Unmanaged<DesktopRecentTabs>.fromOpaque(handle).takeUnretainedValue().choice(id).map {
        copyString($0.uuidString)
    }
}

@c(aven_core_recent_tabs_remove_closed_tab)
public func removeRecentClosedTab(_ handle: UnsafeMutableRawPointer?, _ value: UnsafePointer<CChar>?) -> Int32 {
    guard let handle, let value, let id = String(validatingCString: value).flatMap(UUID.init(uuidString:)) else {
        return 0
    }
    return Unmanaged<DesktopRecentTabs>.fromOpaque(handle).takeUnretainedValue().removeClosedTab(id) ? 1 : 0
}

@c(aven_core_recent_tabs_visit)
public func visitRecentTabs(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopRecentTabsVisitor?
) {
    guard let handle, let visitor else { return }
    Unmanaged<DesktopRecentTabs>.fromOpaque(handle).takeUnretainedValue().visit(visitor, context: context)
}
