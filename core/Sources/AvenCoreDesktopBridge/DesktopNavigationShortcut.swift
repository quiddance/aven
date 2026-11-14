import AvenCore
import Foundation

private enum NavigationShortcut: Int32 {
    case nextTab, previousTab, lastTab, numberedTab, nextSpace, previousSpace, numberedSpace

    func command(ordinal: Int32) -> BrowserCommand? {
        switch self {
        case .nextTab: return ordinal == 0 ? .nextTab : nil
        case .previousTab: return ordinal == 0 ? .previousTab : nil
        case .lastTab: return ordinal == 0 ? .lastTab : nil
        case .nextSpace: return ordinal == 0 ? .nextSpace : nil
        case .previousSpace: return ordinal == 0 ? .previousSpace : nil
        case .numberedTab, .numberedSpace:
            let commands = self == .numberedTab ? BrowserCommand.numberedTabs : BrowserCommand.numberedSpaces
            guard ordinal > 0, ordinal <= commands.count else { return nil }
            return commands[Int(ordinal) - 1]
        }
    }
}

private enum NavigationShortcutTarget: Int32 {
    case none, tab, space
}

@c(aven_core_workspace_resolve_navigation_shortcut)
public func resolveWorkspaceNavigationShortcut(
    _ handle: UnsafeMutableRawPointer?, _ kind: Int32, _ ordinal: Int32, _ closing: Int32,
    _ target: UnsafeMutablePointer<Int32>?, _ focus: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    target?.pointee = NavigationShortcutTarget.none.rawValue
    focus?.pointee = 0
    guard let handle, closing == 0,
        let command = NavigationShortcut(rawValue: kind)?.command(ordinal: ordinal),
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot,
        let active = workspace.spaceIndex(workspace.selectedSpaceID)
    else { return nil }
    switch workspace.navigationShortcut(command, selectedTab: workspace.spaces[active].selectedTabID) {
    case .tab(let id?):
        target?.pointee = NavigationShortcutTarget.tab.rawValue
        focus?.pointee = 1
        return copyString(id.uuidString)
    case .space(let id, let focusPage):
        target?.pointee = NavigationShortcutTarget.space.rawValue
        focus?.pointee = focusPage ? 1 : 0
        return copyString(id.uuidString)
    case .tab(nil), .unavailable, .unhandled:
        return nil
    }
}
