import AvenCore
import Foundation

/// Inactive connection indicator for one Page Actions opening on the browser executor.
final class DesktopConnectionBinding {
    enum Availability { case ready, pending, failed, hidden, blocked }

    struct Evidence: Equatable {
        var opening: UUID
        var selection: DesktopAddressBinding.Selection
        var nativePage: UUID
        var committedPage: UUID
        var availability: Availability
        var hasCertificate: Bool
        /// Set only for a native host that admits information-only private Page Actions.
        var privateInformation = false
    }

    struct Presentation: Encodable {
        let version = 1
        let window: UUID
        let token: UUID
        let security: Int
        let symbol, title, detail: String
        let inspect: Bool
    }

    struct Inspection: Equatable {
        let window, opening, tab, profile, page, document: UUID
        let isPrivate: Bool
    }

    private struct State {
        let evidence: Evidence
        let revision: UInt64
        let space: UUID
        let connection: PageConnection
    }

    private let scope: DesktopPageScope
    private let opening: UUID
    private let read: () -> Evidence?
    private var current: (token: UUID, state: State)?
    private var retired = false
    private var reading = false

    init(scope: DesktopPageScope, opening: UUID, read: @escaping () -> Evidence?) {
        self.scope = scope
        self.opening = opening
        self.read = read
    }

    func retire() {
        retired = true
        current = nil
    }

    private func fresh() -> State? {
        guard !retired, !reading else { return nil }
        reading = true
        defer { reading = false }
        guard let evidence = read(), !retired, evidence.opening == opening, evidence.availability == .ready,
            evidence.nativePage == evidence.committedPage,
            let match = scope.read(evidence.selection), let page = evidence.selection.page,
            let committed = page.committed, committed.id == page.document, committed.url == page.visible,
            var presentation = desktopPage(
                committed.url, committed.security, 1,
                allowInternal: !evidence.selection.isPrivate || evidence.privateInformation,
                validLocalPath: NavigationInput.isAllowed)
        else { return nil }
        presentation.hasCertificate = evidence.hasCertificate
        return State(
            evidence: evidence, revision: match.revision, space: match.workspace.selectedSpaceID,
            connection: presentation.connection)
    }

    func present() -> Presentation? {
        current = nil
        guard let state = fresh() else { return nil }
        let token = UUID()
        current = (token, state)
        let connection = state.connection
        return Presentation(
            window: state.evidence.selection.window, token: token, security: connection.security.rawValue,
            symbol: connection.symbol, title: connection.title, detail: connection.detail,
            inspect: connection.canInspect)
    }

    /// A target is valid only for immediate inspection by the matching native owner.
    func resolve(_ bytes: Data) -> Inspection? {
        guard let current, current.state.connection.canInspect else { return nil }
        let window = current.state.evidence.selection.window
        guard bytes.elementsEqual("1|\(window.uuidString)|\(current.token.uuidString)|certificate".utf8) else {
            return nil
        }
        self.current = nil
        guard let state = fresh(), state.connection.canInspect, state.evidence == current.state.evidence,
            state.space == current.state.space, state.revision == current.state.revision,
            let page = state.evidence.selection.page
        else { return nil }
        retire()
        return Inspection(
            window: window, opening: opening, tab: page.tab, profile: page.profile,
            page: state.evidence.nativePage, document: page.document, isPrivate: state.evidence.selection.isPrivate)
    }
}
