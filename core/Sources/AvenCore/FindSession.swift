/// Window-local Find state. PageID must identify a document, including its lifetime.
/// Hosts apply returned effects in order and own renderer IDs, composition and native focus.
package struct FindSession<PageID: Equatable> {
    package enum Host {
        case macOS
        case windows
    }

    /// Preserve the identity of the mounted field across repeated commands.
    package final class Presentation {
        package let page: PageID

        fileprivate init(page: PageID) {
            self.page = page
        }
    }

    /// One identity per search, including continuations. Never reuse it for a later reply.
    package final class Request {
        fileprivate init() {}
    }

    package enum Effect {
        case stop(PageID)
        case search(PageID, Request, text: String, forward: Bool, next: Bool)
        case focusField(Presentation)
        case focusPage(PageID)
    }

    package struct Matches: Equatable {
        // Unknown before the first nonnegative reply for that component.
        package fileprivate(set) var total: Int?
        package fileprivate(set) var ordinal: Int?
        // Some delivery paths omit Chromium's final-update flag.
        package fileprivate(set) var final: Bool?
    }

    private let host: Host
    private var request: Request?
    package private(set) var presentation: Presentation?
    package private(set) var query = ""
    package private(set) var matches: Matches?

    package init(host: Host) {
        self.host = host
    }

    /// Call after native presentation succeeds, using the resolved Find command.
    package mutating func present(on page: PageID, forward: Bool, next: Bool, focus: Bool) -> [Effect] {
        var effects = pageChanged(to: page)
        let alreadyOpen = presentation != nil
        let field = presentation ?? Presentation(page: page)
        presentation = field
        if !(host == .windows && alreadyOpen && focus) {
            effects += submit(query, from: field, forward: forward, next: next)
        }
        if focus { effects.append(.focusField(field)) }
        return effects
    }

    /// Only committed text and accepted commands enter the session.
    package mutating func submit(
        _ text: String, from field: Presentation, forward: Bool = true, next: Bool = false
    ) -> [Effect] {
        guard field === presentation else { return [] }
        // Chromium compares UTF-16 code units, not Swift's canonically equivalent strings.
        let continuing = next && request != nil && query.utf16.elementsEqual(text.utf16)
        query = text
        let searchable = host == .windows && text.utf8.contains(0) ? "" : text
        switch FindAction(query: searchable, forward: forward, next: continuing) {
        case .stop:
            request = nil
            matches = nil
            return [.stop(field.page)]
        case .search(let value, let forward, let next):
            let token = Request()
            request = token
            if !next { matches = Matches() }
            matches?.final = nil
            return [.search(field.page, token, text: value, forward: forward, next: next)]
        }
    }

    /// Report a rejected search before processing another command. A missing
    /// renderer request cannot be continued, even when the text is unchanged.
    package mutating func rejected(_ token: Request) {
        guard request === token else { return }
        request = nil
        matches = nil
    }

    /// Negative reply components mean unchanged. Zero matches is an explicit result.
    @discardableResult
    package mutating func receive(
        _ token: Request, on currentPage: PageID, total: Int, ordinal: Int, final: Bool?
    ) -> Bool {
        guard token === request, presentation?.page == currentPage, var result = matches else { return false }
        if total >= 0 { result.total = total }
        if total == 0 { result.ordinal = 0 }
        if ordinal >= 0 { result.ordinal = ordinal }
        if host == .windows && (result.total ?? 0) == 0 { result.ordinal = 0 }
        result.final = final
        matches = result
        return true
    }

    /// Retire the old binding before replacing a page, even at an unchanged URL.
    package mutating func pageChanged(to page: PageID?) -> [Effect] {
        guard let field = presentation, field.page != page else { return [] }
        return dismiss(field, returnFocusTo: nil)
    }

    package mutating func dismiss(_ field: Presentation, returnFocusTo currentPage: PageID?) -> [Effect] {
        guard field === presentation else { return [] }
        presentation = nil
        request = nil
        matches = nil
        guard currentPage == field.page else { return [.stop(field.page)] }
        return [.stop(field.page), .focusPage(field.page)]
    }
}
