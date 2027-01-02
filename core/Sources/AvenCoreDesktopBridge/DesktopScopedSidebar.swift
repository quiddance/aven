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
        withSidebarSnapshot(in: windowID, state: state) { snapshot, _ in snapshot }
    }

    /// Project row decorations from the same scoped read as the visible rows.
    func withSidebarSnapshot<Value>(
        in windowID: UUID, state: DesktopSidebarState, project: (SidebarSnapshot, AvenSpace) -> Value
    ) -> Value? {
        guard state.windowID == windowID else { return nil }
        let child = windowID == primaryWindowID ? nil : windowID
        if let child {
            guard let window = commandRevisions(in: child)?.window, window.owner === self else { return nil }
        }

        var result: Value?
        visitSnapshot(in: child) { workspace in
            guard workspace.selectedSpaceID == state.spaceID, let index = workspace.spaceIndex(state.spaceID),
                protectedAccess.isAccessible(workspace.spaces[index])
            else { return }
            let snapshot = SidebarSnapshot(
                space: workspace.spaces[index], openTabIDs: state.loadedTabIDs, selection: state.selection)
            result = project(snapshot, workspace.spaces[index])
        }
        return result
    }
}
