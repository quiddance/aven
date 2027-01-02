import AvenCore
import Foundation

/// Inactive lesson proposals only. The setup owner supplies fresh observations,
/// rotates the opening on re-entry and owns all progress and completion.
final class DesktopSetupTour {
    typealias Scope = DesktopSetupBlocking.Scope

    enum Observation {
        case mac(
            progress: OnboardingProgress, tourRequested: Bool, importOnly: Bool, pending: Bool, shortcut: String?,
            failure: DesktopSetupReady.Failure? = nil)
        case windows(page: DesktopOnboarding.Page, profile: UUID?, replay: Bool)
    }

    struct Source {
        var scope: Scope
        var revision: UInt64
        var admitted: Bool
        var observation: Observation
    }

    enum Proposal: Equatable {
        case back, next, skip, finish
    }

    private enum Lesson: String, Encodable {
        case spaces, pins, commandBar, splits, glance

        init(_ feature: OnboardingFeature) {
            switch feature {
            case .spaces: self = .spaces
            case .pins: self = .pins
            case .commandBar: self = .commandBar
            case .splits: self = .splits
            case .glance: self = .glance
            }
        }

        init?(_ page: DesktopOnboarding.Page) {
            switch page {
            case .spaces: self = .spaces
            case .pins: self = .pins
            case .commandBar: self = .commandBar
            case .splits: self = .splits
            case .glance: self = .glance
            default: return nil
            }
        }
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: DesktopSetupBlocking.Style
        let lesson: Lesson
        let replay: Bool
        let shortcut: String?
        let failure: DesktopSetupReady.Failure?
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: DesktopSetupBlocking.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let profile: UUID?
        // String equality alone also accepts a canonically equivalent replacement.
        let shortcutBytes: Data?
    }

    private let scope: Scope
    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }

    init(scope: Scope) {
        self.scope = scope
    }

    private func read(_ source: Source) -> Presentation? {
        let lesson: Lesson
        let replay: Bool
        let profile: UUID?
        let shortcut: String?
        let failure: DesktopSetupReady.Failure?
        switch (scope.style, source.observation) {
        case (.mac, .mac(let progress, true, false, true, let label, let error)):
            guard case .tour(let feature) = progress.step else { return nil }
            lesson = Lesson(feature)
            if let label {
                guard lesson == .commandBar, label.utf8.count <= 256,
                    DesktopProfilePicker.validLabel(label),
                    !label.unicodeScalars.contains(where: {
                        $0.value == 0x2028 || $0.value == 0x2029
                    })
                else { return nil }
            }
            shortcut = label
            failure = error
            replay = false
            profile = nil
        case (.windows, .windows(let page, let id, let isReplay)):
            guard let current = Lesson(page) else { return nil }
            if isReplay {
                guard id == nil else { return nil }
            } else {
                guard let id, scope.profiles.contains(id) else { return nil }
            }
            lesson = current
            shortcut = nil
            failure = nil
            replay = isReplay
            profile = id
        default: return nil
        }
        if replay {
            // Windows Help replay has no draft or setup profile authority.
            guard source.scope == scope, source.admitted, source.revision > 0, scope.profiles.isEmpty else {
                return nil
            }
        } else {
            guard scope.admits(source.scope, admitted: source.admitted, revision: source.revision) else { return nil }
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: scope.style, lesson: lesson,
            replay: replay, shortcut: shortcut, failure: failure)
        return Presentation(
            scope: scope, frame: frame, sourceRevision: source.revision, profile: profile,
            shortcutBytes: shortcut.map { Data($0.utf8) })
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
            if action.elementsEqual("setupTour|back".utf8) {
                return frame.replay && frame.lesson == .spaces ? nil : .back
            }
            if frame.style == .windows && frame.lesson == .glance {
                return action.elementsEqual("setupTour|finish".utf8) ? .finish : nil
            }
            if action.elementsEqual("setupTour|next".utf8) { return .next }
            if action.elementsEqual("setupTour|skip".utf8) { return .skip }
            return nil
        }
    }
}
