import AvenCore
import Foundation

/// One synthetic selected-profile Library session. The host supplies a completed
/// page for the precise request and replaces it synchronously on evidence changes.
/// Resolving a proposal never performs a transfer, file or repository operation.
final class DesktopWindowDownloads: DesktopWindowDrawer {
    typealias Rows = DesktopDownloadRows

    enum Proposal {
        case back, downloads, filter(Rows.FilterProposal), row(Rows.Target)
    }

    struct Request {
        let profile: UUID
        let value: DownloadFilter
        let revision: UUID
        fileprivate let ticket: UUID
    }

    let location: DesktopWindowOpening
    let editor = UUID()
    var live: DesktopArchiveSearch.Live
    private weak var owner: DesktopWorkspace?
    private(set) var retired = false
    private var generation: UInt64 = 0
    private var presented: (revision: UInt64, generation: UInt64)?
    private var stamp: Rows.Stamp?
    private var queries = DownloadQueries()
    private var filter: DownloadFilter
    private var ticket = UUID()
    private var items: [Rows.Item]?
    private lazy var rows = Rows(
        host: location.host == .mac ? .mac : .windows, window: location.scope.window, menus: true
    ) { [weak self] in self?.selection() }

    init?(owner: DesktopWorkspace, location: DesktopWindowOpening, filter: DownloadFilter) {
        guard location.scope.profiles == .selected, !filter.mediaOnly, filter.query.isEmpty,
            filter.profile == nil || filter.profile == location.scope.profile
        else { return nil }
        self.owner = owner
        self.location = location
        self.filter = filter
        live = .init(
            scope: location.scope, editor: editor, generation: 0, text: "", focused: false, marked: false,
            restoring: false)
    }

    func retire() {
        retired = true
        stamp = nil
        presented = nil
        items = nil
        live.text = ""
        filter = DownloadFilter()
        owner = nil
        rows.retire()
    }

    /// Even “All Profiles” stays within this opening's selected profile.
    var request: Request? {
        guard !retired else { return nil }
        guard let owner, location.current(owner) else { retire(); return nil }
        return Request(profile: location.scope.profile, value: filter, revision: queries.revision, ticket: ticket)
    }

    func supply(_ result: [Rows.Item], for request: Request) -> Bool {
        guard let current = self.request, queries.isCurrent(request.revision), current.ticket == request.ticket
        else { return false }
        guard result.allSatisfy({ $0.record.profile == current.profile }) else {
            retire()
            return false
        }
        // Replacing a snapshot revokes every older row callback, even within
        // the same search. Only a different filter needs a new row lifetime.
        ticket = UUID()
        stamp = nil
        items = result
        return true
    }

    private var editorCurrent: Bool {
        !retired && !live.restoring && live.restoreToken == nil
            && live.current(scope: location.scope, editor: editor, generation: generation, query: filter.query)
    }

    private func selection() -> Rows.Selection? {
        guard editorCurrent, let owner, let request, let items else { return nil }
        let scope = location.scope
        let child = scope.window == owner.primaryWindowID ? nil : scope.window
        guard let model = owner.commandSnapshot(in: child) else { return nil }
        return Rows.Selection(
            scope: scope, workspace: model, accessRevision: owner.protectedAccessRevision, items: items,
            filter: .init(value: request.value, revision: request.revision, profiles: [request.profile]))
    }

    func matchesFrame(_ revision: UInt64) -> Bool {
        editorCurrent && stamp != nil && presented?.revision == revision && presented?.generation == generation
    }

    func frame(revision: UInt64) -> Data? {
        guard editorCurrent, let update = rows.refresh(), !update.bytes.isEmpty else { return nil }
        presented = (revision, generation)
        stamp = update.stamp
        return location.encode(update.bytes, live: live, stamp: update.stamp)
    }

    private func replace(_ value: DownloadFilter) {
        filter = value
        _ = queries.reset()
        stamp = nil
        items = nil
    }

    func commit(_ action: DesktopArchiveSearch.Action, revision: UInt64) -> Bool {
        guard !retired, presented?.revision == revision, action.generation > generation else { return false }
        guard !live.restoring, live.restoreToken == nil,
            live.accepts(action, scope: location.scope, editor: editor, generation: generation, query: filter.query)
        else {
            retire()
            return false
        }
        generation = action.generation
        var next = filter
        next.query = action.text
        replace(next)
        return true
    }

    func resolve(_ payload: String, revision: UInt64) -> Proposal? {
        guard presented?.revision == revision, presented?.generation == generation else { return nil }
        let prefix = "1|\(opening.uuidString)|\(generation)|"
        guard payload.hasPrefix(prefix) else { return nil }
        guard editorCurrent else { retire(); return nil }
        // Progress may replace the rows before the host drains Back. The
        // published editor still owns dismissal, but no longer owns row actions.
        let action = payload.dropFirst(prefix.count)
        if action == "back" {
            retire()
            return .back
        }
        guard let stamp else { return nil }
        self.stamp = nil
        presented = nil
        if action == "downloads" { return .downloads }
        guard action.hasPrefix("action|") else { return nil }
        let bytes = Data(action.dropFirst("action|".count).utf8)
        if let proposal = rows.resolveFilter(bytes, from: stamp) {
            replace(proposal.value)
            return .filter(proposal)
        }
        return rows.resolve(bytes, from: stamp).map(Proposal.row)
    }
}
