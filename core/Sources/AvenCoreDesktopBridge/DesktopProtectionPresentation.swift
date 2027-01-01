import AvenCore
import Foundation

/// Inactive global switches only. Hosts retain engine admission, persistence and site exceptions.
final class DesktopProtectionPresentation {
    typealias Navigation = DesktopSettingsNavigation

    struct MacSnapshot {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let preferences: BrowserPreferences
    }

    enum Availability {
        /// Only for the Content blocking pane built without AVEN_LORICA.
        case macFallback(MacSnapshot, enabled: Bool)
        case windows(enabled: Bool)
        case lorica
    }

    enum Effect: Equatable {
        case ads(Bool)
        case trackers(Bool)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let ads, trackers, enabled: Bool

        func effect(_ bytes: Data) -> Effect? {
            guard enabled else { return nil }
            if bytes.elementsEqual((ads ? "ads|0" : "ads|1").utf8) { return .ads(!ads) }
            if bytes.elementsEqual((trackers ? "trackers|0" : "trackers|1").utf8) { return .trackers(!trackers) }
            return nil
        }
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Navigation.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let access: UInt64?
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?

    init(navigation: Navigation, owner: DesktopWorkspace) {
        self.navigation = navigation
        self.owner = owner
        macSource = nil
    }

    init(navigation: Navigation, macSource: UUID) {
        self.navigation = navigation
        self.macSource = macSource
    }

    func retire() { delivery.retire() }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability)
        -> Data?
    {
        delivery.present { read(scope, current, admitted, availability) }
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        delivery.isCurrent { read($0, current, admitted, availability) }
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        delivery.resolve(data, read: { read($0, current, admitted, availability) }) { $0.frame.effect($1) }
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.privacy)
        else { return nil }
        let style: String
        let enabled: Bool
        let sourceRevision: UInt64
        let access: UInt64?
        let blocking: ContentBlockingPreferences
        switch (host, availability) {
        case (.macOS, .macFallback(let mac, let available)):
            guard mac.scope == scope, mac.source == macSource else { return nil }
            style = "mac"
            enabled = available
            sourceRevision = mac.revision
            access = nil
            blocking = mac.preferences.contentBlocking
        case (.windows, .windows(let available)):
            guard let owner, !owner.visiting, let workspace = owner.snapshot,
                owner.spaceIsAccessible(workspace.selectedSpaceID)
            else { return nil }
            style = "windows"
            enabled = available
            sourceRevision = owner.revision
            access = owner.protectedAccessRevision
            blocking = (workspace.preferences ?? BrowserPreferences()).contentBlocking
        default: return nil
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: style,
            ads: blocking.blockAds, trackers: blocking.blockTrackers, enabled: enabled)
        return Presentation(scope: scope, frame: frame, sourceRevision: sourceRevision, access: access)
    }
}
