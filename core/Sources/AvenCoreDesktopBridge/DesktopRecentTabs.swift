import AvenCore
import Foundation

private final class DesktopRecentTabs {
    private weak var workspace: DesktopWorkspace?
    private weak var privateWindow: DesktopPrivateWindow?
    private let child: UUID?
    private let isPrivate: Bool
    private var recent = RecentTabs(ids: [], index: 0)
    private var visiting = false

    init?(
        workspace: DesktopWorkspace? = nil, child: UUID? = nil, privateWindow: DesktopPrivateWindow? = nil,
        backward: Bool
    ) {
        guard let snapshot = privateWindow?.snapshot ?? workspace?.commandSnapshot(in: child),
            let active = snapshot.spaceIndex(snapshot.selectedSpaceID)
        else { return nil }
        self.workspace = workspace
        self.privateWindow = privateWindow
        self.child = child
        self.isPrivate = privateWindow != nil
        // The current desktop switcher can only activate and close page rows.
        // A native editor must pass its writer and pending-save checks instead.
        let pages = snapshot.excludingLocalFolios()
        recent.advance(in: pages, selected: snapshot.spaces[active].selectedTabID, backward: backward)
        guard !recent.ids.isEmpty else { return nil }
    }

    private var snapshot: Workspace? {
        isPrivate ? privateWindow?.snapshot : workspace?.commandSnapshot(in: child)
    }

    func advance(backward: Bool) -> Bool {
        guard !visiting, let snapshot else { return false }
        prune(in: snapshot)
        guard !recent.ids.isEmpty else { return false }
        recent.advance(in: snapshot.excludingLocalFolios(), selected: nil, backward: backward)
        return true
    }

    func choice(_ id: UUID?) -> UUID? {
        guard !visiting, let snapshot, id.map(recent.ids.contains) ?? true else { return nil }
        return recent.choice(id, in: snapshot)
    }

    func removeClosedTab(_ id: UUID) -> Bool {
        !visiting && (isPrivate || child != nil ? snapshot != nil : workspace != nil) && recent.remove(id)
    }

    private func prune(in snapshot: Workspace) {
        for id in recent.ids where snapshot.tabLocation(id) == nil { _ = recent.remove(id) }
    }

    func visit(_ visitor: DesktopRecentTabsVisitor, context: UnsafeMutableRawPointer?) {
        guard !visiting, let snapshot else { return }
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

@c(aven_core_regular_window_recent_tabs_open)
public func openRegularWindowRecentTabs(_ handle: OpaquePointer?, _ backward: Int32) -> UnsafeMutableRawPointer? {
    guard let handle, backward == 0 || backward == 1 else { return nil }
    let window = DesktopRegularWindow.fromHandle(handle)
    guard let owner = window.owner,
        let recent = DesktopRecentTabs(workspace: owner, child: window.id, backward: backward != 0)
    else { return nil }
    return Unmanaged.passRetained(recent).toOpaque()
}

@c(aven_core_private_window_recent_tabs_open)
public func openPrivateWindowRecentTabs(_ handle: OpaquePointer?, _ backward: Int32) -> UnsafeMutableRawPointer? {
    guard let handle, backward == 0 || backward == 1,
        let recent = DesktopRecentTabs(privateWindow: DesktopPrivateWindow.fromHandle(handle), backward: backward != 0)
    else { return nil }
    return Unmanaged.passRetained(recent).toOpaque()
}

public typealias DesktopRecentTabsShortcutVisitor =
    @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UInt64, UInt64) -> Void

@c(aven_core_recent_tabs_visit_shortcuts)
public func visitRecentTabsShortcuts(
    _ handle: UnsafeMutableRawPointer?, _ heldModifiers: UInt64, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopRecentTabsShortcutVisitor?
) {
    guard let handle, let visitor else { return }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard let snapshot = owner.snapshot else { return }
    let shift: UInt = 1 << 17
    let heldMask: UInt64 = (1 << 18) | (1 << 19) | (1 << 20)
    guard heldModifiers & ~heldMask == 0 else { return }
    let held = UInt(heldModifiers)
    let resolved = desktopWindowsShortcuts(snapshot.shortcutOverrides(for: .windows), scope: .recentTabs)
    var dismiss = resolved[.dismissFeature] ?? []
    for binding in dismiss where held != 0 {
        let variant = ShortcutBinding(binding.key, modifiers: binding.modifiers | held)
        let claimed = resolved.contains { command, bindings in
            command != .dismissFeature && bindings.contains(variant)
        }
        if variant != binding && !claimed && !dismiss.contains(variant) { dismiss.append(variant) }
    }
    for (command, action): (BrowserCommand, Int32) in [
        (.recentTab, 0), (.previousRecentTab, 1), (.dismissFeature, 3), (.closeRecentTab, 5),
    ] {
        for binding in command == .dismissFeature ? dismiss : resolved[command] ?? [] {
            binding.key.withCString { key in
                visitor(context, action, key, UInt64(binding.modifiers), UInt64(binding.modifiers & ~shift))
            }
        }
    }
}
