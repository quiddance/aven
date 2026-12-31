import AvenCore
import Foundation

/// Host observations for one regular window. Never reuse a different window's selection or loaded pages.
struct DesktopSidebarState {
    let windowID: UUID
    let spaceID: UUID
    var selection = TabSelection()
    var loadedTabIDs = Set<UUID>()
}

extension DesktopWorkspace {
    /// Read synchronously on the workspace owner thread. A missing result invalidates any previous rows.
    func sidebarSnapshot(in windowID: UUID, state: DesktopSidebarState) -> SidebarSnapshot? {
        guard state.windowID == windowID else { return nil }
        let child = windowID == primaryWindowID ? nil : windowID
        if let child {
            guard let window = commandRevisions(in: child)?.window, window.owner === self else { return nil }
        }

        var result: SidebarSnapshot?
        visitSnapshot(in: child) { workspace in
            guard workspace.selectedSpaceID == state.spaceID, let index = workspace.spaceIndex(state.spaceID),
                protectedAccess.isAccessible(workspace.spaces[index])
            else { return }
            result = SidebarSnapshot(
                space: workspace.spaces[index], openTabIDs: state.loadedTabIDs, selection: state.selection)
        }
        return result
    }
}
