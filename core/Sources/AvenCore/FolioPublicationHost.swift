import Foundation

package extension FolioPublicationHost {
    /// Only an explicit share creates a publication. A pending record preserves the key
    /// across interruption, including loss of the first successful HTTP reply.
    func startPublication(_ local: UUID, visibility: FolioPublication.Visibility) async throws -> String {
        let document = try snapshot(local, legacy: false)
        var journal = try loadJournal()
        var record =
            journal.documents[local]
            ?? newPublication(visibility)
        guard record.withdrawalPending != true else { throw FolioPublicationError.unavailable }
        guard record.visibility == visibility else { throw FolioPublicationError.conflict }
        if record.revision == 0 {
            let actor = record.actor ?? UUID()
            record.actor = actor
            let upload = try prepare(document, record: record, actor: actor, previous: nil)
            var confirmed = upload.assets
            var body = upload.body
            // Only this owner could have published revision one under this fresh key.
            // A retry after a lost reply can find that revision even after local edits.
            var published = document
            let retry = journal.documents[local] != nil
            journal.documents[local] = record
            try saveJournal(journal)
            // An accepted first publish may have filled the owner's quota.
            if retry, let remote = try? await download(local) {
                guard remote.revision == 1 else { throw FolioPublicationError.conflict }
                confirmed = remote.manifest?.digests ?? []
                published = remote.document
                record.revision = remote.revision
                body = remote.body
            } else {
                try await upload.sendAssets()
                guard try snapshot(local, legacy: false) == document else { throw FolioPublicationError.unavailable }
                try await sendFirst(upload, record: record)
                record.revision = 1
            }
            try replica(for: record).stage(body, at: record.revision)
            record.synced = try fingerprint(published)
            journal.documents[local] = record
            try saveJournal(journal)
            retireAssets(record, keeping: confirmed)
            if let current = try? snapshot(local, legacy: false), current != published {
                schedule(local)
            }
        }
        return record.id
    }

    // A committed head is authoritative. A dirty local file is always
    // reconciled from its exact common ancestor before it can replace that head.
    func updatePublication(_ local: UUID) async throws {
        for attempt in 0..<4 {
            do {
                try await reconcile(local)
                return
            } catch ManagedError.conflict where attempt < 3 { continue }
        }
    }

    private func reconcile(_ local: UUID) async throws {
        var journal = try loadJournal()
        guard var record = journal.documents[local], record.canSync(saved: saved(local)),
            modified(local) != nil
        else { throw FolioPublicationError.unavailable }
        if let intent = record.pendingInstall, let timestamp = modified(local) {
            let prior = replica(for: record)
            // Use historical fingerprints only to resolve an interrupted install.
            // Older owners stripped page responses before image previews existed.
            var result = FolioReconciliation.Install.Result.conflict
            if let previous = try? priorImageFingerprint(local) {
                result = intent.result(local: previous, modified: timestamp)
            }
            if result == .conflict, let raw = try? fingerprint(snapshot(local, legacy: true)) {
                result = intent.result(local: raw, modified: timestamp)
            }
            if result == .conflict {
                result = intent.result(local: try fingerprint(snapshot(local, legacy: false)), modified: timestamp)
            }
            switch result {
            case .original: break
            case .conflict: throw FolioPublicationError.conflict
            case .installed:
                record.revision = intent.revision
                record.synced = intent.head
                record.pendingWrite = nil
            }
            record.pendingInstall = nil
            journal.documents[local] = record
            try saveJournal(journal)
            prior.retire(before: record.revision)
        }
        let startGeneration = generation(local)
        let replica = self.replica(for: record)
        let base = record
        let remote = try await download(local)
        try Task.checkCancellation()
        let head = remote.document
        let headHash = try fingerprint(head)
        // A read can overtake an earlier upload. Resolve that revision with
        // a conditional write even if the user reverted to the previous base.
        let unsettled = record.pendingWrite != nil && remote.revision == record.revision
        var competingWrite = false
        if let pending = record.pendingWrite, remote.revision > record.revision {
            // A lost response may have been followed by more commits.
            let accepted: Bool
            if remote.revision == record.revision + 1 {
                accepted = pending == remote.digest
            } else {
                accepted = try await receipt(record.id, revision: record.revision + 1) == pending
            }
            competingWrite = !accepted
            if accepted {
                record.revision += 1
                let written =
                    record.revision == remote.revision ? head : try replica.load(record.revision, digest: pending)
                record.synced = try fingerprint(written)
            }
        }
        // Snapshot after the last await. Edits during I/O must participate.
        guard startGeneration == generation(local) else { throw FolioPublicationError.unavailable }
        let current = try snapshot(local, legacy: false)
        let currentHash = try fingerprint(current)
        // A previous upload could have won the race with its replacement.
        // Merging from the old base could then reapply edits the owner undid.
        if competingWrite && currentHash != headHash {
            throw FolioPublicationError.conflict
        }
        var document = current
        let decision = FolioReconciliation.decide(
            baseRevision: record.revision, remoteRevision: remote.revision, base: record.synced,
            local: currentHash, remote: headHash)
        switch decision {
        case .unchanged, .upload: break
        case .conflict: throw FolioPublicationError.conflict
        case .install, .merge:
            guard canApply(local) else { throw FolioPublicationError.busy }
            if decision == .install {
                document = try sanitized(head)
            } else {
                let ancestor = try replica.load(record.revision, digest: nil)
                guard try fingerprint(ancestor) == record.synced else { throw FolioPublicationError.conflict }
                document = try sanitized(
                    rebase(current, from: sanitized(ancestor), onto: sanitized(head)))
            }
        }
        do { try FolioMediaManifest.validate(document.assets) } catch FolioMediaManifest.Failure.tooLarge {
            throw FolioPublicationError.tooLarge
        }
        let nextHash = try fingerprint(document)
        try Task.checkCancellation()
        if remote.revision != base.revision || !replica.hasBase {
            try replica.stage(remote.body, at: remote.revision)
        }
        if nextHash != currentHash {
            try install(document, for: local, from: currentHash, remote: remote, journal: journal)
        }
        record.synced = headHash
        record.revision = remote.revision
        if !unsettled { record.pendingWrite = nil }
        if record.revision != base.revision || (base.pendingWrite != nil && !unsettled) {
            journal.documents[local] = record
            try saveJournal(journal)
            replica.retire(before: record.revision)
        }
        let inlineMedia = remote.manifest == nil && !head.assets.isEmpty
        guard unsettled || nextHash != headHash || inlineMedia else {
            retireAssets(record, keeping: remote.manifest?.digests ?? [])
            confirmed(record, document: document)
            return
        }
        let actor = record.actor ?? UUID()
        record.actor = actor
        let upload = try prepare(document, record: record, actor: actor, previous: remote)
        try await upload.sendAssets()
        guard try fingerprint(snapshot(local, legacy: false)) == nextHash else {
            throw FolioPublicationError.unavailable
        }
        try replica.stage(upload.body, at: record.revision + 1)
        record.pendingWrite = digest(upload.body)
        journal.documents[local] = record
        try saveJournal(journal)
        guard try await write(upload, record: record) == record.revision + 1 else {
            throw FolioPublicationError.invalid
        }
        let previous = self.replica(for: record)
        record.synced = nextHash
        record.revision += 1
        record.pendingWrite = nil
        journal.documents[local] = record
        try saveJournal(journal)
        previous.retire(before: record.revision)
        retireAssets(record, keeping: upload.assets)
        confirmed(record, document: document)
    }

    /// Preserve the exact working copy before adopting a conflicting head.
    /// Neither a new edit nor a different publication may inherit this choice.
    func preserveBoth(_ local: UUID, publication: String, revision: Int) async throws -> UUID {
        var journal = try loadJournal()
        guard var doc = journal.documents[local], doc.id == publication, doc.canSync(),
            revision > doc.revision, revision >= (doc.pendingInstall?.revision ?? 0)
        else { throw FolioPublicationError.conflict }
        let startGeneration = generation(local)
        let before = try snapshot(local, legacy: false)
        let incoming = try await download(local)
        try Task.checkCancellation()
        guard incoming.id == publication, incoming.revision == revision,
            generation(local) == startGeneration, try snapshot(local, legacy: false) == before
        else { throw FolioPublicationError.conflict }
        guard canApply(local) else { throw FolioPublicationError.busy }
        let next = try sanitized(incoming.document)
        let copy = try duplicate(local)
        let replica = replica(for: doc)
        try replica.stage(incoming.body, at: incoming.revision)
        try install(next, for: local, from: fingerprint(before), remote: incoming, journal: journal)
        doc.pendingInstall = nil
        doc.revision = incoming.revision
        doc.synced = try fingerprint(incoming.document)
        doc.pendingWrite = nil
        journal.documents[local] = doc
        try saveJournal(journal)
        replica.retire(before: doc.revision)
        retireAssets(doc, keeping: incoming.manifest?.digests ?? [])
        confirmed(doc, document: next)
        return copy
    }

    private func install(
        _ next: FolioShareDocument, for local: UUID, from original: Data, remote: FolioDownload,
        journal: Journal
    ) throws {
        try installMedia(next, for: local)
        guard let timestamp = modified(local) else { throw FolioPublicationError.unavailable }
        var staging = journal
        staging.documents[local]?.pendingInstall = try .init(
            revision: remote.revision, head: fingerprint(remote.document), original: original,
            modified: timestamp, replacement: fingerprint(next))
        try saveJournal(staging)
        try replace(local, with: next)
    }

    func withdrawPublication(_ local: UUID, expected: String?) async throws {
        var journal = try loadJournal()
        guard var doc = journal.documents[local] else { return }
        guard doc.id == expected else { throw FolioPublicationError.conflict }
        doc.withdrawalPending = true
        journal.documents[local] = doc
        try saveJournal(journal)
        stop(doc.id)
        try await unshare(doc.id)
        journal.documents.removeValue(forKey: local)
        try saveJournal(journal)
        retireAssets(doc, keeping: [])
        replica(for: doc).retire(before: doc.revision + 2)
    }
}
