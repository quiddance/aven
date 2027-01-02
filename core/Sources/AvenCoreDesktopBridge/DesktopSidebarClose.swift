import AvenCore
import Foundation

/// A single ordinary row. The owner still performs the native close and unload checks.
struct DesktopSidebarClose: Equatable {
    /// Resample on the owner loop. Admission covers the current window, row and competing UI.
    /// Rotate the nonzero row ticket after any loss of ownership, page replacement,
    /// Quick View or editor transition, even if the same tab is visible again.
    struct Source: Equatable {
        var window, space, presentation, tab, profile: UUID
        var host: DesktopDynamicPreview.Host
        var ticket: UInt64
        var admitted, renaming: Bool
    }

    struct Proposal: Equatable {
        let window, space, tab: UUID
    }

    private struct Frame: Encodable {
        let version = 1
        let window, space, presentation, tab: UUID
        let style, name: String
    }

    let source: Source
    private let name: String

    init?(_ owner: DesktopWorkspace, state: DesktopSidebarState, context: UInt64, source: Source) {
        let child = state.windowID == owner.primaryWindowID ? nil : state.windowID
        guard source.admitted, !source.renaming, source.ticket != 0, state.selection.ids.count <= 1,
            source.window == state.windowID, source.space == state.spaceID, owner.spaceAuthentication == nil,
            let scope = DesktopEssentialScope(owner, state: state), scope.context == context,
            scope.contains(source.tab, role: .regular),
            let tab = scope.space.tabs.first(where: { $0.id == source.tab }),
            !tab.pinned, tab.folderID == nil, tab.folioID == nil, tab.canMoveDesktopTab, isDesktopPage(tab.url),
            !owner.hasPresentedQuickView(in: child), let workspace = owner.commandSnapshot(in: child),
            workspace.profile(forTab: tab.id) == source.profile,
            workspace.canUseProfile(source.profile, inSpace: source.space),
            owner.canManageTab(tab.id, in: source.space, workspace: workspace)
        else { return nil }
        self.source = source
        switch source.host {
        case .mac: name = "Close Tab"
        case .windows:
            let title = tab.displayTitle
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.utf8.count <= 4090,
                !title.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
            name = "Close " + title
        }
    }

    func frame() -> Data? {
        let frame = Frame(
            window: source.window, space: source.space, presentation: source.presentation,
            tab: source.tab, style: source.host.rawValue, name: name)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 32768 else { return nil }
        return bytes
    }
}
