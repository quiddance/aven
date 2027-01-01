#if AVEN_FOLIO_SHARING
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
        @Published private(set) var claimHint: UUID?
        private var checking = false
        private var generation = 0
        private var nextCheck = Date.distantPast
        private var fastUntil = Date.distantPast
        private var refreshing: Int?
        @Published private(set) var needsAccessRefresh = false

        @Published private(set) var sending = false
        @Published private(set) var syncFailed = false
        @Published private(set) var lastSent = 0
        private var queued: FolioSharing?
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
            queued = client
            guard !scheduled else { return }
            scheduled = true
            // Outlive the pane if it closes immediately after an edit. Coalesce
            // continuous typing without postponing publication until typing ends.
            Task { @MainActor in
                defer { scheduled = false; sending = false }
                var retry = FolioPublicationRetry()
                while queued != nil {
                    try await Task.sleep(for: retry.delay)
                    if busy || confirming { continue }
                    guard let client = queued else { return }
                    queued = nil
                    do {
                        guard let record = try client.publication(id), record.canSync() else { return }
                        sending = true
                        try await client.update(id)
                        syncFailed = false
                        lastSent += 1
                        retry = FolioPublicationRetry()
                    } catch {
                        // An edit from another window may have supplied a new
                        // accessible client while this write was in flight.
                        if queued != nil {
                            sending = false
                            retry = FolioPublicationRetry()
                            continue
                        }
                        switch retry.failed(error) {
                        case .busy: queued = client
                        case .retry:
                            syncFailed = true
                            queued = client
                        case .stop: syncFailed = true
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
            refreshing = nil
            busy = true
        }

        func endAction() { busy = false }

        /// Apply only an acknowledged grant. Do not leave an actionable duplicate
        /// while the authoritative access list is in flight.
        func granted(_ invite: FolioSharing.Invite) {
            guard let status, let contact = invite.contact else { return }
            let member = FolioSharing.Member(
                signer: contact.signer, recipient: contact.recipient, editor: invite.editor)
            update(
                .init(
                    revision: status.revision, allowsEditors: status.allowsEditors, publicEdit: status.publicEdit,
                    pending: status.pending.filter { $0.digest != invite.digest },
                    grants: status.grants.filter { $0.signer != member.signer } + [member]))
        }

        /// An older refresh must neither replace a newer result nor unlock another action.
        func refreshAfterConfirmation(_ load: () async throws -> FolioSharing.Status) async throws -> Bool {
            let ticket = generation
            refreshing = ticket
            needsAccessRefresh = true
            nextCheck = .distantPast
            endAction()
            defer { if refreshing == ticket { refreshing = nil } }
            do {
                let result = try await load()
                guard ticket == generation else { return false }
                update(result)
                return true
            } catch {
                guard ticket == generation else { return false }
                nextCheck = Date().addingTimeInterval(12)
                throw error
            }
        }

        func update(_ value: FolioSharing.Status?, now: Date = Date()) {
            generation += 1
            let pending =
                value?.pending.filter { $0.contact == nil && Double($0.expires) > now.timeIntervalSince1970 } ?? []
            if pending.contains(where: { invite in status?.pending.contains { $0.digest == invite.digest } != true }) {
                fastUntil = now.addingTimeInterval(30)
            }
            if value == nil && claimHint != nil { claimHint = nil }
            if status != value { status = value }
            if needsAccessRefresh { needsAccessRefresh = false }
            let interval: TimeInterval = pending.isEmpty ? 30 : (now < fastUntil ? 0.5 : 3)
            nextCheck = value == nil ? .distantPast : now.addingTimeInterval(interval)
        }

        // Wake visible hosts without blocking the live revision stream or
        // invalidating a grant in progress. Multiple hosts share one check.
        func claimsChanged(_ client: FolioSharing, id: UUID, publication: String) {
            guard !Task.isCancelled, let record = try? client.publication(id),
                record.id == publication, record.canSync()
            else { return }
            claimHint = UUID()
        }

        func delayUntilCheck(now: Date = Date()) -> TimeInterval {
            // While a hinted check is waiting for an action to finish, retry
            // locally without issuing another request or sleeping a full second.
            if busy || checking || refreshing != nil { return claimHint == nil ? 1 : 0.05 }
            if claimHint != nil { return 0 }
            return min(1, max(0, nextCheck.timeIntervalSince(now)))
        }

        func checkIfDue(_ client: FolioSharing, id: UUID) async -> Bool {
            guard !Task.isCancelled else { return false }
            guard delayUntilCheck() == 0 else { return true }
            checking = true
            defer { checking = false }
            let ticket = generation
            let hint = claimHint
            do {
                guard let record = try client.publication(id), record.canSync() else { return false }
                let result = try await client.status(id)
                guard !Task.isCancelled, ticket == generation, hint == claimHint else { return true }
                guard let current = try client.publication(id), current.id == record.id, current.canSync()
                else { return false }
                update(result)
            } catch {
                guard !Task.isCancelled, ticket == generation, hint == claimHint else { return true }
                nextCheck = Date().addingTimeInterval(12)
                if hint != nil { needsAccessRefresh = true }
            }
            if hint != nil { claimHint = nil }
            return true
        }

        func watch(_ client: FolioSharing, id: UUID) async {
            while await checkIfDue(client, id: id) {
                do { try await Task.sleep(for: .seconds(delayUntilCheck())) } catch { return }
            }
        }
    }

    struct FolioApprovalHost<Content: View>: View {
        @ObservedObject var store: AvenStore
        let entry: FolioLibrary.Entry
        @StateObject private var approvals: FolioApprovals
        private struct WatchKey: Equatable {
            let space: UUID
            let profile: UUID
            let loaded: Bool
            let needsRefresh: Bool
            let claimHint: UUID?
        }
        let content: (FolioApprovals) -> Content

        init(store: AvenStore, entry: FolioLibrary.Entry, @ViewBuilder content: @escaping (FolioApprovals) -> Content) {
            self.store = store
            self.entry = entry
            self.content = content
            _approvals = StateObject(wrappedValue: FolioApprovals.monitor(for: store.folios?.directory, id: entry.id))
        }

        var body: some View {
            let needsCheck =
                approvals.claimHint != nil || approvals.needsAccessRefresh || approvals.status?.pending.isEmpty != true
            let enabled =
                entry.objectIDs != nil && needsCheck
                && !store.isPrivate
                && !store.isSpaceLocked(store.space.id)
                && store.isProfileAccessible(store.selectedProfileID)
            content(approvals)
                .task(
                    id: enabled
                        ? WatchKey(
                            space: store.space.id, profile: store.selectedProfileID,
                            loaded: approvals.status != nil, needsRefresh: approvals.needsAccessRefresh,
                            claimHint: approvals.claimHint)
                        : nil
                ) {
                    guard enabled, let client = try? FolioSharing.local(store: store) else { return }
                    await approvals.watch(client, id: entry.id)
                }
        }
    }
#endif
