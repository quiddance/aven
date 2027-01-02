import AvenCore
import Foundation

/// One optional regular-window divider action. No URLs, tab identities or native
/// tickets are delivered to the view. The host must still handle every unload veto.
struct DesktopSidebarClear: Equatable {
    enum Host: Equatable {
        case macOS(store: UUID, revision: UInt64)
        case windows(ticket: UInt64)
    }

    /// One explicit observation per unpinned tab. With available=true, nil page
    /// attests that the host checked for live owners and found none. Rotate page
    /// on target replacement. Windows reports unavailable for failed ClearTabMedia.
    struct Tab: Equatable {
        var profile: UUID
        var page: UUID?
        var audible: Bool
        var meeting: Bool
        var pictureInPicture: Bool
        var streaming: Bool
        var available: Bool

        init(
            profile: UUID, page: UUID?, audible: Bool = false, meeting: Bool = false,
            pictureInPicture: Bool = false, streaming: Bool = false, available: Bool
        ) {
            self.profile = profile
            self.page = page
            self.audible = audible
            self.meeting = meeting
            self.pictureInPicture = pictureInPicture
            self.streaming = streaming
            self.available = available
        }
    }

    /// Resample admission, the exact store or native Clear ticket, and all page
    /// observations synchronously. Admission includes ownership and pending UI.
    struct Source: Equatable {
        var window, space: UUID
        var host: Host
        var admitted: Bool
        var tabs: [UUID: Tab]
    }

    struct Proposal: Equatable {
        let space: UUID
        let tabs: [UUID]
    }

    private struct Frame: Encodable {
        let version = 1
        let window, space, presentation: UUID
        let style, name: String
        let enabled: Bool
    }

    private let source: Source
    private let context: UInt64
    private let profile: UUID
    private let name: String
    private let style: String
    let proposal: Proposal?

    init?(_ owner: DesktopWorkspace, state: DesktopSidebarState, source: Source) {
        let child = state.windowID == owner.primaryWindowID ? nil : state.windowID
        guard !owner.visiting, source.window == state.windowID, source.space == state.spaceID,
            let revisions = owner.commandRevisions(in: child), child == nil || revisions.window?.owner === owner,
            let workspace = owner.commandSnapshot(in: child), workspace.selectedSpaceID == state.spaceID,
            let index = workspace.spaceIndex(state.spaceID), owner.spaceIsAccessible(state.spaceID)
        else { return nil }
        let space = workspace.spaces[index]
        guard space.protection == nil, workspace.canUseProfile(space.profileID, inSpace: space.id),
            owner.profileIsAccessible(space.profileID),
            !space.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            space.name.utf8.count <= 4096,
            !space.name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return nil }
        let enabled: Bool
        switch source.host {
        case .macOS(_, let revision):
            guard revision != 0 else { return nil }
            style = "mac"
            enabled = source.admitted
        case .windows(let ticket):
            style = "windows"
            enabled = source.admitted && ticket != 0
        }
        var profiles: Set<UUID> = [space.profileID]
        var ids = Set<UUID>()
        var pages = Set<UUID>()
        var eligible: [UUID] = []
        for row in space.tabs where !row.pinned {
            guard ids.insert(row.id).inserted, let tab = source.tabs[row.id],
                tab.profile == (row.profileID ?? space.profileID)
            else { return nil }
            if profiles.insert(tab.profile).inserted {
                guard workspace.canUseProfile(tab.profile, inSpace: space.id), owner.profileIsAccessible(tab.profile)
                else { return nil }
            }
            if let page = tab.page {
                guard pages.insert(page).inserted else { return nil }
            } else if tab.audible || tab.meeting || tab.pictureInPicture || tab.streaming
                || (tab.available && state.loadedTabIDs.contains(row.id))
            {
                return nil
            }
            switch source.host {
            case .macOS:
                guard tab.available else { return nil }
                if tab.streaming { continue }
            case .windows:
                guard !tab.streaming else { return nil }
                if !tab.available || row.folioID != nil || row.pendingWebNavigation == true { continue }
            }
            guard row.canClear(audible: tab.audible, meeting: tab.meeting, pictureInPicture: tab.pictureInPicture),
                owner.canManageTab(row.id, in: space.id, workspace: workspace)
            else { continue }
            eligible.append(row.id)
        }
        guard ids.count == source.tabs.count else { return nil }
        self.source = source
        context = revisions.context
        profile = space.profileID
        name = space.name
        proposal = enabled && !eligible.isEmpty ? Proposal(space: space.id, tabs: eligible) : nil
    }

    func frame(presentation: UUID) -> Data? {
        let frame = Frame(
            window: source.window, space: source.space, presentation: presentation,
            style: style, name: name, enabled: proposal != nil)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 32768 else { return nil }
        return bytes
    }
}
