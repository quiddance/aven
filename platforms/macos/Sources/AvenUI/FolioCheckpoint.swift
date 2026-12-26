#if AVEN_FOLIO_SHARING
    import AvenCore
    import CryptoKit
    import AvenKit
    import CAvenFolio
    import Foundation

    typealias FolioCheckpoint = AvenCore.FolioCheckpoint

    extension FolioCheckpoint {
        @MainActor
        private static func normalized(_ bytes: Data) throws -> Data {
            guard let session = FolioSession(bytes) else { throw ShareFailure.invalid }
            return session.drawing
        }

        @MainActor
        static func materialize(_ data: Map, files: [String: Data]? = nil) throws -> FolioShareDocument {
            try materialize(data, files: files, normalize: normalized)
        }

        @MainActor
        static func decode(_ bytes: Data, revision: Int, cache: FolioAssetCache? = nil) throws -> FolioShareDocument {
            try decode(
                bytes, revision: revision,
                resolve: { manifest in
                    guard let cache else { throw ShareFailure.invalid }
                    return try cache.resolve(manifest)
                }, normalize: normalized)
        }

        @MainActor
        static func rebase(_ local: FolioShareDocument, from base: FolioShareDocument, onto head: FolioShareDocument)
            throws -> FolioShareDocument
        {
            try rebase(
                local, from: base, onto: head, digest: { Data(SHA256.hash(data: $0)).folioToken },
                merge: mergeDrawing, normalize: normalized)
        }

        private static func mergeDrawing(_ input: Data) throws -> Data {
            let capacity = 8_388_608
            var output = Data(count: capacity)
            let size = output.withUnsafeMutableBytes { target in
                input.withUnsafeBytes { source in
                    aven_folio_rebase(
                        source.bindMemory(to: UInt8.self).baseAddress, source.count,
                        target.bindMemory(to: UInt8.self).baseAddress, capacity)
                }
            }
            guard size > 0 else { throw ShareFailure.conflict }
            return output.prefix(size)
        }
    }
#endif
