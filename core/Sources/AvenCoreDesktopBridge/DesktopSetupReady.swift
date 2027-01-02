import AvenCore
import Foundation

/// Inactive Ready proposals. Rotate the opening on re-entry and advance the
/// source revision whenever setup ownership, access or the draft changes.
final class DesktopSetupReady {
    typealias Scope = DesktopSetupBlocking.Scope

    enum Failure: String, Encodable { case save = "Couldn’t save setup." }

    enum Observation {
        case mac(
            progress: OnboardingProgress, tourRequested: Bool, importOnly: Bool, pending: Bool,
            awaitingChoice: Bool, reporting: Bool, failure: Failure?)
        case windows(page: DesktopOnboarding.Page, profile: UUID?)
    }

    struct Source {
        var scope: Scope
        var revision: UInt64
        var admitted: Bool
        var observation: Observation
    }

    enum Proposal: Equatable {
        case back, tour, finish, reporting(Bool)
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: DesktopSetupBlocking.Style
        let reporting: Bool?
        let failure: Failure?
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: DesktopSetupBlocking.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let profile: UUID?
        let draft: Bool?
    }

    private let scope: Scope
    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }

    init(scope: Scope) {
        self.scope = scope
    }

    private func read(_ source: Source) -> Presentation? {
        guard scope.admits(source.scope, admitted: source.admitted, revision: source.revision) else { return nil }
        let profile: UUID?
        let draft, reporting: Bool?
        let failure: Failure?
        switch (scope.style, source.observation) {
        case (.mac, .mac(let progress, false, false, true, let awaiting, let choice, let error)):
            // Save and Skip both advance from migration to the first tour
            // step. Explore starts the tour without advancing that index.
            guard case .tour(.spaces) = progress.step else { return nil }
            profile = nil
            draft = choice
            reporting = awaiting ? choice : nil
            failure = error
        case (.windows, .windows(.ready, let id?)):
            guard scope.profiles.contains(id) else { return nil }
            profile = id
            draft = nil
            reporting = nil
            failure = nil
        default: return nil
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: scope.style,
            reporting: reporting, failure: failure)
        return Presentation(scope: scope, frame: frame, sourceRevision: source.revision, profile: profile, draft: draft)
    }

    func present(_ source: Source) -> Data? {
        delivery.present { read(source) }
    }

    func retire() {
        delivery.retire()
    }

    func resolve(_ bytes: Data, current: Source) -> Proposal? {
        delivery.resolve(bytes, read: { _ in read(current) }) { shown, action in
            if action.elementsEqual("setupReady|tour".utf8) { return .tour }
            if action.elementsEqual("setupReady|finish".utf8) { return .finish }
            if shown.frame.style == .mac && action.elementsEqual("setupReady|back".utf8) { return .back }
            if let draft = shown.frame.reporting,
                action.elementsEqual((draft ? "setupReporting|0" : "setupReporting|1").utf8)
            {
                return .reporting(!draft)
            }
            return nil
        }
    }
}
