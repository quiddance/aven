import Foundation

/// One regular Library opening and one persistent editor on the workspace owner loop.
final class DesktopArchiveSearch {
    typealias Scope = DesktopLibraryArchive.Scope

    struct Action {
        let editor: UUID
        let generation: UInt64
        let text: String
        let clear: Bool
    }

    /// Independently read after the native change, including after Clear Search.
    struct Live {
        var scope: Scope
        var editor: UUID
        var generation: UInt64
        var text: String
        var focused: Bool
        var marked: Bool
        var restoring: Bool
    }

    struct Frame {
        let generation: UInt64
        let session: UUID
        let revision: UInt64
        let body: Data?
    }

    private weak var owner: DesktopWorkspace?
    private let opening: Scope
    private let editor: UUID
    private var presentation: Scope
    private var results: DesktopLibraryResults
    private var query = ""
    private(set) var generation: UInt64 = 0

    init(owner: DesktopWorkspace, scope: Scope, editor: UUID) {
        self.owner = owner
        self.opening = scope
        self.editor = editor
        self.presentation = scope
        self.results = DesktopLibraryResults(owner: owner, scope: scope, query: "")
    }

    private func matches(_ live: Live) -> Bool {
        owner != nil && live.scope == opening && live.editor == editor && !live.marked
    }

    private func current(_ live: Live) -> Bool {
        matches(live) && live.generation == generation && live.text.utf8.elementsEqual(query.utf8)
    }

    // Keep matching and archive validation in the subsequent results refresh.
    private func eligible(_ owner: DesktopWorkspace) -> Bool {
        let child = opening.window == owner.primaryWindowID ? nil : opening.window
        guard let state = owner.commandRevisions(in: child), child == nil || state.window?.owner === owner
        else { return false }
        var allowed = false
        owner.visitSnapshot(in: child) { allowed = opening.selectedSpace(in: $0) != nil }
        return allowed
    }

    func commit(_ action: Action, live: Live) -> Bool {
        guard action.generation > generation else { return false }
        guard let owner, matches(live), !live.restoring, action.editor == editor, !action.text.utf8.contains(0),
            generation < UInt64.max, action.generation == generation + 1,
            live.generation == action.generation, live.text.utf8.elementsEqual(action.text.utf8),
            action.clear ? !query.isEmpty && action.text.isEmpty : live.focused, eligible(owner)
        else {
            retire()
            return false
        }

        results.retire()
        let next = Scope(
            window: opening.window, space: opening.space, profile: opening.profile,
            isPrivate: opening.isPrivate, presentation: UUID(), profiles: opening.profiles)
        presentation = next
        generation = action.generation
        query = action.text
        results = DesktopLibraryResults(owner: owner, scope: next, query: query)
        return true
    }

    func refresh(live: Live) -> Frame {
        let body: Data?
        if current(live) {
            body = results.refresh(in: presentation, query: query, restoring: live.restoring)
        } else {
            body = nil
        }
        if body == nil { retire() }
        return Frame(generation: generation, session: results.session, revision: results.revision, body: body)
    }

    func resolve(_ bytes: Data, generation: UInt64, live: Live) -> DesktopLibraryArchive.Restore? {
        guard generation == self.generation else { return nil }
        guard current(live) else {
            results.retire()
            return nil
        }
        return results.resolve(bytes, in: presentation, query: query, restoring: live.restoring)
    }

    func retire() {
        results.retire()
        owner = nil
        query = ""
    }
}
