import AvenCore
import Foundation

/// Match a live native read to an independently bound regular or private selection.
struct DesktopPageScope {
    struct Match {
        let workspace: Workspace
        let selected: UUID?
        let revision: UInt64
        let preferences: BrowserPreferences
    }

    let read: (DesktopAddressBinding.Selection) -> Match?

    init(owner: DesktopWorkspace, window: UUID) {
        read = { [weak owner] live in
            guard live.window == window, !live.isPrivate,
                let owner, !owner.visiting
            else { return nil }
            let child = window == owner.primaryWindowID ? nil : window
            guard let workspace = owner.commandSnapshot(in: child),
                owner.spaceIsAccessible(workspace.selectedSpaceID),
                let revision = owner.commandRevisions(in: child)?.rows
            else { return nil }
            return Self.match(live, workspace, revision, workspace.preferences ?? BrowserPreferences())
        }
    }

    init(privateWindow: DesktopPrivateWindow) {
        read = { [weak privateWindow] live in
            guard live.isPrivate, let privateWindow,
                live.window == privateWindow.generation, let workspace = privateWindow.snapshot,
                let revision = privateWindow.commandRevisions?.rows, let preferences = privateWindow.addressPreferences
            else { return nil }
            return Self.match(live, workspace, revision, preferences)
        }
    }

    private static func match(
        _ live: DesktopAddressBinding.Selection, _ workspace: Workspace, _ revision: UInt64,
        _ preferences: BrowserPreferences
    ) -> Match? {
        guard let index = workspace.spaceIndex(workspace.selectedSpaceID) else { return nil }
        let space = workspace.spaces[index]
        if let selected = space.selectedTabID {
            guard let tab = space.tabs.first(where: { $0.id == selected }) else { return nil }
            if tab.folioID != nil {
                guard live.page == nil else { return nil }
            } else {
                guard let page = live.page, page.tab == selected, page.workspaceURL == tab.url,
                    workspace.profile(forTab: selected) == page.profile,
                    page.visible == page.workspaceURL || (live.isPrivate && page.committed == nil)
                else { return nil }
            }
        } else if live.page != nil {
            return nil
        }
        return Match(workspace: workspace, selected: space.selectedTabID, revision: revision, preferences: preferences)
    }
}
