#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import CryptoKit
    import Foundation

    struct FolioPresence: Encodable {
        let v = 1
        let session: UUID
        let sequence: Int
        let x: Double?
        let y: Double?
        let expires = FolioLiveWire.deadline()

        private enum CodingKeys: CodingKey { case v, session, sequence, x, y }
    }

    @MainActor protocol FolioPresenceProvider: AnyObject {
        var cursorInterval: Duration { get }
        func post(_ sample: FolioPresence) async throws
    }

    extension FolioPresenceProvider {
        var cursorInterval: Duration { .milliseconds(65) }
    }

    // This preview uses a short-lived document-scoped capability. Neither
    // credentials nor cursor samples belong in a URL or a persistent cache.
    @MainActor
    final class FolioRelay: FolioPresenceProvider {
        private static let updates = network()
        private static let cursors = network()
        private static func network() -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            return URLSession(configuration: configuration, delegate: SnapshotNoRedirect(), delegateQueue: nil)
        }
        private typealias Lease = FolioLiveWire.Lease
        private let socket: FolioSocket?
        private let endpoint: URL
        private let lease: Lease
        private let key: SymmetricKey
        private let context: Data
        private let previewContext: Data
        let publication: String
        private let accessible: () -> Bool
        let renew = ContinuousClock.now.advanced(by: .seconds(90))
        var revision: Int { lease.revision }
        var cursorInterval: Duration { lease.cursorInterval }

        init(viewer: URL, record: FolioShareVault.Record, response: Data, accessible: @escaping () -> Bool) throws {
            #if AVEN_FOLIO_DISTRIBUTION
                guard let base = FolioEndpoints.live else { throw ShareFailure.unavailable }
            #else
                guard viewer.scheme == "http", viewer.host == "127.0.0.1" else { throw ShareFailure.unavailable }
                let base = viewer
            #endif
            lease = try JSONDecoder().decode(Lease.self, from: response)
            key = SymmetricKey(data: record.key)
            publication = record.id
            previewContext = Data(("folio:preview:v1:" + record.id).utf8)
            context = Data(("folio:presence:v1:" + record.id).utf8)
            endpoint = base.appendingPathComponent("v1/folio-live")
            self.accessible = accessible
            if lease.socket == 1 {
                #if AVEN_FOLIO_DISTRIBUTION
                    let loopback = false
                #else
                    let loopback = true
                #endif
                guard let url = FolioLiveWire.endpoint(base, loopback: loopback) else { throw ShareFailure.unavailable }
                socket = FolioSocket(url: url, hello: try lease.hello(), session: Self.cursors)
            } else {
                guard lease.socket == nil else { throw ShareFailure.unavailable }
                socket = nil
            }
        }

        private func send(_ fields: [String: Any], timeout: Double) async throws -> Data {
            guard accessible() else { throw ShareFailure.unavailable }
            var request = URLRequest(url: endpoint, timeoutInterval: timeout)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(
                withJSONObject: fields.merging(["token": lease.token]) { _, new in new })
            let network = fields["op"] as? String == "wait" ? Self.updates : Self.cursors
            let (data, response) = try await network.data(for: request)
            guard accessible(), let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status)
            else { throw ShareFailure.unavailable }
            return data
        }

        func wait(after revision: Int) async throws -> FolioLiveWire.Update {
            let bytes = try await send(["op": "wait", "revision": revision], timeout: 35)
            return try JSONDecoder().decode(FolioLiveWire.Update.self, from: bytes)
        }

        func observePeople(_ people: FolioParticipants) {
            guard lease.online == 1, accessible() else { return }
            socket?.start { [weak people, accessible] summary in
                people?.summary = accessible() ? summary : nil
            }
        }

        func close() { socket?.stop() }

        private func transmit(
            _ kind: FolioLiveWire, _ sealed: Data, expires: ContinuousClock.Instant = FolioLiveWire.deadline()
        ) async throws {
            guard accessible() else { throw ShareFailure.unavailable }
            if let socket {
                guard let frame = kind.frame(sealed: sealed) else { throw ShareFailure.tooLarge }
                try await socket.send(frame, expires: expires, accessible: accessible)
            } else {
                let operation = kind == .cursor ? "cursor" : "preview"
                _ = try await send(["op": operation, "body": sealed.folioToken], timeout: 1)
            }
        }

        func preview(_ payload: Data) async throws {
            guard payload.count <= 131072 - 28,
                let box = try AES.GCM.seal(payload, using: key, authenticating: previewContext).combined
            else { throw ShareFailure.tooLarge }
            try await transmit(.preview, box)
        }

        func post(_ sample: FolioPresence) async throws {
            let payload = try JSONEncoder().encode(sample)
            guard let sealed = try AES.GCM.seal(payload, using: key, authenticating: context).combined else {
                throw ShareFailure.invalid
            }
            try await transmit(.cursor, sealed, expires: sample.x == nil ? FolioLiveWire.deadline() : sample.expires)
        }
    }

    @MainActor
    final class FolioLive {
        private static let active = NSHashTable<FolioLive>.weakObjects()
        let local: UUID
        weak var canvas: FolioSession?
        private let session = UUID()
        private var sequence = 0
        private var sender: Task<Void, Never>?
        private var stopped = false
        private var pending: FolioPresence?
        private var visible = false
        private var provider: (any FolioPresenceProvider)?
        var dragging = false

        init(local: UUID, canvas: FolioSession, provider: (any FolioPresenceProvider)? = nil) {
            self.local = local
            self.canvas = canvas
            self.provider = provider
            Self.active.add(self)
        }

        static func canApply(_ id: UUID) -> Bool {
            !active.allObjects.contains {
                $0.local == id && ($0.dragging || $0.canvas?.textEditor != nil || $0.canvas?.importing == true)
            }
        }

        static func stop(publication: String) {
            for observer in active.allObjects where observer.previews?.publication == publication {
                observer.stop()
            }
        }

        func stop() {
            stopped = true
            disconnect()
        }

        private func disconnect() {
            sender?.cancel()
            sender = nil
            pending = nil
            visible = false
            (provider as? FolioRelay)?.close()
            provider = nil
            previews?.stop()
            previews = nil
        }

        // Keep at most one in flight and one replaceable sample, including exit.
        func move(_ point: CGPoint?) {
            guard provider != nil, point != nil || visible else { return }
            visible = point != nil
            sequence += 1
            pending = FolioPresence(
                session: session, sequence: sequence, x: point.map { Double($0.x) }, y: point.map { Double($0.y) })
            guard sender == nil else { return }
            sender = Task { @MainActor in
                defer { if !Task.isCancelled { sender = nil } }
                while !Task.isCancelled, let sample = pending, let provider {
                    pending = nil
                    // A queued exit still hides the marker even after a slow send.
                    guard sample.x == nil || ContinuousClock.now < sample.expires else { continue }
                    try? await provider.post(sample)
                    try? await Task.sleep(for: provider.cursorInterval)
                }
            }
        }

        private var previews: FolioPreviews?

        var previewReady: Bool { previews?.ready == true }
        func changed() { previews?.changed() }

        static func confirmed(_ record: FolioShareVault.Record, document: FolioShareDocument) {
            for observer in active.allObjects where observer.previews?.publication == record.id {
                observer.previews?.confirmed(revision: record.revision, document: document)
            }
        }

        func observe(_ client: FolioSharing, monitor: FolioApprovals) async {
            var retry = FolioSubscriptionRetry()
            while !Task.isCancelled && !stopped {
                do {
                    guard let record = try client.publication(local), record.canSync() else { return }
                    let relay = try await client.live(local)
                    try Task.checkCancellation()
                    guard !stopped, let canvas else { return }
                    provider = relay
                    relay.observePeople(canvas.people)
                    previews = FolioPreviews(
                        relay: relay, client: client, canvas: canvas, local: local, session: UUID())
                    defer { disconnect() }
                    var head = relay.revision
                    while !Task.isCancelled && !stopped && ContinuousClock.now < relay.renew {
                        guard let current = try client.publication(local), current.id == record.id, current.canSync()
                        else { return }
                        if retry.needsUpdate(
                            head: head, revision: current.revision, pending: monitor.syncFailed,
                            previewReady: previews?.ready == true)
                        {
                            guard !monitor.busy && !monitor.sending && !monitor.confirming else {
                                try await Task.sleep(for: .milliseconds(200))
                                continue
                            }
                            do {
                                try await client.update(local)
                                monitor.resetSync()
                                retry.updated()
                            } catch ShareFailure.busy {
                                try await Task.sleep(for: .milliseconds(300))
                                continue
                            }
                        }
                        guard let synced = try client.publication(local) else { return }
                        let update = try await relay.wait(after: synced.revision)
                        guard !Task.isCancelled, !stopped else { return }
                        head = update.revision
                        retry.received()
                        if update.claimsChanged == true {
                            monitor.claimsChanged(client, id: local, publication: record.id)
                        }
                    }
                } catch {
                    if Task.isCancelled || stopped { return }
                    monitor.markPending()
                    try? await Task.sleep(for: retry.disconnected())
                }
            }
        }
    }
#endif
