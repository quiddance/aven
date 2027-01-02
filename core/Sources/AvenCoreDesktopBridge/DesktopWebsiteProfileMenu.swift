import AvenCore
import Foundation

/// An addressed tab's Website Profile menu. Selecting a rule never navigates or changes the workspace here.
final class DesktopWebsiteProfileMenu {
    typealias Scope = DesktopSpaceAccess.Scope
    typealias Source = DesktopSpaceAccess.Source

    enum Effect: Equatable {
        case choose(space: UUID, tab: UUID, host: String, expected: UUID?, profile: UUID?)
    }

    private struct Page: Equatable {
        let address: String
        let host: String
        let rule: UUID?
        let spaceProfile: UUID
        let effective: UUID
        let explicitProfile: UUID?
        let pinned: Bool
        let saved: String?
        let folder: UUID?
        let pending: Bool
        let keepsSource: Bool
    }

    private typealias Delivery = DesktopProfileMenuDelivery<Page>
    private let delivery = Delivery(.website)
    private let access: DesktopSpaceAccess
    private let scope: Scope
    private let tab: UUID
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }

    var isActive: Bool { delivery.isActive }

    convenience init(scope: Scope, macSource: UUID, tab: UUID) {
        self.init(scope: scope, access: .init(macSource: macSource), tab: tab)
    }

    convenience init(scope: Scope, owner: DesktopWorkspace, tab: UUID) {
        self.init(scope: scope, access: .init(owner: owner), tab: tab)
    }

    init(scope: Scope, access: DesktopSpaceAccess, tab: UUID) {
        self.scope = scope
        self.tab = tab
        self.access = access
    }

    /// A missing native command may be omitted. A visible command whose
    /// projection fails must instead invalidate the entire opening.
    static func offered(for row: AvenTab, on evidence: DesktopSpaceAccess.Evidence) -> Bool {
        switch evidence {
        case .macOS: !row.isSharedEssential && row.assignableWebsiteHost != nil
        case .windows: row.canSetDesktopWebsiteProfile
        }
    }

    func retire() { delivery.retire() }

    private func read(_ current: Source) -> (opening: Delivery.Opening, workspace: Workspace)? {
        guard
            let (snapshot, space, row, effective) = access.regularTab(
                tab, source: current, scope: scope, session: session),
            Self.offered(for: row, on: snapshot.evidence),
            let host = row.assignableWebsiteHost, DesktopProfilePicker.validLabel(host),
            WebsiteProfile.host(from: host) == host
        else { return nil }
        let workspace = snapshot.workspace
        let rule = workspace.websiteProfile(for: row.url, isPrivate: false)
        let page = Page(
            address: row.url.absoluteString, host: host, rule: rule, spaceProfile: space.profileID,
            effective: effective, explicitProfile: row.profileID, pinned: row.pinned,
            saved: row.pinnedURL?.absoluteString,
            folder: row.folderID, pending: row.pendingWebNavigation == true, keepsSource: row.keepsSourceProfile == true
        )
        if row.liveItem != nil {
            return (
                .init(profiles: .init(source: snapshot.evidence, ids: [], labels: []), selected: 0, context: page),
                workspace
            )
        }
        guard rule == workspace.websiteProfiles?[host] else { return nil }
        let rows = snapshot.profileRows(in: space.id)
        guard !rows.isEmpty else { return nil }
        let selected: Int
        if let rule {
            guard let index = rows.firstIndex(where: { $0.id == rule }) else { return nil }
            selected = index + 1
        } else {
            selected = 0
        }
        let profiles = DesktopSpaceAccess.Profiles(
            source: snapshot.evidence, ids: rows.map(\.id), labels: rows.map(\.title))
        return (.init(profiles: profiles, selected: selected, context: page), workspace)
    }

    func present(_ current: Source) -> Data? { delivery.present(read(current)?.opening) }

    func nestedFrame(_ current: Source) -> DesktopCheckedMenu.ProfileFrame? {
        delivery.presentation(read(current)?.opening)?.frame
    }

    func isCurrent(_ current: Source) -> Bool { delivery.isCurrent(read(current)?.opening) }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard delivery.isActive else { return nil }
        let latest = read(current)
        guard let (page, profile) = delivery.resolve(bytes, current: latest?.opening),
            var copy = latest?.workspace
        else { return nil }
        // The Mac store supplies a normalized host. Spaces Manager supplies the page URL.
        let input: String
        switch current.availability {
        case .macOS: input = page.host
        case .windows: input = page.address
        }
        guard copy.setWebsiteProfile(profile, for: input, isPrivate: false),
            copy.websiteProfiles?[page.host] == profile
        else { return nil }
        return .choose(space: scope.space, tab: tab, host: page.host, expected: page.rule, profile: profile)
    }
}
