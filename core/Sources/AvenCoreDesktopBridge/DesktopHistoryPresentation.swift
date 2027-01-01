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

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.scope == rhs.scope && lhs.historyRevision == rhs.historyRevision
                && lhs.offset == rhs.offset && lhs.query.utf8.elementsEqual(rhs.query.utf8)
        }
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

        func frame(session: UUID, revision: UInt64) -> Frame {
            Frame(
                session: session, revision: revision, profile: profile, state: state,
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

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let scope: Scope
    private var active: Evidence?

    init(scope: Scope) {
        self.scope = scope
    }

    func retire() {
        active = nil
    }

    func present(current: Source, admitted: Bool) -> Data? {
        retire()
        guard revision < .max, let next = read(current, admitted: admitted) else { return nil }
        revision += 1
        guard let bytes = try? JSONEncoder().encode(next.frame(session: session, revision: revision)),
            bytes.count <= 2 * 1024 * 1024
        else { return nil }
        active = next
        return bytes
    }

    func isCurrent(current: Source, admitted: Bool) -> Bool {
        guard let active, read(current, admitted: admitted) == active else {
            retire()
            return false
        }
        return true
    }

    func resolve(_ bytes: Data, current: Source, admitted: Bool) -> Effect? {
        guard isCurrent(current: current, admitted: admitted), let active else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|".utf8
        guard bytes.starts(with: prefix) else { return nil }
        retire()
        guard bytes.count <= 96 else { return nil }
        return active.effect(bytes.dropFirst(prefix.count))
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
        guard admitted, lookup.scope == scope else { return nil }
        guard let profile = accessibleProfile(current) else { return .unavailable }
        guard lookup.offset >= 0, lookup.offset.isMultiple(of: Evidence.pageSize),
            lookup.query.utf8.count <= 8192, Self.valid(profile.name, limit: 255)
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
