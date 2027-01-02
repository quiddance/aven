import AvenCore
import Foundation

/// Short-lived, synchronous projection for the regular sidebar. Neither count
/// updates nor a preview can admit a tab outside the mounted Essentials.
struct DesktopEssentialScope {
    let context: UInt64
    let space: AvenSpace
    let tiles: [UUID]
    private let visible: SidebarSnapshot
    private let reads: DesktopIntegrationReads

    init?(_ owner: DesktopWorkspace, state: DesktopSidebarState) {
        let child = state.windowID == owner.primaryWindowID ? nil : state.windowID
        guard !owner.visiting,
            let context = owner.commandRevisions(in: child)?.context,
            let rows = owner.sidebarSnapshot(in: state.windowID, state: state),
            let workspace = owner.commandSnapshot(in: child),
            let space = workspace.spaces.first(where: { $0.id == state.spaceID }),
            space.protection == nil, owner.spaceIsAccessible(space.id),
            workspace.canUseProfile(space.profileID, inSpace: space.id), owner.profileIsAccessible(space.profileID)
        else { return nil }
        self.context = context
        self.space = space
        visible = rows
        reads = owner.integrations.reads
        tiles = rows.rows.compactMap { row in
            if case .tab(let item, .essentials) = row.content { return item.id }
            return nil
        }
    }

    /// Only the actual sidebar projection can authorize a folder child.
    func contains(_ tab: UUID, role: DesktopSidebarIcon.Role?) -> Bool {
        guard let role else { return tiles.contains(tab) }
        return visible.rows.contains { row in
            switch row.content {
            case .tab(let item, .pins), .tab(let item, .folder(_)): return role == .pin && item.id == tab
            case .tab(let item, .tabs): return role == .regular && item.id == tab
            default: return false
            }
        }
    }

    func cached(_ tab: UUID) -> (EssentialSource, EssentialPreviewState)? {
        guard tiles.contains(tab), let page = space.tabs.first(where: { $0.id == tab }),
            let source = (space.dynamicEssentials ?? .init()).source(for: page, playerMatchesProfile: false),
            let preview = reads.cachedPreview(tab: tab, profile: space.profileID, source: source),
            preview.items.count <= source.settings.limit,
            preview.items.allSatisfy({ source.acceptsItem($0.url) })
        else { return nil }
        return (source, preview)
    }

    private struct Count: Encodable {
        let tab: UUID
        let count: Int
    }

    private struct Frame: Encodable {
        let version = 1
        let window, space, presentation: UUID
        let revision: UInt64
        let style: String
        let counts: [Count]
    }

    func counts(window: UUID, presentation: UUID, revision: UInt64, host: DesktopDynamicPreview.Host) -> Data? {
        guard tiles.count <= AvenSpace.essentialsLimit else { return nil }
        var counts = [Count]()
        let preferences = space.dynamicEssentials ?? .init()
        for tab in tiles {
            // A failed refresh can retain the last validated items. Account
            // changes clear them in SmartPagePolicy before this projection.
            guard let (_, preview) = cached(tab) else { continue }
            let count = preferences.badgeCount(for: preview)
            if count > 0 { counts.append(Count(tab: tab, count: count)) }
        }
        let frame = Frame(
            window: window, space: space.id, presentation: presentation, revision: revision,
            style: host.rawValue, counts: counts)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 4096 else { return nil }
        return data
    }
}
