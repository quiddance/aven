import Foundation

/// Retain only continuously displayed identities. Never derive a handle from a title, URL or list index.
struct DesktopCommandHandles {
    private var active: [DesktopCommandRows.Row.ID: UInt64] = [:]
    private var last: UInt64 = 0

    mutating func replace(_ rows: DesktopCommandRows?) -> [UInt64]? {
        let previous = active
        active.removeAll()
        guard let rows else { return nil }
        let ids = rows.list.map(\.id) + rows.frequent.map(\.id)
        guard Set(ids.map(\.target)).count == ids.count, UInt64(ids.count) <= UInt64.max - last else {
            return nil
        }
        return ids.map { id in
            if let handle = previous[id] {
                active[id] = handle
                return handle
            }
            last += 1
            active[id] = last
            return last
        }
    }
}

/// One owner-thread transfer per command bar opening. Deliver each revision synchronously, including nil.
final class DesktopCommandTransfer {
    private struct Payload: Encodable {
        struct Row: Encodable {
            let handle: UInt64
            let title: String
            let detail: String
            let hint: String
            let enabled: Bool
            let selected: Bool

            init(_ row: DesktopCommandRows.Row, handle: UInt64) {
                self.handle = handle
                title = row.title
                detail = row.detail
                hint = row.hint
                enabled = row.enabled
                selected = row.selected
            }
        }

        let version = 1
        let session: UUID
        let revision: UInt64
        let list: [Row]
        let frequent: [Row]
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let bar: DesktopCommandBar
    private let includeFrequent: Bool
    private var handles = DesktopCommandHandles()

    init(bar: DesktopCommandBar, includeFrequent: Bool) {
        self.bar = bar
        self.includeFrequent = includeFrequent
    }

    func refresh() -> Data? {
        guard revision < UInt64.max else { return nil }
        revision += 1
        let rows = bar.projectedRows(includeFrequent: includeFrequent)
        guard let values = handles.replace(rows), let rows else { return nil }
        let payload = Payload(
            session: session, revision: revision,
            list: zip(rows.list, values).map(Payload.Row.init),
            frequent: zip(rows.frequent, values.dropFirst(rows.list.count)).map(Payload.Row.init))
        return try? JSONEncoder().encode(payload)
    }
}
