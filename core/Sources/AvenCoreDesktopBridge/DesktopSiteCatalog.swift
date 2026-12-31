import AvenCore
import Foundation

/// One owner-loop binding for one opening of the Site Transparency detail.
final class DesktopSiteCatalog {
    typealias Navigation = DesktopSettingsNavigation

    /// Sample together at refresh and dispatch. Supply only an accessible selected page.
    /// Admission includes style readability, profile access and the native action gate.
    struct Live: Equatable {
        var scope: Navigation.Scope
        var current: Navigation.Host
        var admitted: Bool
        var source: UUID
        var revision: UInt64
        var generation: UInt64
        var query: String
        var page: URL?
        var preferences: BrowserPreferences
        var catalog: SiteStyleCatalog

        fileprivate var currentHost: String? {
            guard let page else { return nil }
            switch current {
            case .macOS:
                return SiteTransparencyRule.normalizedHost(page.absoluteString)
            case .windows:
                guard let scheme = page.scheme?.lowercased(), scheme == "http" || scheme == "https",
                    let host = page.host
                else { return nil }
                return SiteTransparencyRule.normalizedHost(host)
            }
        }

        fileprivate var windows: Bool {
            if case .windows = current { return true }
            return false
        }
    }

    enum Refresh: Equatable {
        case ignored, denied
        case frame(Data)
    }

    enum Request: Equatable {
        case add
        case current(String)
        case select(String)
        case edit(String)
    }

    private enum Badge: String, Encodable {
        case none, custom, off, css, hidden

        init(_ host: String, live: Live) {
            guard let rule = live.preferences.customTransparencyRule(for: host) else {
                self = .none
                return
            }
            if !live.windows && rule.appliesCustomCSS(transparent: live.preferences.transparentWebContent) {
                self = .css
            } else if !live.windows && rule.hiddenElements?.isEmpty == false {
                self = .hidden
            } else {
                self = rule.enabled ? .custom : .off
            }
        }
    }

    private struct Row: Encodable {
        let id: UUID
        let host: String
        let badge: Badge
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let platform: String
        let count: Int
        let current: Bool
        let selected: UUID?
        let rows: [Row]
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let navigation: Navigation
    private let source: UUID
    private let scope: Navigation.Scope
    private var identities = [String: UUID]()
    private var selected: String?
    private var last: Live?
    private var displayed: Frame?
    private var retired = false

    init(navigation: Navigation, source: UUID) {
        self.source = source
        self.navigation = navigation
        scope = navigation.snapshot.scope
    }

    func retire() {
        retired = true
        last = nil
        displayed = nil
        selected = nil
        identities.removeAll()
    }

    private func accepts(_ live: Live) -> Bool {
        !retired && live.source == source && live.scope == scope && navigation.snapshot.pane == .siteTransparency
            && navigation.accepts(scope, current: live.current, admitted: live.admitted)
            && !live.query.utf8.contains(0) && (!live.windows || live.query.utf8.count <= 16_384)
    }

    private func hosts(_ live: Live) -> [String] {
        live.preferences.transparencyHosts(catalog: live.catalog.hosts, matching: live.query)
    }

    private func deny() -> Refresh {
        retire()
        return .denied
    }

    func refresh(_ live: Live) -> Refresh {
        // Navigation admission can update capabilities. Never consult it with delayed facts.
        if let last, live.source == source,
            live.generation < last.generation || live.revision < last.revision
        {
            return .ignored
        }
        guard accepts(live), revision < UInt64.max else { return deny() }
        if let last {
            guard live.generation != last.generation || live.query.utf8.elementsEqual(last.query.utf8),
                live.revision != last.revision
                    || (live.page == last.page && live.catalog == last.catalog && live.preferences == last.preferences)
            else { return deny() }
        } else if live.generation != 0 || !live.query.isEmpty {
            return deny()
        }
        let visible = hosts(live)
        // Core strips one www. prefix. A stored rule can still start with www.
        guard
            visible.allSatisfy({ host in
                guard let normalized = SiteTransparencyRule.normalizedHost(host) else { return false }
                return normalized == host || "www." + normalized == host
            })
        else { return deny() }
        if let selected, !visible.contains(selected) { self.selected = nil }
        let rows = visible.map { host in
            let id = identities[host] ?? UUID()
            identities[host] = id
            return Row(id: id, host: host, badge: Badge(host, live: live))
        }
        revision += 1
        let frame = Frame(
            session: session, revision: revision, platform: live.windows ? "windows" : "mac",
            count: live.catalog.hosts.count, current: live.currentHost != nil,
            selected: selected.flatMap { identities[$0] }, rows: rows)
        guard let data = try? JSONEncoder().encode(frame) else { return deny() }
        last = live
        displayed = frame
        return .frame(data)
    }

    func resolve(_ bytes: Data, live: Live) -> Request? {
        guard let frame = displayed, let last else { return nil }
        let prefix = "1|\(session.uuidString)|\(revision)|"
        guard bytes.starts(with: prefix.utf8) else { return nil }
        displayed = nil
        guard accepts(live) else {
            retire()
            return nil
        }
        guard bytes.count <= prefix.utf8.count + 43, live == last, live.query.utf8.elementsEqual(last.query.utf8),
            hosts(live) == frame.rows.map(\.host)
        else { return nil }
        let suffix = bytes.dropFirst(prefix.utf8.count)
        if suffix.elementsEqual("add".utf8) { return .add }
        if suffix.elementsEqual("current".utf8), let host = live.currentHost { return .current(host) }
        guard let id = UUID(uuidString: String(decoding: suffix.suffix(36), as: UTF8.self)),
            let row = frame.rows.first(where: { $0.id == id })
        else { return nil }
        if live.windows && suffix.elementsEqual("select|\(id.uuidString)".utf8) {
            selected = row.host
            return .select(row.host)
        }
        guard suffix.elementsEqual("edit|\(id.uuidString)".utf8), !live.windows || frame.selected == id else {
            return nil
        }
        return .edit(row.host)
    }
}
