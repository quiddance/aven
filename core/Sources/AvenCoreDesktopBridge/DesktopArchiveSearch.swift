import Foundation

/// One regular Library opening and one persistent editor on the workspace owner loop.
final class DesktopArchiveSearch {
    typealias Scope = DesktopLibraryArchive.Scope

    enum Host { case mac, windows }

    enum Issue: String {
        case queryTooLong = "Search Archived Tabs is too long."
    }

    struct Cancellation {
        let scope: Scope
        let editor: UUID
        let generation: UInt64
        let token: UInt64
    }

    struct Action {
        let editor: UUID
        let generation: UInt64
        let text: String
        let clear: Bool
    }

    /// Read before explicit Clear Search and after native typing or deletion.
    struct Live {
        var scope: Scope
        var editor: UUID
        var generation: UInt64
        var text: String
        var focused: Bool
        var marked: Bool
        var restoring: Bool
        var restoreToken: UInt64? = nil

        func current(scope: Scope, editor: UUID, generation: UInt64, query: String) -> Bool {
            self.scope == scope && self.editor == editor && !marked && self.generation == generation
                && text.utf8.elementsEqual(query.utf8)
        }

        func accepts(_ action: Action, scope: Scope, editor: UUID, generation: UInt64, query: String) -> Bool {
            guard generation < .max, action.generation == generation + 1, action.editor == editor,
                !action.text.utf8.contains(0)
            else { return false }
            if action.clear {
                // The button callback runs before Eidos applies the empty value.
                return action.text.isEmpty && !query.isEmpty
                    && current(scope: scope, editor: editor, generation: generation, query: query)
            }
            return focused && current(scope: scope, editor: editor, generation: action.generation, query: action.text)
        }
    }

    struct Frame {
        let opening: UUID
        let generation: UInt64
        let session: UUID
        let revision: UInt64
        let body: Data?
        let issue: Issue?
    }

    private weak var owner: DesktopWorkspace?
    private let host: Host
    private var cancelling = false
    private let opening: Scope
    private let editor: UUID
    private var presentation: Scope
    private var results: DesktopLibraryResults
    private var query = ""
    private(set) var generation: UInt64 = 0

    init(owner: DesktopWorkspace, scope: Scope, editor: UUID, host: Host = .mac) {
        self.host = host
        self.owner = owner
        self.opening = scope
        self.editor = editor
        self.presentation = scope
        self.results = DesktopLibraryResults(owner: owner, scope: scope, query: "")
    }

    func current(_ live: Live) -> Bool {
        owner != nil && live.current(scope: opening, editor: editor, generation: generation, query: query)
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

    private func accepts(_ action: Action, live: Live) -> Bool {
        owner != nil && live.accepts(action, scope: opening, editor: editor, generation: generation, query: query)
    }

    /// Compare and retire only the exact pending token, then return freshly sampled facts.
    /// A changed or missing restore must decline without touching a replacement.
    private func cancelPending(
        _ action: Action, live: Live, owner: DesktopWorkspace, cancel: (Cancellation) -> Live?
    ) -> Bool {
        guard live.restoring else { return live.restoreToken == nil }
        guard host == .windows, let token = live.restoreToken, token != 0 else { return false }
        let request = Cancellation(scope: opening, editor: editor, generation: generation, token: token)
        let child = opening.window == owner.primaryWindowID ? nil : opening.window
        guard let before = owner.commandRevisions(in: child) else { return false }
        let revision = owner.revision
        let access = owner.protectedAccessRevision
        cancelling = true
        defer { cancelling = false }
        results.retire()
        guard let after = cancel(request), self.owner === owner,
            !after.restoring, after.restoreToken == nil, accepts(action, live: after),
            let current = owner.commandRevisions(in: child),
            before.rows == current.rows, before.context == current.context, before.window === current.window,
            revision == owner.revision, access == owner.protectedAccessRevision, eligible(owner)
        else { return false }
        return true
    }

    func commit(_ action: Action, live: Live, cancel: (Cancellation) -> Live? = { _ in nil }) -> Bool {
        guard action.generation > generation else { return false }
        guard !cancelling, let owner, accepts(action, live: live), eligible(owner),
            cancelPending(action, live: live, owner: owner, cancel: cancel)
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
        let tooLong = host == .windows && query.utf8.count > 512
        if cancelling || !current(live) || (!live.restoring && live.restoreToken != nil) {
            body = nil
        } else if tooLong {
            if let owner, eligible(owner), !live.restoring {
                body = results.emptyStatus(in: presentation, query: query)
            } else {
                body = nil
            }
        } else {
            body = results.refresh(in: presentation, query: query, restoring: live.restoring)
        }
        if body == nil { retire() }
        return Frame(
            opening: opening.presentation, generation: generation, session: results.session, revision: results.revision,
            body: body, issue: body != nil && tooLong ? .queryTooLong : nil)
    }

    func resolve(_ bytes: Data, generation: UInt64, live: Live) -> DesktopLibraryArchive.Restore? {
        guard generation == self.generation else { return nil }
        guard !cancelling, current(live), live.restoreToken == nil else {
            results.retire()
            return nil
        }
        return results.resolve(bytes, in: presentation, query: query, restoring: live.restoring)
    }

    func retire() {
        results.close()
        owner = nil
        query = ""
    }
}
