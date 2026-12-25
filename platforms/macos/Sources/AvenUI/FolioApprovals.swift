#if AVEN_FOLIO_SHARING && DEBUG
    import AvenCore
    import AvenKit
    import SwiftUI

    /// Library rows and open panes share a single status check per local document.
    @MainActor
    final class FolioApprovals: ObservableObject {
        private static let monitors = NSMapTable<NSURL, FolioApprovals>.strongToWeakObjects()

        static func monitor(for directory: URL?, id: UUID) -> FolioApprovals {
            guard let directory else { return FolioApprovals() }
            let key = directory.appendingPathComponent(id.uuidString) as NSURL
            if let existing = monitors.object(forKey: key) { return existing }
            let monitor = FolioApprovals()
            monitors.setObject(monitor, forKey: key)
            return monitor
        }

        @Published private(set) var status: FolioSharing.Status?
        @Published private(set) var busy = false
        var confirming = false
        private var checking = false
        private var generation = 0
        private var nextCheck = Date.distantPast

        @Published private(set) var sending = false
        @Published private(set) var syncFailed = false
        @Published private(set) var lastSent = 0
        private var queued = false
        private var scheduled = false

        // Called only after a local save. A stable ID is a cheap filter, not
        // authority to upload. The worker checks the live vault before each send.
        static func edited(_ store: AvenStore?, id: UUID) {
            guard let store, let library = store.folios, library.entry(id)?.objectIDs != nil,
                !library.unsaved.contains(id), let client = try? FolioSharing.local(store: store)
            else { return }
            monitor(for: library.directory, id: id).schedule(client, id: id)
        }

        func schedule(_ client: FolioSharing, id: UUID) {
            queued = true
            guard !scheduled else { return }
            scheduled = true
            // Outlive the pane if it closes immediately after an edit. Coalesce
            // continuous typing without postponing publication until typing ends.
            Task { @MainActor in
                defer { scheduled = false; sending = false }
                var delay = 500
                while queued {
                    try await Task.sleep(for: .milliseconds(delay))
                    if busy || confirming { continue }
                    queued = false
                    do {
                        guard let record = try client.publication(id), record.canSync() else { return }
                        sending = true
                        try await client.update(id)
                        syncFailed = false
                        lastSent += 1
                        delay = 500
                    } catch ShareFailure.busy {
                        queued = true
                    } catch {
                        syncFailed = true
                        switch error {
                        case ShareFailure.conflict, ManagedError.conflict, ShareFailure.invalid,
                            ShareFailure.missingMedia, ShareFailure.tooLarge, ManagedError.refused:
                            break
                        default:
                            if delay < 16000 {
                                queued = true
                                delay *= 2
                            }
                        }
                    }
                    sending = false
                }
            }
        }

        func markPending() { syncFailed = true }
        func resetSync() { syncFailed = false }

        var requests: [FolioSharing.Invite] {
            status?.pending.filter { $0.contact != nil && Double($0.expires) > Date().timeIntervalSince1970 } ?? []
        }

        func beginAction() {
            generation += 1
            busy = true
        }

        func endAction() { busy = false }

        func update(_ value: FolioSharing.Status?) {
            generation += 1
            if status != value { status = value }
            let waiting = value?.pending.contains { $0.contact == nil } == true
            nextCheck = value == nil ? .distantPast : Date().addingTimeInterval(waiting ? 3 : 30)
        }

        func watch(_ client: FolioSharing, id: UUID) async {
            while !Task.isCancelled {
                if !busy && !checking && nextCheck <= Date() {
                    checking = true
                    let ticket = generation
                    do {
                        guard let record = try client.publication(id), record.canSync() else {
                            checking = false
                            return
                        }
                        let result = try await client.status(id)
                        if !Task.isCancelled && ticket == generation { update(result) }
                    } catch {
                        if !Task.isCancelled && ticket == generation {
                            nextCheck = Date().addingTimeInterval(12)
                        }
                    }
                    checking = false
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    struct FolioApprovalHost<Content: View>: View {
        @ObservedObject var store: AvenStore
        let entry: FolioLibrary.Entry
        @StateObject private var approvals: FolioApprovals
        let content: (FolioApprovals) -> Content

        init(store: AvenStore, entry: FolioLibrary.Entry, @ViewBuilder content: @escaping (FolioApprovals) -> Content) {
            self.store = store
            self.entry = entry
            self.content = content
            _approvals = StateObject(wrappedValue: FolioApprovals.monitor(for: store.folios?.directory, id: entry.id))
        }

        var body: some View {
            let enabled =
                entry.objectIDs != nil && approvals.status?.pending.isEmpty != true && !store.isPrivate
                && !store.isSpaceLocked(store.space.id)
                && store.isProfileAccessible(store.selectedProfileID)
            content(approvals)
                .task(id: enabled ? approvals.status != nil : nil) {
                    guard enabled, let client = try? FolioSharing.local(store: store) else { return }
                    await approvals.watch(client, id: entry.id)
                }
        }
    }
#endif
