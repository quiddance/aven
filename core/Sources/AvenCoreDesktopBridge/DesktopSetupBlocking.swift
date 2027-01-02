import AvenCore
import Foundation

/// Inactive Getting Started choices. Use a fresh opening whenever the blocking
/// page is entered. The setup owner retains the draft and all save decisions.
final class DesktopSetupBlocking {
    enum Style: String, Encodable { case mac, windows }

    struct Scope: DesktopDeliveryScope {
        let window, opening: UUID
        let style: Style
        let profiles: Set<UUID>

        func admits(_ source: Source) -> Bool {
            admits(source.scope, admitted: source.admitted, revision: source.revision)
        }

        func admits(_ current: Scope, admitted: Bool, revision: UInt64) -> Bool {
            current == self && admitted && revision > 0 && !profiles.isEmpty
        }
    }

    enum Page: Equatable {
        case mac(BrowserMigrationStep)
        case windows(DesktopOnboarding.Page, available: Bool)
    }

    /// Read from the current setup owner, including admission and a revision
    /// advanced on draft replacement, access changes or capability turnover.
    struct Source: Equatable {
        var scope: Scope
        var revision: UInt64
        var admitted: Bool
        var page: Page
        var draft: BrowserMigrationOptions
    }

    enum Proposal: Equatable {
        case ads(Bool), trackers(Bool)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: Style
        let ads, trackers, enabled: Bool
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: DesktopSetupBlocking.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let draft: BrowserMigrationOptions
    }

    private let scope: Scope
    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }

    init(scope: Scope) {
        self.scope = scope
    }

    private func read(_ source: Source) -> Presentation? {
        guard scope.admits(source) else { return nil }
        let enabled: Bool
        switch (scope.style, source.page) {
        case (.mac, .mac(.blocking)): enabled = true
        case (.windows, .windows(.blocking, let available)): enabled = available
        default: return nil
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: scope.style,
            ads: source.draft.blockAds, trackers: source.draft.blockTrackers, enabled: enabled)
        return Presentation(scope: scope, frame: frame, sourceRevision: source.revision, draft: source.draft)
    }

    func present(_ source: Source) -> Data? {
        delivery.present { read(source) }
    }

    func retire() {
        delivery.retire()
    }

    func resolve(_ bytes: Data, current: Source) -> Proposal? {
        delivery.resolve(bytes, read: { _ in read(current) }) { shown, action in
            let frame = shown.frame
            guard frame.enabled else { return nil }
            if action.elementsEqual((frame.ads ? "setupAds|0" : "setupAds|1").utf8) { return .ads(!frame.ads) }
            if action.elementsEqual((frame.trackers ? "setupTrackers|0" : "setupTrackers|1").utf8) {
                return .trackers(!frame.trackers)
            }
            return nil
        }
    }
}
