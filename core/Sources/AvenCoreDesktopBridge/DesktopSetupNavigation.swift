import AvenCore
import Foundation

/// Inactive Getting Started navigation. The host must re-read the live page
/// and retire this opening on departure. The setup flow owns all transitions.
final class DesktopSetupNavigation {
    typealias Setup = DesktopSetupBlocking
    typealias Observation = DesktopSetupDefault.Observation

    enum Proposal: String { case back, skip, next, save }
    private enum Page: String, Encodable { case blocking, defaultBrowser, search }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: Setup.Style
        let page: Page
        let isDefault: Bool
    }

    private struct Presentation: DesktopSettingsEvidence {
        var scope: Setup.Scope { source.scope }
        let source: Setup.Source
        let observation: Observation?
        let frame: Frame
    }

    private let scope: Setup.Scope
    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }

    init(scope: Setup.Scope) {
        self.scope = scope
    }

    private func read(_ source: Setup.Source, _ observation: Observation?) -> Presentation? {
        guard scope.admits(source) else { return nil }
        let page: Page
        let isDefault: Bool
        switch (scope.style, source.page, observation) {
        case (.mac, .mac(.blocking), nil), (.windows, .windows(.blocking, _), nil):
            page = .blocking
            isDefault = false
        case (.mac, .mac(.defaultBrowser), .mac(let active, _)):
            page = .defaultBrowser
            isDefault = active
        case (.windows, .windows(.defaultBrowser, _), .windows(let status)):
            page = .defaultBrowser
            isDefault = status == .both
        case (.mac, .mac(.search), nil), (.windows, .windows(.search, true), nil):
            page = .search
            isDefault = false
        default: return nil
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: scope.style,
            page: page, isDefault: isDefault)
        return Presentation(source: source, observation: observation, frame: frame)
    }

    func present(_ source: Setup.Source, observation: Observation? = nil) -> Data? {
        delivery.present { read(source, observation) }
    }

    func resolve(_ bytes: Data, current: Setup.Source, observation: Observation? = nil) -> Proposal? {
        delivery.resolve(bytes, read: { _ in read(current, observation) }) { shown, action in
            let primary: Proposal = shown.frame.page == .search ? .save : .next
            return [Proposal.back, .skip, primary].first { action.elementsEqual("setupNavigation|\($0.rawValue)".utf8) }
        }
    }

    func retire() {
        delivery.retire()
    }
}
