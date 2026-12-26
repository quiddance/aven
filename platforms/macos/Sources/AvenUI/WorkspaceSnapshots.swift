#if AVEN_FOLIO_SHARING
    import AvenCore
    import AvenKit
    import CAvenFolioOwner
    import Foundation

    typealias ShareFailure = SnapshotError
    typealias WorkspaceSnapshots = SnapshotTransport<SnapshotVault>

    extension TesseraProvider {
        func snapshotRequest(_ op: String, data: Data) async throws -> Data {
            let root = try Self.managedRoot()
            let limit = 12 * 1024 * 1024
            guard !data.isEmpty, data.count <= limit else { throw ShareFailure.tooLarge }
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let path = root.appendingPathComponent("identity.sqlite").path
            let job = data.withUnsafeBytes { bytes in
                aven_folio_request_v1(path, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
            guard let job else { throw ShareFailure.unavailable }
            // Status is bounded to 32 invites and 64 grants. Only reads return a document.
            return try await receive(job, capacity: op == "status" ? 64 * 1024 : limit)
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
            guard !store.isPrivate, let directory = store.folios?.directory, let base = FolioEndpoints.viewer else {
                throw ShareFailure.unavailable
            }
            return Self(
                base: base, vault: .local(in: directory),
                accessible: { [weak store] in
                    guard let store else { return false }
                    return !store.isPrivate && !store.isSpaceLocked(store.space.id)
                        && store.isProfileAccessible(store.selectedProfileID)
                }, exchange: { try await TesseraProvider().snapshotRequest($0, data: $1) })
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
