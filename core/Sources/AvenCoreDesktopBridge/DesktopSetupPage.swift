import AvenCore
import Foundation

/// One setup page per opening. Present both frames together and retire the
/// opening before leaving. Only the setup flow may act on a proposal.
final class DesktopSetupPage {
    typealias Setup = DesktopSetupBlocking
    typealias Observation = DesktopSetupDefault.Observation
    typealias Frames = (body: Data, navigation: Data)

    enum Page { case blocking, defaultBrowser, search }

    enum Proposal: Equatable {
        case blocking(Setup.Proposal)
        case defaultBrowser(DesktopGeneralSettings.Effect)
        case search(SearchEngine)
        case navigation(DesktopSetupNavigation.Proposal)
    }

    private enum Body {
        case blocking(Setup)
        case defaultBrowser(DesktopSetupDefault)
        case search(DesktopSetupSearch)
    }

    private let scope: Setup.Scope
    private let body: Body
    private let navigation: DesktopSetupNavigation
    private var displayed: (source: Setup.Source, observation: Observation?)?
    private var retired = false

    let bodySession: UUID
    var navigationSession: UUID { navigation.session }
    var revision: UInt64 { navigation.revision }

    init(scope: Setup.Scope, page: Page) {
        self.scope = scope
        navigation = DesktopSetupNavigation(scope: scope)
        switch page {
        case .blocking:
            let owner = Setup(scope: scope)
            body = .blocking(owner)
            bodySession = owner.session
        case .defaultBrowser:
            let owner = DesktopSetupDefault(scope: scope)
            body = .defaultBrowser(owner)
            bodySession = owner.session
        case .search:
            let owner = DesktopSetupSearch(scope: scope)
            body = .search(owner)
            bodySession = owner.session
        }
    }

    private func clear() {
        displayed = nil
        navigation.retire()
        switch body {
        case .blocking(let owner): owner.retire()
        case .defaultBrowser(let owner): owner.retire()
        case .search(let owner): owner.retire()
        }
    }

    func retire() {
        retired = true
        clear()
    }

    func present(_ source: Setup.Source, observation: Observation? = nil) -> Frames? {
        guard !retired else { return nil }
        clear()
        switch body {
        case .blocking(let owner):
            return pair(owner.present(source), owner.revision, source, observation)
        case .defaultBrowser(let owner):
            guard let observation else { return nil }
            return pair(owner.present(source, observation: observation), owner.revision, source, observation)
        case .search(let owner):
            return pair(owner.present(source), owner.revision, source, observation)
        }
    }

    private func pair(_ data: Data?, _ bodyRevision: UInt64, _ source: Setup.Source, _ observation: Observation?)
        -> Frames?
    {
        // Advance both owners even if one projection is refused.
        let controls = navigation.present(source, observation: observation)
        guard let data, let controls, revision == bodyRevision, bodySession != navigationSession else {
            clear()
            return nil
        }
        displayed = (source, observation)
        return (data, controls)
    }

    func resolve(_ bytes: Data, current: Setup.Source, observation: Observation? = nil) -> Proposal? {
        guard let displayed else { return nil }
        let controls = scope.action(in: bytes, session: navigationSession, revision: revision) != nil
        guard controls || scope.action(in: bytes, session: bodySession, revision: revision) != nil else { return nil }
        // Even a malformed matching action or failed revalidation spends the pair.
        self.displayed = nil
        guard current == displayed.source, observation == displayed.observation else {
            clear()
            return nil
        }
        if controls {
            defer { clear() }
            return navigation.resolve(bytes, current: current, observation: observation).map(Proposal.navigation)
        }
        navigation.retire()
        switch body {
        case .blocking(let owner):
            return owner.resolve(bytes, current: current).map(Proposal.blocking)
        case .defaultBrowser(let owner):
            guard let observation else { return nil }
            return owner.resolve(bytes, current: current, observation: observation).map(Proposal.defaultBrowser)
        case .search(let owner):
            return owner.resolve(bytes, current: current).map(Proposal.search)
        }
    }

    func report(
        _ result: DesktopSetupDefault.Report, session: UUID, revision: UInt64,
        current: Setup.Source, observation: Observation
    ) -> Frames? {
        guard !retired, case .defaultBrowser(let owner) = body,
            let data = owner.report(
                result, session: session, revision: revision, current: current, observation: observation)
        else { return nil }
        return pair(data, owner.revision, current, observation)
    }
}
