import AvenCore
import Foundation

/// Inactive selected-profile rows. Only the encoded frame and its stamp leave the owner.
final class DesktopDownloadRows {
    typealias Scope = DesktopLibraryArchive.Scope
    enum Host { case mac, windows }
    enum Action: String, Encodable { case pause, resume, cancel }

    struct Item {
        var record: DownloadRecord
        /// Rotate if the native transfer is replaced, even if its record ID is reused.
        let generation: UUID
        var fileType: String
        var windowsPercent: Int?
        var externallyRemoved: Bool
    }

    struct Selection {
        var scope: Scope
        var workspace: Workspace
        var accessRevision: UInt64
        /// In native list order on Mac. On Windows supply all admitted transfers before truncation.
        var items: [Item]
    }

    struct Target: Equatable {
        let scope: Scope
        let record: String
        let generation: UUID
        let action: Action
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
    }

    private struct Control: Encodable {
        let action: Action
        let label, name: String
    }

    private struct Row: Encodable {
        let id: UUID
        let title, status: String
        let running: Bool
        let progress: Double?
        let actions: [Control]
    }

    private struct Frame: Encodable {
        let version = 1
        let window, token: UUID
        let rows: [Row]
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

    private struct Handle {
        let id: UUID
        let canResume: Bool
    }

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

    init(host: Host, window: UUID, read: @escaping () -> Selection?) {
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
            let space = selection.scope.selectedSpace(in: selection.workspace)
        else { return nil }
        let identity = Identity(
            scope: selection.scope, tab: space.selectedTabID, access: selection.accessRevision)
        var items = selection.items.filter { $0.record.profile == selection.scope.profile }
        guard Set(items.map { $0.record.id }).count == items.count,
            Set(items.map(\.generation)).count == items.count,
            items.allSatisfy({ !$0.record.id.isEmpty && $0.record.started.timeIntervalSince1970.isFinite })
        else { return nil }
        if host == .mac { return (identity, items, 0) }
        items.removeAll { $0.record.blocked }
        let count = items.filter { $0.record.state == .running }.count
        items.sort {
            let running = $0.record.state == .running
            if running != ($1.record.state == .running) { return running }
            return $0.record.started > $1.record.started
        }
        return (identity, Array(items.prefix(12)), count)
    }

    private func controls(_ record: DownloadRecord, _ display: DownloadPresentation) -> [Control] {
        guard !record.blocked else { return [] }
        if host == .mac {
            guard case .playback(let verb, _) = display.rowControl, let action = Action(rawValue: verb) else {
                return []
            }
            // Match DownloadViews.swift, including its paused-only label test for interrupted records.
            let title = record.paused ? "Resume" : "Pause"
            return [Control(action: action, label: title, name: title + " Download")]
        }
        return display.contextActions(isScreenshot: record.isScreenshot).compactMap { option in
            guard let action = Action(rawValue: option.rawValue), action != .resume || record.canResume else {
                return nil
            }
            let verb = action == .cancel ? "Cancel" : option.title
            return Control(action: action, label: option.title, name: verb + " " + record.name)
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
        return Row(
            id: id, title: name, status: status, running: running, progress: progress,
            actions: controls(record, display))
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
            let id = handles[key]?.id ?? UUID()
            guard let row = row(item, id: id, count: rows.isEmpty ? count : 0) else { return withdrawn() }
            next[key] = Handle(id: id, canResume: item.record.canResume)
            rows.append(row)
        }
        let frame = Frame(window: window, token: UUID(), rows: rows)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 1_048_576 else { return withdrawn() }
        handles = next
        active = frame
        return Update(stamp: stamp, bytes: data)
    }

    /// Returns a target for immediate native revalidation only. Never executes an action.
    func resolve(_ bytes: Data, from source: Stamp) -> Target? {
        guard !retired, !busy, source == stamp, let frame = active else { return nil }
        let prefix = "1|\(window.uuidString)|\(frame.token.uuidString)|"
        guard let shown = frame.rows.first(where: { bytes.starts(with: (prefix + $0.id.uuidString + "|").utf8) }),
            let choice = shown.actions.first(where: {
                bytes.elementsEqual((prefix + shown.id.uuidString + "|" + $0.action.rawValue).utf8)
            })
        else { return nil }
        busy = true
        defer { busy = false }
        active = nil
        guard let (scope, items, _) = visible(), scope == identity,
            let item = items.first(where: { handles[Key($0)]?.id == shown.id }),
            choice.action != .resume || (handles[Key(item)]?.canResume == true && item.record.canResume),
            let fresh = row(item, id: shown.id, count: 0), fresh.title == shown.title, fresh.running == shown.running,
            fresh.actions.contains(where: { $0.action == choice.action })
        else { return nil }
        return Target(scope: scope.scope, record: item.record.id, generation: item.generation, action: choice.action)
    }
}
