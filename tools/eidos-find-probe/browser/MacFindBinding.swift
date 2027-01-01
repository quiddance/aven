import AvenBridge
import AvenKit
import Combine
import EidosHost
import Foundation

@MainActor
final class MacFindBinding: ObservableObject {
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

    private func lostEdit() {
        guard current else { return }
        retire()
        store.findQuery = ""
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
            let token = selected.profileDocument, !token.isEmpty
        else {
            fail()
            return false
        }
        let opening = page == nil
        let seed = page !== selected || tab != id || document != token || replacing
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
        document = token
        replacing = false
        focusRequest = focus
        didUpdate?()
        return true
    }

    private func receive(_ bytes: Data) {
        guard current, let event = FindWireIntent.decode(bytes),
            event.generation == generation
        else { return }
        if event.action == "find.close" {
            store.dismissFind()
            return
        }
        guard let tag = event.queryRevision, tag >= revision else { return }
        if event.error != nil {
            guard tag > revision || tag == .max else { return }
            lostEdit()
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
        let forward: Bool
        switch event.navigation {
        case .submit(let keys):
            guard !keys.command, !keys.alt, !keys.control else { return }
            forward = !keys.shift
        case .previous, .next:
            guard !store.findQuery.isEmpty else { return }
            forward = event.navigation == .next
        case nil:
            return
        }
        guard tag == revision else {
            lostEdit()
            return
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
