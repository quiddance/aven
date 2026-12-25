#if AVEN_FOLIO_SHARING && DEBUG
    import AvenKit
    import Foundation

    // Every frame is relative to the last confirmed checkpoint, never another
    // transient frame. Slow receivers can skip directly to the latest edit.
    private actor FolioPreviewEncoder {
        private var revision = 0
        private var before = FolioCheckpoint.Map()
        private var transient = FolioObjectIDs()

        func encode(base: FolioShareDocument, revision: Int, frame: FolioShareDocument, session: UUID, sequence: Int)
            throws -> (Data, Bool)
        {
            if self.revision != revision {
                before = try FolioCheckpoint.checkpoint(base, references: [:])
                self.revision = revision
            }
            var frame = frame
            guard let durable = frame.objectIDs else { throw ShareFailure.invalid }
            transient.keys.merge(durable.keys) { _, saved in saved }
            transient = transient.reconciled(with: frame.drawing)
            frame.objectIDs = transient
            let after = try FolioCheckpoint.checkpoint(frame)
            var patch = FolioCheckpoint.Map()
            for field in ["title", "pageVersion", "order"]
            where (after[field] as? NSObject)?.isEqual(before[field]) != true {
                patch[field] = after[field]
            }
            for field in FolioCheckpoint.layers + FolioCheckpoint.components {
                let old = before[field] as? FolioCheckpoint.Map ?? [:]
                let new = after[field] as? FolioCheckpoint.Map ?? [:]
                var delta = FolioCheckpoint.Map()
                for id in Set(old.keys).union(new.keys) where (new[id] as? NSObject)?.isEqual(old[id]) != true {
                    delta[id] = new[id] ?? NSNull()
                }
                if !delta.isEmpty { patch[field] = delta }
            }
            let payload: FolioCheckpoint.Map = [
                "v": 1, "session": session.uuidString, "sequence": sequence, "base": revision, "patch": patch,
            ]
            return (
                try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes]), !patch.isEmpty
            )
        }
    }

    @MainActor
    final class FolioPreviews {
        private let encoder = FolioPreviewEncoder()
        private let relay: FolioRelay
        private let client: FolioSharing
        private weak var canvas: FolioSession?
        private let local: UUID
        private let session: UUID
        private var base: FolioShareDocument?
        private var revision = 0
        private var sequence = 0
        private var pending = false
        private var worker: Task<Void, Never>?
        private var renew: Task<Void, Never>?
        var publication: String { relay.publication }
        var ready: Bool { base != nil }

        init(relay: FolioRelay, client: FolioSharing, canvas: FolioSession, local: UUID, session: UUID) {
            self.relay = relay
            self.client = client
            self.canvas = canvas
            self.local = local
            self.session = session
        }

        func confirmed(revision: Int, document: FolioShareDocument) {
            guard revision > self.revision else { return }
            self.revision = revision
            base = FolioShareDocument(
                title: document.title, drawing: document.drawing, assets: [:], objectIDs: document.objectIDs)
            // A gesture can outlast a save or start while its response is in flight.
            if pending || renew != nil || worker != nil || canvas?.live?.dragging == true
                || canvas?.drawing != document.drawing
            {
                changed()
            }
        }

        func stop() {
            renew?.cancel()
            worker?.cancel()
            base = nil
        }

        func changed() {
            pending = true
            renew?.cancel()
            renew = nil
            guard ready, worker == nil else { return }
            worker = Task { @MainActor in
                defer { worker = nil }
                while pending, !Task.isCancelled, let base, let canvas {
                    pending = false
                    let start = ContinuousClock.now
                    let current = revision
                    guard let frame = client.frame(local, canvas: canvas) else { return }
                    sequence += 1
                    do {
                        let (bytes, dirty) = try await encoder.encode(
                            base: base, revision: current, frame: frame, session: session, sequence: sequence)
                        if current != revision || Task.isCancelled { continue }
                        try await relay.preview(bytes)
                        if dirty && !pending && !Task.isCancelled {
                            // Keep a stationary, unfinished drag visible through a pause.
                            renew = Task { [weak self] in
                                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                                self?.changed()
                            }
                        }
                    } catch { /* A dropped preview never prevents a durable save. */  }
                    try? await Task.sleep(until: start.advanced(by: .milliseconds(33)), clock: .continuous)
                }
            }
        }
    }
#endif
