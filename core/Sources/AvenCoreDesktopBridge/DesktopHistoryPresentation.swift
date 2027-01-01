import AvenCore
import Foundation

/// One owner-loop binding per opening of a regular window's History sheet.
/// The host supplies a fresh observation before publication and dispatch.
final class DesktopHistoryPresentation {
    struct Scope: Equatable {
        let window: UUID
        let profile: UUID
        let generation: UUID
    }

    struct Lookup: Equatable {
        let scope: Scope
        let query: String
        let offset: Int
        let historyRevision: UUID
        let generation: UInt64?
        private let request: UUID?

        init(scope: Scope, query: String, offset: Int, historyRevision: UUID, generation: UInt64? = nil) {
            self.scope = scope
            self.query = query
            self.offset = offset
            self.historyRevision = historyRevision
            self.generation = generation
            // Keep a distinct read across returns to an earlier page or query.
            request = generation == nil ? nil : UUID()
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.request == rhs.request && lhs.generation == rhs.generation
                && lhs.scope == rhs.scope && lhs.historyRevision == rhs.historyRevision
                && lhs.offset == rhs.offset && lhs.query.utf8.elementsEqual(rhs.query.utf8)
        }
    }

    struct Action {
        let session: UUID
        let generation: UInt64
        let text: String
    }

    /// Sample the native field synchronously after committed input.
    struct Live {
        let session: UUID
        let generation: UInt64
        let text: String
        let focused: Bool
        let marked: Bool
    }

    struct Visit: Equatable {
        let match: HistoryMatch
        /// Approved, localized date and time for this exact match.
        let visited: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.match == rhs.match && lhs.match.title.utf8.elementsEqual(rhs.match.title.utf8)
                && lhs.match.url.absoluteString.utf8.elementsEqual(rhs.match.url.absoluteString.utf8)
                && lhs.visited.utf8.elementsEqual(rhs.visited.utf8)
        }
    }

    enum Page {
        case loading
        case failed(Lookup)
        case ready(Lookup, [Visit])
    }

    struct Source {
        var lookup: Lookup
        var workspace: Workspace
        var isPrivate: Bool
        var available: Bool
        var earlier: Bool
        var page: Page
    }

    enum Effect: Equatable {
        case done
        case earlier(UUID)
        case confirmClear(UUID)
        case open(UUID, URL)
        case page(Int)
    }

    private enum State: String, Encodable {
        case loading, failed, unavailable, ready
    }

    private struct Row: Encodable {
        let title, address, visited: String

        init(_ visit: Visit) {
            title = visit.match.displayTitle
            address = visit.match.url.absoluteString
            visited = visit.visited
        }
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let generation: UInt64?
        let profile: String
        let state: State
        let rows: [Row]
        let earlier, clear, newer, older: Bool
    }

    // A stale lookup is loading. Never keep its previous results as targets.
    private struct Evidence: Equatable {
        let lookup: Lookup?
        let profile: String
        let state: State
        let earlier: Bool
        let visits: [Visit]

        static let pageSize = 100
        static let unavailable = Self(lookup: nil, profile: "", state: .unavailable, earlier: false, visits: [])

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.lookup == rhs.lookup && lhs.profile.utf8.elementsEqual(rhs.profile.utf8)
                && lhs.state == rhs.state && lhs.earlier == rhs.earlier && lhs.visits == rhs.visits
        }

        var newer: Bool { (lookup?.offset ?? 0) > 0 }
        var older: Bool { visits.count > Self.pageSize && (lookup?.offset ?? 0) <= Int.max - Self.pageSize }

        func frame(session: UUID, revision: UInt64, generation: UInt64?) -> Frame {
            Frame(
                session: session, revision: revision, generation: generation, profile: profile, state: state,
                rows: visits.prefix(Self.pageSize).map(Row.init),
                earlier: earlier, clear: lookup != nil, newer: newer, older: older)
        }

        func effect(_ action: Data) -> Effect? {
            if action.elementsEqual("done".utf8) { return .done }
            guard let lookup else { return nil }
            let profile = lookup.scope.profile
            if earlier, action.elementsEqual("earlier".utf8) { return .earlier(profile) }
            if action.elementsEqual("clear".utf8) { return .confirmClear(profile) }
            if newer, action.elementsEqual("newer".utf8) { return .page(lookup.offset - Self.pageSize) }
            if older, action.elementsEqual("older".utf8) { return .page(lookup.offset + Self.pageSize) }
            let prefix = "open|".utf8
            guard action.starts(with: prefix) else { return nil }
            let value = action.dropFirst(prefix.count)
            guard let index = Int(String(decoding: value, as: UTF8.self)),
                value.elementsEqual(String(index).utf8), index < Self.pageSize, visits.indices.contains(index)
            else { return nil }
            return .open(profile, visits[index].match.url)
        }
    }

    private static let queryByteLimit = 8192
    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private var active: Evidence?

    private enum Editor {
        case disabled, initial, current(Lookup), unavailable, retired
    }

    private var editor: Editor
    private(set) var generation: UInt64 = 0

    init(scope: Scope, search: Bool = false) {
        self.scope = scope
        editor = search ? .initial : .disabled
    }

    func retire() {
        active = nil
        if case .disabled = editor { return }
        editor = .retired
    }

    /// The revision comes from the live history store, never a completion.
    func lookup(historyRevision: UUID) -> Lookup? {
        switch editor {
        case .initial:
            return request("", offset: 0, historyRevision: historyRevision)
        case .current(let previous):
            if previous.historyRevision == historyRevision { return previous }
            return request(previous.query, offset: 0, historyRevision: historyRevision)
        default: return nil
        }
    }

    @discardableResult
    private func request(_ query: String, offset: Int, historyRevision: UUID) -> Lookup {
        active = nil
        let next = Lookup(
            scope: scope, query: query, offset: offset, historyRevision: historyRevision, generation: generation)
        editor = .current(next)
        return next
    }

    /// Typing may outrun publication. Check the latest authorized lookup even
    /// when there is no actionable result frame between two commits.
    func commit(_ action: Action, live: Live, current: Source, admitted: Bool) -> Lookup? {
        guard case .current = editor else { return nil }
        // Read first so even a late callback observes revoked access. If the
        // editor remains authorized, invalid data for its own edit is terminal.
        let observed = read(current, admitted: admitted)
        guard case .current(let lookup) = editor, current.lookup == lookup,
            action.session == session, action.generation > generation
        else { return nil }
        guard observed != nil, revision > 0, generation < .max, action.generation == generation + 1,
            live.session == session, live.generation == action.generation, live.focused, !live.marked,
            action.text.utf8.count <= Self.queryByteLimit, action.text.utf8.elementsEqual(live.text.utf8),
            !action.text.utf8.elementsEqual(lookup.query.utf8),
            !action.text.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 })
        else { retire(); return nil }
        generation = action.generation
        return request(action.text, offset: 0, historyRevision: lookup.historyRevision)
    }

    func present(current: Source, admitted: Bool) -> Data? {
        active = nil
        guard revision < .max, let next = read(current, admitted: admitted) else { return nil }
        revision += 1
        let edit: UInt64?
        if case .disabled = editor { edit = nil } else { edit = generation }
        let frame = next.frame(session: session, revision: revision, generation: edit)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 2 * 1024 * 1024
        else { retire(); return nil }
        active = next
        return bytes
    }

    func isCurrent(current: Source, admitted: Bool) -> Bool {
        let observed = read(current, admitted: admitted)
        guard let active, observed == active else {
            active = nil
            return false
        }
        return true
    }

    func resolve(_ bytes: Data, current: Source, admitted: Bool) -> Effect? {
        guard isCurrent(current: current, admitted: admitted), let active else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|".utf8
        guard bytes.starts(with: prefix) else { return nil }
        self.active = nil
        guard bytes.count <= 96, let effect = active.effect(bytes.dropFirst(prefix.count)) else { return nil }
        if case .current(let lookup) = editor, case .page(let offset) = effect {
            request(lookup.query, offset: offset, historyRevision: lookup.historyRevision)
        }
        if effect == .done { retire() }
        return effect
    }

    private func accessibleProfile(_ current: Source) -> AvenProfile? {
        let workspace = current.workspace
        guard !current.isPrivate, current.available, workspace.protectedSpace(forProfile: scope.profile) == nil,
            let index = workspace.spaceIndex(workspace.selectedSpaceID)
        else { return nil }
        let space = workspace.spaces[index]
        guard space.protection == nil else { return nil }
        if let tab = space.selectedTabID {
            guard space.tabs.contains(where: { $0.id == tab }), workspace.profile(forTab: tab) == scope.profile
            else { return nil }
        } else if space.profileID != scope.profile {
            return nil
        }
        let profiles = workspace.profiles.filter { $0.id == scope.profile }
        return profiles.count == 1 ? profiles.first : nil
    }

    private func read(_ current: Source, admitted: Bool) -> Evidence? {
        let lookup = current.lookup
        guard admitted, lookup.scope == scope else { retire(); return nil }
        if case .retired = editor { return nil }
        if case .unavailable = editor { return .unavailable }
        guard let profile = accessibleProfile(current) else {
            if case .disabled = editor { return .unavailable }
            active = nil
            editor = .unavailable
            return .unavailable
        }
        switch editor {
        case .disabled where lookup.generation == nil: break
        case .current(let expected) where lookup == expected: break
        default: return nil
        }
        guard lookup.offset >= 0, lookup.offset.isMultiple(of: Evidence.pageSize),
            lookup.query.utf8.count <= Self.queryByteLimit, Self.valid(profile.name, limit: 255)
        else { return nil }
        let state: State
        var visits: [Visit] = []
        switch current.page {
        case .failed(let loaded) where loaded == lookup:
            state = .failed
        case .ready(let loaded, let rows) where loaded == lookup:
            guard rows.count <= Evidence.pageSize + 1,
                rows.allSatisfy({
                    $0.match.isProfileHistoryDestination && NavigationInput.isAllowed($0.match.url)
                        && Self.valid($0.match.displayTitle, limit: 4096)
                        && Self.valid($0.match.url.absoluteString, limit: 16_384) && Self.valid($0.visited, limit: 255)
                })
            else { return nil }
            state = .ready
            visits = rows
        default:
            state = .loading
        }
        return Evidence(lookup: lookup, profile: profile.name, state: state, earlier: current.earlier, visits: visits)
    }

    private static func valid(_ text: String, limit: Int) -> Bool {
        text.utf8.count <= limit && text.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
            && !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
    }
}
