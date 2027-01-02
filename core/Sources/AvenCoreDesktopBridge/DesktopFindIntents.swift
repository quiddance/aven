import AvenCore
import Foundation

/// One adapter per window. Keep this on the owning loop, including the deferred dispatch pass.
final class DesktopFindIntents<Page: Equatable> {
    typealias Session = FindSession<Page>
    typealias Effect = Session.Effect

    /// Allocate once per native root. Capture the source identity before deferring the batch.
    final class Root {}

    typealias Modifiers = FindWireIntent.Modifiers
    typealias Navigation = FindWireIntent.Navigation

    final class Pending {
        let navigation: Navigation
        fileprivate let field: Session.Presentation
        fileprivate let generation, revision: UInt64
        fileprivate var consumed = false

        fileprivate init(navigation: Navigation, field: Session.Presentation, generation: UInt64, revision: UInt64) {
            self.navigation = navigation
            self.field = field
            self.generation = generation
            self.revision = revision
        }
    }

    enum Delivery {
        case ignored
        case apply([Effect])
        case deferred(Pending)
    }

    private(set) var session: Session
    private var root: Root?
    private var generation: UInt64 = 0
    private(set) var revision: UInt64 = 0
    private(set) var canNavigate = false

    init(host: Session.Host) {
        session = Session(host: host)
    }

    /// Retire before attempting a replacement mount, even when the new document has the same URL.
    func retire() -> [Effect] {
        root = nil
        canNavigate = false
        return session.pageChanged(to: nil)
    }

    /// Only after a complete snapshot seeded with session.query has succeeded.
    func bind(_ source: Root, generation: UInt64, revision: UInt64, on page: Page) -> [Effect]? {
        bind(
            source, generation: generation, revision: revision, on: page,
            opening: .find(forward: true, next: false, focus: true), admitted: true, composing: false
        )
    }

    /// A newly mounted field cannot continue a search from an earlier presentation.
    func bind(
        _ source: Root, generation: UInt64, revision: UInt64, on page: Page,
        opening command: BrowserCommandIntent, admitted: Bool, composing: Bool
    ) -> [Effect]? {
        guard root == nil, generation > self.generation, revision > 0, admitted, !composing,
            case .find(let forward, false, let focus) = command, !focus || forward
        else { return nil }
        root = source
        self.generation = generation
        self.revision = revision
        canNavigate = true
        return session.present(on: page, forward: forward, next: false, focus: focus)
    }

    /// After draining field edits, recheck the command's captured scope and current eligibility.
    func perform(
        _ command: BrowserCommandIntent, from source: Root, generation: UInt64, revision: UInt64,
        on page: Page, admitted: Bool, composing: Bool
    ) -> [Effect]? {
        guard owns(source, generation: generation, on: page), revision == self.revision,
            canNavigate, admitted, !composing,
            case .find(let forward, let next, let focus) = command, next != focus, !focus || forward
        else { return nil }
        return session.present(on: page, forward: forward, next: next, focus: focus)
    }

    /// An authoritative snapshot replaces the query only after the view accepts its newer revision.
    func replace(_ text: String, revision: UInt64, from source: Root, generation: UInt64, on page: Page)
        -> [Effect]?
    {
        guard source === root, generation == self.generation, revision > self.revision,
            let field = session.presentation, field.page == page
        else { return nil }
        self.revision = revision
        canNavigate = true
        return session.submit(text, from: field)
    }

    func owns(_ source: Root, generation: UInt64, on page: Page) -> Bool {
        source === root && self.generation == generation && session.presentation?.page == page
    }

    /// A stop callback can open and close another field before focus is restored.
    func dismissed(generation: UInt64) -> Bool {
        root == nil && self.generation == generation && session.presentation == nil
    }

    struct Buttons {
        let previous, next, close: Bool
    }

    func ingest(
        _ data: Data, from source: Root, on page: Page,
        buttons: Buttons
    ) -> Delivery {
        guard source === root, let field = session.presentation, field.page == page,
            let wire = FindWireIntent.decode(data), wire.generation == generation
        else { return .ignored }
        // Check the accepted frame before dismissing or advancing the missing-edit guard.
        if wire.action == "find.previous" && !buttons.previous { return .ignored }
        if wire.action == "find.next" && !buttons.next { return .ignored }
        if wire.action == "find.close" {
            guard buttons.close else { return .ignored }
            root = nil
            canNavigate = false
            return .apply(session.dismiss(field, returnFocusTo: page))
        }
        guard let number = wire.queryRevision, number >= revision else { return .ignored }
        if let text = wire.edit {
            guard number > revision else { return .ignored }
            revision = number
            canNavigate = true
            return .apply(session.submit(text, from: field))
        }
        // A newer tag without its edit is evidence of missing text. Never pair it with the old query.
        if number > revision || (wire.error != nil && number == .max) {
            revision = number
            canNavigate = false
            return .apply(session.submit("", from: field))
        }
        guard canNavigate, let navigation = wire.navigation else { return .ignored }
        return .deferred(Pending(navigation: navigation, field: field, generation: generation, revision: revision))
    }

    /// Drain edits and failures before this pass. Recheck native eligibility, including composition.
    func dispatch(_ pending: Pending, on page: Page, eligible: Bool) -> [Effect] {
        guard !pending.consumed else { return [] }
        pending.consumed = true
        guard eligible, canNavigate, pending.field === session.presentation, pending.field.page == page,
            pending.generation == generation, pending.revision == revision
        else { return [] }
        let forward: Bool
        switch pending.navigation {
        case .submit(let keys): forward = !keys.shift
        case .previous: forward = false
        case .next: forward = true
        }
        return session.submit(session.query, from: pending.field, forward: forward, next: true)
    }

    func rejected(_ token: Session.Request) {
        session.rejected(token)
    }

    @discardableResult
    func receive(_ token: Session.Request, on page: Page, total: Int, ordinal: Int, final: Bool?) -> Bool {
        session.receive(token, on: page, total: total, ordinal: ordinal, final: final)
    }
}
