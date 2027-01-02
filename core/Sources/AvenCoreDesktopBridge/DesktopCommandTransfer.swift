import Foundation

/// Retain only continuously displayed identities. Never derive a handle from a title, URL or list index.
struct DesktopCommandHandles {
    private var active: [DesktopCommandRows.Row.ID: UInt64] = [:]
    private var last: UInt64 = 0

    func handle(for id: DesktopCommandRows.Row.ID) -> UInt64? {
        active[id]
    }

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
        let status: DesktopCommandBar.EditorStatus?
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    let editorID: UUID?
    private(set) var editGeneration: UInt64 = 0
    private var editorLookup: UUID
    private var pendingEdit = false

    var editorIsCurrent: Bool {
        guard editorID != nil else { return true }
        guard let bar else { return false }
        return editorLookup == bar.editorLookup && bar.acceptsEditorInput
    }

    private var bar: DesktopCommandBar?
    private var current:
        (
            stamp: DesktopCommandBar.ProjectionStamp, rows: DesktopCommandRows,
            status: DesktopCommandBar.EditorStatus?, guidance: SplitGuidance?
        )?
    private let includeFrequent: Bool
    private var handles = DesktopCommandHandles()

    init(bar: DesktopCommandBar, includeFrequent: Bool, editorID: UUID? = nil) {
        self.editorID = editorID
        editorLookup = bar.editorLookup
        self.bar = bar
        self.includeFrequent = includeFrequent
    }

    func retire() {
        pendingEdit = false
        current = nil
        handles = DesktopCommandHandles()
        bar = nil
    }

    enum SplitGuidance {
        case available
        case refused(session: UUID, revision: UInt64)
    }

    func refresh(splitGuidance: SplitGuidance? = nil) -> Data? {
        if splitGuidance != nil && editorID == nil { return nil }
        // A refusal belongs only to the still-displayed selection, never the next lookup.
        if case .refused(let source, let shown) = splitGuidance {
            guard source == session, shown == revision, validatedRows() != nil else { return nil }
        }
        pendingEdit = false
        current = nil
        guard let bar, editorIsCurrent, revision < UInt64.max else { return nil }
        revision += 1
        let rows = bar.projectedRows(includeFrequent: includeFrequent)
        guard editorIsCurrent, let values = handles.replace(rows), let rows, let stamp = bar.projectionStamp else {
            return nil
        }
        let payload = Payload(
            session: session, revision: revision,
            list: zip(rows.list, values).map(Payload.Row.init),
            frequent: zip(rows.frequent, values.dropFirst(rows.list.count)).map(Payload.Row.init),
            status: editorID == nil ? nil : bar.editorStatus(rows: rows, guidance: splitGuidance))
        guard let bytes = try? JSONEncoder().encode(payload) else { return nil }
        current = (stamp, rows, payload.status, splitGuidance)
        return bytes
    }

    private struct Selection: Codable {
        enum Kind: String, Codable { case result, frequent }
        let handle: UInt64
        let kind: Kind
        let revision: UInt64
        let session: UUID
        let version: UInt8

        static func decode(_ bytes: Data) -> Self? {
            guard bytes.count <= 160, let event = try? JSONDecoder().decode(Self.self, from: bytes),
                event.version == 1, event.handle > 0
            else { return nil }
            // Require the canonical wire representation, including exact keys and integer spelling.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard (try? encoder.encode(event)) == bytes else { return nil }
            return event
        }
    }

    /// Returns a current typed target only. No selection, submission or navigation is performed.
    func resolve(_ bytes: Data) -> DesktopCommandRows.Target? {
        selection(bytes)?.target
    }

    struct VerifiedRow {
        let target: DesktopCommandRows.Target
        let index: Int

        fileprivate init(target: DesktopCommandRows.Target, index: Int) {
            self.target = target
            self.index = index
        }
    }

    var splitGuidanceIsCurrent: Bool {
        current?.guidance != nil && validatedRows() != nil
    }

    private func validatedRows() -> DesktopCommandRows? {
        guard let bar, let current, editorIsCurrent else { return nil }
        guard bar.projectionStamp == current.stamp,
            bar.projectedRows(includeFrequent: includeFrequent) == current.rows,
            bar.projectionStamp == current.stamp,
            editorID == nil || bar.editorStatus(rows: current.rows, guidance: current.guidance) == current.status
        else {
            self.current = nil
            return nil
        }
        return current.rows
    }

    /// Backdrop events must still refer to the exact displayed lookup and selection.
    func consumeDismissal(_ payload: String, opening: UInt64) -> Bool {
        let scope = "\(session.uuidString)|\(opening)|\(revision)"
        let expected = editorID == nil ? "1|\(scope)" : "2|\(scope)|\(editGeneration)"
        guard payload.utf8.elementsEqual(expected.utf8) else { return false }
        // During typing the rows are retired, but the bound lookup remains dismissible.
        guard editorIsCurrent, pendingEdit || validatedRows() != nil else { return false }
        retire()
        return true
    }

    func acceptsEdit(editor: UUID, generation: UInt64) -> Bool {
        editorID == editor && editorIsCurrent && editGeneration < .max && generation == editGeneration + 1
    }

    func commitEdit(editor: UUID, generation: UInt64, draft: String) -> Bool {
        guard acceptsEdit(editor: editor, generation: generation), let bar,
            let marker = bar.commitEditorQuery(draft)
        else { return false }
        // Several edits may share a result revision. Even identical bytes retire its actions.
        editorLookup = marker
        pendingEdit = true
        editGeneration = generation
        current = nil
        return true
    }

    struct VerifiedKey {
        let providerOnly: Bool

        fileprivate init(providerOnly: Bool) {
            self.providerOnly = providerOnly
        }
    }

    func keyboardTarget(_ event: DesktopCommandKeyboard, draft: String) -> DesktopCommandRows.Target? {
        let providerOnly = event.key == .tab
        guard event.session == session, event.revision == revision,
            editorID == nil || event.generation == editGeneration, let bar, let rows = validatedRows()
        else { return nil }
        return bar.keyboardTarget(in: rows, draft: draft, providerOnly: providerOnly)
    }

    func consumeKeyboard(_ event: DesktopCommandKeyboard, draft: String, expected: DesktopCommandRows.Target)
        -> (DesktopCommandSubmission, String)?
    {
        guard let bar, keyboardTarget(event, draft: draft) == expected else { return nil }
        current = nil
        return bar.submitKeyboard(VerifiedKey(providerOnly: event.key == .tab))
    }

    private func selection(_ bytes: Data) -> VerifiedRow? {
        guard let current, let event = Selection.decode(bytes),
            event.session == session, event.revision == revision
        else { return nil }
        let group = event.kind == .result ? current.rows.list : current.rows.frequent
        guard let index = group.firstIndex(where: { handles.handle(for: $0.id) == event.handle }), group[index].enabled
        else {
            return nil
        }
        guard validatedRows() != nil else { return nil }
        let offset = event.kind == .result ? 0 : current.rows.list.count
        return VerifiedRow(target: group[index].id.target, index: offset + index)
    }

    /// Called synchronously after admission. A new presentation is required even if the bar declines.
    func consume(_ bytes: Data, expected: DesktopCommandRows.Target) -> (DesktopCommandSubmission, String)? {
        guard let bar, let selected = selection(bytes), selected.target == expected else { return nil }
        current = nil
        return bar.submitRow(selected)
    }
}
