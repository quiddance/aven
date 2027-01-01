#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import CAvenFolioOwner
    import Foundation

    typealias ShareFailure = SnapshotError
    typealias WorkspaceSnapshots = SnapshotTransport<SnapshotVault>

    private final class SnapshotOwner {
        private let handle: OpaquePointer

        init() throws {
            let root = try TesseraProvider.managedRoot()
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let path = root.appendingPathComponent("identity.sqlite").path
            guard let session = aven_folio_session_open_v1(path) else { throw ShareFailure.unavailable }
            handle = session
        }

        deinit { aven_folio_session_release_v1(handle) }

        @MainActor
        func request(_ op: String, data: Data) async throws -> Data {
            let limit = 12 * 1024 * 1024
            guard !data.isEmpty, data.count <= limit else { throw ShareFailure.tooLarge }
            let job = data.withUnsafeBytes { bytes in
                aven_folio_session_request_v1(handle, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
            guard let job else { throw ShareFailure.unavailable }
            return try await TesseraProvider().receive(
                job, capacity: op == "status" ? 64 * 1024 : limit, pollInterval: .milliseconds(10))
        }
    }

    final class SnapshotNoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    extension SnapshotTransport where Storage == SnapshotVault {
        static func local(store: AvenStore) throws -> Self {
            // Keep the deployed storage location and access checks. A collection
            // never opens a drawing or needs to read the Folio journal.
            guard !store.isShutDown, !store.isPrivate, let directory = store.folios?.directory,
                let base = FolioEndpoints.viewer
            else {
                throw ShareFailure.unavailable
            }
            let scope = SnapshotSessions.Scope(
                directory: directory, space: store.space.id, profile: store.selectedProfileID)
            return Self(
                base: base, vault: .local(in: directory),
                accessible: { [weak store] in
                    guard let store else { return false }
                    return !store.isShutDown && !store.isPrivate
                        && store.space.id == scope.space && store.selectedProfileID == scope.profile
                        && !store.isSpaceLocked(scope.space) && store.isProfileAccessible(scope.profile)
                },
                exchange: { [weak store] op, data in
                    guard let store else { throw ShareFailure.unavailable }
                    let send = try store.snapshotSessions.connection(for: scope) {
                        let owner = try SnapshotOwner()
                        return { try await owner.request($0, data: $1) }
                    }
                    let generation = store.snapshotSessions.generation
                    let result = try await send(op, data)
                    guard store.snapshotSessions.generation == generation else { throw ShareFailure.unavailable }
                    return result
                })
        }

        func publicSnapshot(_ id: String, limit: Int) async throws -> Data {
            guard accessible() else { throw ShareFailure.unavailable }
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 12
            let session = URLSession(configuration: config, delegate: SnapshotNoRedirect(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let endpoint = base.appendingPathComponent("f").appendingPathComponent(id)
            let (bytes, response) = try await session.bytes(from: endpoint)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ShareFailure.unavailable }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw ShareFailure.tooLarge }
                data.append(byte)
            }
            guard accessible() else { throw ShareFailure.unavailable }
            return data
        }
    }
#endif
