import AvenCore
import Foundation

/// Inactive selected-profile rows. Only the encoded frame and its stamp leave the owner.
final class DesktopDownloadRows {
    typealias Scope = DesktopLibraryArchive.Scope
    enum Host { case mac, windows }
    enum Action: String, Encodable {
        case open, copyFile, preview, reveal, pause, resume, cancel, copyLink, remove

        // DownloadRepositoryBridge / WinUI MediaLibraryAction bit positions.
        var windowsBit: UInt32 {
            switch self {
            case .open: 1
            case .reveal: 2
            case .pause: 4
            case .resume: 8
            case .cancel: 16
            case .copyLink: 32
            case .remove: 64
            case .copyFile: 128
            case .preview: 0
            }
        }
    }

    /// Fresh host evidence for a Library or compact row, never sent to the view.
    struct Capabilities: Equatable {
        var filePresent: Bool
        var verifiedPreview: Bool
        var copyFile: Bool
        var windowsMask: UInt32 = 0
        /// Confirm the file still matches the record identity and may be opened
        /// from this Recent presentation. Never infer this from Library permissions.
        var recentOpen = false
    }

    /// Host-sampled display inputs only. A clock sample never authorizes revealing the site.
    struct RecentDetail {
        let now: Date
        var approvedSite: String? = nil

        fileprivate func site(for record: DownloadRecord) -> String? {
            guard let approvedSite, ProfileSite.isDNSName(approvedSite),
                let source = URL(string: record.source, encodingInvalidCharacters: false), isDesktopPage(source),
                source.host(percentEncoded: true)?.utf8.elementsEqual(approvedSite.utf8) == true,
                record.host.utf8.elementsEqual(approvedSite.utf8)
            else { return nil }
            return approvedSite
        }
    }

    struct Item {
        var record: DownloadRecord
        /// Rotate if the native transfer is replaced, even if its record ID is reused.
        let generation: UUID
        var fileType: String
        var windowsPercent: Int?
        var externallyRemoved: Bool
        var capabilities: Capabilities? = nil
        var recentDetail: RecentDetail? = nil
        /// Repository classification for a type-filtered Library result.
        var kind: DownloadKind? = nil
    }

    struct Selection {
        var scope: Scope
        var workspace: Workspace
        var accessRevision: UInt64
        /// Preserve repository page order for filtered Library results on both hosts.
        /// Legacy Windows snapshots supply all admitted transfers before truncation.
        var items: [Item]
        var filter: Filter? = nil
    }

    struct Target: Equatable {
        let scope: Scope
        let record: String
        let generation: UUID
        let action: Action
        var menu = false
    }

    struct Stamp: Equatable {
        let revision, lifetime: UInt64
    }

    struct Update {
        let stamp: Stamp
        let bytes: Data
    }

    private struct Identity: Equatable {
        let scope: Scope
        let tab: UUID?
        let access: UInt64
        let filter: FilterGrant?
    }

    private struct Control: Encodable {
        let action: Action
        let label, name: String
    }

    private struct Choice: Encodable, Equatable {
        let action: Action
        let label: String
        let enabled: Bool
    }

    private struct Row: Encodable {
        var id: UUID
        let title, status: String
        let running: Bool
        let progress: Double?
        let openName: String?
        let age, site: String?
        var day: String?
        let actions: [Control]
        let menu: [Choice]?
    }

    private struct Frame: Encodable {
        let version = 1
        let window, token: UUID
        let rows: [Row]
        let filter: FilterGrant.Display?
        let empty: FilterGrant.Empty?
    }

    private struct Key: Hashable {
        let record: String
        let generation: UUID
        let started: Date

        init(_ item: Item) {
            record = item.record.id
            generation = item.generation
            started = item.record.started
        }
    }

    /// Foundation string equality folds Unicode equivalents. File and transfer
    /// identities must match the exact bytes observed when the action was issued.
    private struct Evidence: Equatable {
        let fields: [Data]
        let state: DownloadState
        let blocked, paused, canResume, removed: Bool
        let capabilities: Capabilities

        init?(_ item: Item) {
            guard let permissions = item.capabilities else { return nil }
            let record = item.record
            var values = [record.id, record.name, record.path, record.source, record.mime, item.fileType].map {
                Data($0.utf8)
            }
            if let identity = record.fileIdentity { values.append(Data(identity.utf8)) }
            fields = values
            state = record.state
            blocked = record.blocked
            paused = record.paused
            canResume = record.canResume
            removed = item.externallyRemoved
            capabilities = permissions
        }
    }

    private struct Handle {
        let id: UUID
        let canResume: Bool
        let evidence: Evidence?
        let hasOpen: Bool
        var openFile: [Data]? { hasOpen ? evidence?.fields : nil }
    }

    private let menus: Bool
    private let recent: Bool
    private let host: Host
    private let window: UUID
    private let read: () -> Selection?
    private var identity: Identity?
    private var handles: [Key: Handle] = [:]
    private var active: Frame?
    private var revision: UInt64 = 0
    private var lifetime: UInt64 = 0
    private var busy = false
    private var retired = false

    init(host: Host, window: UUID, menus: Bool = false, recent: Bool = false, read: @escaping () -> Selection?) {
        self.menus = menus && !recent
        self.recent = recent && !menus
        self.host = host
        self.window = window
        self.read = read
    }

    func retire() {
        retired = true
        clear()
    }

    private func clear() {
        handles.removeAll()
        identity = nil
        active = nil
    }

    private func visible() -> (Identity, [Item], Int)? {
        guard let selection = read(), !retired, selection.scope.window == window,
            (!menus || selection.scope.profiles == .selected),
            let space = selection.scope.selectedSpace(in: selection.workspace)
        else { return nil }
        var grant: FilterGrant?
        if let filter = selection.filter {
            guard menus, let current = FilterGrant(filter, in: selection) else { return nil }
            grant = current
        }
        let identity = Identity(
            scope: selection.scope, tab: space.selectedTabID, access: selection.accessRevision, filter: grant)
        var items = selection.items.filter { $0.record.profile == selection.scope.profile }
        guard Set(items.map { $0.record.id }).count == items.count,
            Set(items.map(\.generation)).count == items.count,
            items.allSatisfy({ !$0.record.id.isEmpty && $0.record.started.timeIntervalSince1970.isFinite })
        else { return nil }
        if host == .windows {
            items.removeAll { $0.record.blocked }
            // Only an admitted empty result may claim that no downloads matched.
            if grant != nil, items.isEmpty, !selection.items.isEmpty { return nil }
        }
        // Reserve one menu per opted-in row and allow outgoing rows to coexist during replacement.
        guard !menus || items.filter({ $0.capabilities != nil }).count <= 16 else { return nil }
        // Running-first ranking and aggregate transfer counts belong to the Windows transfer list.
        if host == .mac || grant != nil { return (identity, items, 0) }
        let count = items.filter { $0.record.state == .running }.count
        items.sort {
            let running = $0.record.state == .running
            if running != ($1.record.state == .running) { return running }
            return $0.record.started > $1.record.started
        }
        return (identity, menus ? items : Array(items.prefix(12)), count)
    }

    private func controls(_ item: Item, _ display: DownloadPresentation, menu: [Choice]?) -> [Control] {
        let record = item.record
        guard !record.blocked else { return [] }
        if host == .mac {
            if recent, identity?.scope.profiles == .selected, case .reveal = display.rowControl,
                item.capabilities?.verifiedPreview == true, filePresent(item)
            {
                return [Control(action: .reveal, label: "Show in Finder", name: "Show \(record.name) in Finder")]
            }
            guard case .playback(let verb, _) = display.rowControl, let action = Action(rawValue: verb) else {
                return []
            }
            // Match DownloadViews.swift, including its paused-only label test for interrupted records.
            let title = record.paused ? "Resume" : "Pause"
            return [Control(action: action, label: title, name: title + " Download")]
        }
        if menus {
            for action in [Action.pause, .resume, .reveal] {
                guard let choice = menu?.first(where: { $0.enabled && $0.action == action }) else { continue }
                let name = action == .reveal ? "Show \(record.name) in File Explorer" : "\(choice.label) \(record.name)"
                return [Control(action: action, label: choice.label, name: name)]
            }
            return []
        }
        return display.contextActions(isScreenshot: record.isScreenshot).compactMap { option in
            guard let action = Action(rawValue: option.rawValue), [.pause, .resume, .cancel].contains(action),
                action != .resume || record.canResume
            else {
                return nil
            }
            let verb = action == .cancel ? "Cancel" : option.title
            return Control(action: action, label: option.title, name: verb + " " + record.name)
        }
    }

    private func filePresent(_ item: Item) -> Bool {
        let record = item.record
        return item.capabilities?.filePresent == true && !item.externallyRemoved
            && record.fileIdentity?.isEmpty == false
            && record.previewPath(acceptsPath: {
                !$0.utf8.contains(0) && DesktopDownloadPath.isAbsolute($0, windows: host == .windows)
            }) != nil
    }

    private func choices(_ item: Item, display: DownloadPresentation) -> [Choice]? {
        guard menus, let capabilities = item.capabilities else { return nil }
        let record = item.record
        let present = filePresent(item)
        var result: [Choice] = []
        func append(_ action: Action, _ label: String, _ enabled: Bool) {
            if host == .windows && (!enabled || capabilities.windowsMask & action.windowsBit == 0) { return }
            result.append(Choice(action: action, label: label, enabled: enabled))
        }
        for option in display.contextActions(isScreenshot: record.isScreenshot, supportsPreview: host == .mac) {
            switch option {
            case .open:
                append(.open, host == .mac ? "Open " + item.fileType : option.title, present)
                append(
                    .copyFile, host == .mac ? "Copy " + item.fileType : "Copy File", present && capabilities.copyFile)
            case .preview: append(.preview, option.title, present && capabilities.verifiedPreview)
            case .reveal: append(.reveal, host == .mac ? option.title : "Show in File Explorer", present)
            case .remove: append(.remove, "Hide from Aven", record.canHide)
            case .copyLink: append(.copyLink, option.title, URL(string: record.source).map(isDesktopPage) == true)
            case .pause: append(.pause, option.title, !record.blocked)
            case .resume: append(.resume, option.title, !record.blocked && record.canResume)
            case .cancel: append(.cancel, option.title, !record.blocked)
            }
        }
        guard !result.isEmpty,
            result.allSatisfy({ choice in
                choice.label.utf8.count <= 256
                    && !choice.label.unicodeScalars.contains {
                        $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029
                    }
            })
        else { return nil }
        return result
    }

    static func validLabel(_ label: String) -> Bool {
        label.utf8.count <= 256 && !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !label.unicodeScalars.contains {
                $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029
            }
    }

    private func row(_ item: Item, id: UUID, count: Int) -> Row? {
        let record = item.record
        let running = record.state == .running
        let name = record.name
        guard record.received >= 0, name != ".", name != "..",
            !record.paused || running,
            !record.canResume || running || record.state == .interrupted
        else { return nil }
        let display = DownloadPresentation(
            state: record.state, blocked: record.blocked, paused: record.paused, canResume: record.canResume)
        var status: String
        var progress: Double?
        switch host {
        case .mac:
            status = display.detail(received: record.received, total: record.total, type: item.fileType, host: "")
            if running { progress = record.progress }
        case .windows:
            status = record.state.title
            if running {
                status = record.paused ? "Paused" : "Downloading"
                if count > 1 { status += " · \(count) transfers" }
                if let percent = item.windowsPercent, percent >= 0 {
                    progress = Double(min(percent, 100)) / 100
                } else {
                    status += " · Size unknown"
                }
            } else if record.state == .complete && item.externallyRemoved {
                status = "File missing"
            }
        }
        guard
            [name, status].allSatisfy({
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !$0.unicodeScalars.contains {
                        $0.properties.generalCategory == .control || "/\\:".unicodeScalars.contains($0)
                    }
            })
        else { return nil }
        let completed = recent && identity?.scope.profiles == .selected && display.canOpen && filePresent(item)
        var openName: String?
        if completed, item.capabilities?.recentOpen == true {
            let label = host == .mac ? "\(name), \(status)" : "Open \(name)"
            if label.utf8.count <= 4096, !label.contains("\u{2028}"), !label.contains("\u{2029}") {
                openName = label
            }
        }
        var age: String?
        var site: String?
        if completed, let detail = item.recentDetail,
            let label = boundedDownloadAge(record.started.timeIntervalSince1970, detail.now.timeIntervalSince1970),
            Self.validLabel(label)
        {
            age = label
            site = detail.site(for: record)
        }
        let menu = choices(item, display: display)
        return Row(
            id: id, title: name, status: status, running: running, progress: progress,
            openName: openName, age: age, site: site, actions: controls(item, display, menu: menu), menu: menu)
    }

    /// Group adjacent rows in final display order. As in WinUI, an invalid
    /// date suppresses the whole set of headings without dropping the rows.
    private func addDayHeadings(to rows: inout [Row], items: [Item]) {
        guard items.allSatisfy({ downloadTimestampRange.contains($0.record.started.timeIntervalSince1970) })
        else { return }
        let calendar = Calendar.current
        var previous: Date?
        for index in items.indices {
            let date = items[index].record.started
            if let previous, calendar.isDate(date, inSameDayAs: previous) { continue }
            let day = DownloadPresentation.day(date, calendar: calendar)
            guard Self.validLabel(day) else {
                for prior in rows.indices.prefix(index) { rows[prior].day = nil }
                return
            }
            rows[index].day = day
            previous = date
        }
    }

    private var stamp: Stamp { Stamp(revision: revision, lifetime: lifetime) }

    private func withdrawn() -> Update {
        clear()
        lifetime = max(1, lifetime)
        return Update(stamp: stamp, bytes: Data())
    }

    func refresh(presenting: Bool = true) -> Update? {
        guard !busy, !retired else { return nil }
        busy = true
        defer { busy = false }
        active = nil
        guard revision < .max else { retire(); return nil }
        revision += 1
        guard presenting else { return withdrawn() }
        guard let (scope, items, count) = visible() else { return retired ? nil : withdrawn() }
        if identity != scope {
            guard lifetime < .max else { retire(); return nil }
            lifetime += 1
            clear()
            identity = scope
        }
        var next: [Key: Handle] = [:]
        var rows: [Row] = []
        for item in items {
            let key = Key(item)
            let previous = handles[key]
            guard var row = row(item, id: previous?.id ?? UUID(), count: rows.isEmpty ? count : 0) else {
                return withdrawn()
            }
            let hasOpen = row.openName != nil
            let needsEvidence = row.menu != nil || hasOpen || row.actions.contains { $0.action == .reveal }
            let evidence = needsEvidence ? Evidence(item) : nil
            // A retained primary button may keep keyboard focus. Never carry it across
            // a different file or loss of Open, even under the same transfer key.
            if let previous, previous.openFile != (hasOpen ? evidence?.fields : nil) { row.id = UUID() }
            next[key] = Handle(id: row.id, canResume: item.record.canResume, evidence: evidence, hasOpen: hasOpen)
            rows.append(row)
        }
        if scope.filter != nil, !rows.isEmpty { addDayHeadings(to: &rows, items: items) }
        let frame = Frame(
            window: window, token: UUID(), rows: rows, filter: scope.filter?.display,
            empty: rows.isEmpty ? scope.filter?.empty : nil)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 1_048_576 else { return withdrawn() }
        handles = next
        active = frame
        return Update(stamp: stamp, bytes: data)
    }

    /// Shares the frame token with row actions. A proposal never authorizes
    /// another profile's results. Requery and present a fresh admitted snapshot.
    func resolveFilter(_ bytes: Data, from source: Stamp) -> FilterProposal? {
        guard !retired, !busy, source == stamp, let frame = active, let identity, let filter = identity.filter
        else { return nil }
        let prefix = "1|\(window.uuidString)|\(frame.token.uuidString)|filter|".utf8
        guard bytes.starts(with: prefix),
            let proposal = filter.proposal(bytes.dropFirst(prefix.count), host: host, scope: identity.scope)
        else { return nil }
        busy = true
        defer { busy = false }
        active = nil
        guard let (current, _, _) = visible(), current == identity else { return nil }
        return proposal
    }

    /// Returns a target for immediate native revalidation only. Never executes an action.
    func resolve(_ bytes: Data, from source: Stamp) -> Target? {
        guard !retired, !busy, source == stamp, let frame = active else { return nil }
        let prefix = "1|\(window.uuidString)|\(frame.token.uuidString)|"
        guard let shown = frame.rows.first(where: { bytes.starts(with: (prefix + $0.id.uuidString + "|").utf8) })
        else { return nil }
        let rowPrefix = prefix + shown.id.uuidString + "|"
        let menu = shown.menu?.first {
            $0.enabled && bytes.elementsEqual((rowPrefix + "menu." + $0.action.rawValue).utf8)
        }
        let primary = shown.openName != nil && bytes.elementsEqual((rowPrefix + "open").utf8)
        let trailing = shown.actions.first { bytes.elementsEqual((rowPrefix + $0.action.rawValue).utf8) }
        guard let action = primary ? Action.open : (menu?.action ?? trailing?.action) else { return nil }
        busy = true
        var accepted = false
        defer {
            busy = false
            // A failed re-read can observe a withdrawal between two refreshes.
            if !accepted, shown.openName != nil {
                handles = handles.filter { $0.value.id != shown.id }
            }
        }
        active = nil
        guard let (scope, items, _) = visible(), scope == identity,
            let item = items.first(where: { handles[Key($0)]?.id == shown.id }),
            let handle = handles[Key(item)],
            action != .resume || (handle.canResume && item.record.canResume),
            let fresh = row(item, id: shown.id, count: 0), fresh.title == shown.title, fresh.running == shown.running
        else { return nil }
        if primary || menu != nil || action == .reveal || (menus && host == .windows) {
            guard let evidence = handle.evidence, Evidence(item) == evidence else { return nil }
        }
        if primary {
            guard let name = shown.openName, fresh.openName?.utf8.elementsEqual(name.utf8) == true else { return nil }
        } else if let menu {
            guard fresh.menu?.contains(menu) == true else { return nil }
        } else if !fresh.actions.contains(where: { $0.action == action }) {
            return nil
        }
        accepted = true
        return Target(
            scope: scope.scope, record: item.record.id, generation: item.generation, action: action, menu: menu != nil)
    }
}
