import AvenBridge
import AvenKit
import Combine
import EidosHost
import Foundation

@MainActor
final class MacFindBinding: ObservableObject {
    private struct Intent: Decodable {
        struct Keys: Decodable {
            let shift, command, control, alt: Bool
        }
        let generation: UInt64
        let query_revision: UInt64?
        let edit, action, error: String?
        let submit: Keys?

        static func decode(_ bytes: Data) -> Self? {
            guard bytes.count <= 1 << 20, let event = try? JSONDecoder().decode(Self.self, from: bytes),
                let fields = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
            else { return nil }
            if event.action == "find.close" { return fields.count == 2 ? event : nil }
            guard fields.count == 3, let tag = event.query_revision, tag > 0 else { return nil }
            if let keys = fields["submit"] as? [String: Any], keys.count == 4, event.submit != nil { return event }
            guard
                event.action == "find.previous" || event.action == "find.next"
                    || event.error == "edit-undelivered" || event.edit != nil
            else { return nil }
            return event
        }
    }

    private let store: AvenStore
    private weak var host: EidosHost?
    private weak var page: AVPage?
    private var tab: UUID?
    private var document = ""
    private var focusRequest: Int?
    private var generation: UInt64 = 0
    private var revision: UInt64 = 0
    private var replacing = true
    private var acceptingEdit = false
    private var subscriptions = Set<AnyCancellable>()
    var didUpdate: (() -> Void)?
    var failed: (() -> Void)?

    init(store: AvenStore) {
        self.store = store
    }

    func attach(host: EidosHost) {
        guard self.host !== host else { return }
        retire()
        self.host = host
        host.onIntent = { [weak self, weak host] bytes in
            guard let self, let host, self.host === host else { return }
            receive(bytes)
        }
        // SwiftUI can coalesce a dismissal and reopen, or two writes restoring
        // identical text. Invalidate at willSet, before any queued delivery.
        store.$findPresented.dropFirst().sink { [weak self] shown in
            if !shown {
                self?.page = nil
            } else if self?.page == nil {
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
        }.store(in: &subscriptions)
        store.$findQuery.dropFirst().sink { [weak self] _ in
            guard let self, !acceptingEdit else { return }
            replacing = true
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }.store(in: &subscriptions)
        refresh()
    }

    func retire() {
        host?.onIntent = nil
        subscriptions.removeAll()
        host = nil
        page = nil
        focusRequest = nil
        replacing = true
    }

    private func fail() {
        retire()
        failed?()
    }

    private var current: Bool {
        guard store.findPresented, let page, page === store.selectedPage else { return false }
        return tab == store.selectedTab?.id && document == page.profileDocument && !replacing
    }

    func refresh() {
        _ = publish(retry: true)
    }

    private func publish(retry: Bool) -> Bool {
        guard let host, store.findPresented else { return false }
        guard let selected = store.selectedPage, let id = store.selectedTab?.id,
            !selected.profileDocument.isEmpty
        else {
            fail()
            return false
        }
        let opening = page !== selected || tab != id || document != selected.profileDocument
        let seed = opening || replacing
        if seed {
            // A new generation outranks even an editor revision still in flight.
            guard generation < UInt64.max else {
                fail()
                return false
            }
            generation += 1
            revision = 1
        }
        let focus = store.findFocusRequest
        let active = !store.findQuery.isEmpty
        var state: [String: Any] = [
            "generation": generation, "query_revision": revision, "shown": true,
            "select_all": opening || focusRequest != focus, "previous": active, "next": active, "close": true,
            "help": [
                "previous": store.shortcutHelp("Find Previous", .findPrevious),
                "next": store.shortcutHelp("Find Next", .findNext),
                "close": store.shortcutHelp("Close Find", .dismissFeature),
            ],
        ]
        if seed { state["replace_query"] = store.findQuery }
        if active {
            let current = selected.findActiveMatch
            let total = selected.findMatchCount
            if (current == 0 && total == 0) || (current > 0 && current <= total) {
                state["count"] = ["locale": "en-US", "current": current, "total": total] as [String: Any]
            } else {
                // Chromium may publish the total and ordinal in separate replies.
                let label = "\(current) of \(total)"
                state["count"] = label
                state["spoken_count"] = "Match " + label
            }
        } else {
            state["count"] = ""
            state["spoken_count"] = ""
        }
        guard let bytes = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(bytes) else {
            // The wire already advanced for every queued native edit. Retry a
            // rejected display update only after those callbacks drain.
            if retry && !seed {
                DispatchQueue.main.async { [weak self, weak host, generation, revision] in
                    guard let self, let host, self.host === host, self.generation == generation,
                        self.revision == revision
                    else { return }
                    _ = publish(retry: false)
                }
            } else {
                fail()
            }
            return false
        }
        page = selected
        tab = id
        document = selected.profileDocument
        replacing = false
        focusRequest = focus
        didUpdate?()
        return true
    }

    private func receive(_ bytes: Data) {
        guard current, let event = Intent.decode(bytes),
            event.generation == generation
        else { return }
        if event.action == "find.close" {
            store.dismissFind()
            return
        }
        guard let tag = event.query_revision, tag >= revision else { return }
        if event.error != nil {
            guard tag > revision || tag == .max else { return }
            fail()
            return
        }
        if let edit = event.edit {
            guard tag > revision else { return }
            revision = tag
            acceptingEdit = true
            store.findQuery = edit
            acceptingEdit = false
            refresh()
            return
        }
        guard tag == revision else {
            fail()
            return
        }
        let forward: Bool
        if let keys = event.submit {
            guard !keys.command, !keys.alt, !keys.control else { return }
            forward = !keys.shift
        } else {
            guard event.action == "find.next" || event.action == "find.previous",
                !store.findQuery.isEmpty
            else { return }
            forward = event.action == "find.next"
        }
        // Drain same-turn edits before navigation. A display-only update also
        // checks the emitter's revision in case its next callback is still queued.
        DispatchQueue.main.async { [weak self] in
            guard let self, current, generation == event.generation, revision == tag,
                publish(retry: true), current, generation == event.generation, revision == tag
            else { return }
            store.performCommand(forward ? .findNext : .findPrevious)
        }
    }
}
