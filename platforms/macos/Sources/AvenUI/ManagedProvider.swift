import Foundation
import AvenCore

#if AVEN_TESSERA
    import CTessera
    private struct TesseraProvider: ManagedProvider {
        var availability: ManagedServiceStatus {
            tessera_capabilities_v1() & 1 == 1 ? .inactive : .excluded
        }

        private struct Response: Decodable {
            let device: String
            let generation: Int
            let rights: Int
            let url: URL?
            let capability: String?
            let active: Bool?
        }

        func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
            let request: (UInt32, String)
            switch operation {
            case .activateAndSave(let file): request = (1, file.path)
            case .recoverAndRevokeOthers(let file): request = (2, file.path)
            case .refresh: request = (3, "")
            case .replaceKit(let file): request = (4, file.path)
            case .checkout: request = (5, "")
            case .portal: request = (6, "")
            }
            try Task.checkCancellation()
            let manager = FileManager.default
            let root = try manager.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ).appendingPathComponent("Aven/Managed", isDirectory: true)
            let database = root.appendingPathComponent("identity.sqlite")
            if request.0 >= 3 && !manager.fileExists(atPath: database.path) {
                return ManagedSnapshot(status: .needsIdentity)
            }
            try manager.createDirectory(
                at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard let handle = tessera_start_v1(request.0, database.path, request.1) else {
                throw ManagedError.unavailable
            }
            defer { tessera_release_v1(handle) }
            var buffer = [UInt8](repeating: 0, count: 16384)
            while true {
                try Task.checkCancellation()
                let result = buffer.withUnsafeMutableBufferPointer { bytes in
                    tessera_poll_v1(handle, bytes.baseAddress, bytes.count)
                }
                switch result {
                case 0: try await Task.sleep(for: .milliseconds(50))
                case -2: throw ManagedError.refused
                case -3: throw ManagedError.storage
                case -4: throw ManagedError.unavailable
                case -5: throw ManagedError.unsupported
                case -6: throw ManagedError.conflict
                case 1...16384:
                    let response = try JSONDecoder().decode(Response.self, from: Data(buffer.prefix(Int(result))))
                    let status: ManagedServiceStatus =
                        response.active.map { $0 ? .entitled : .needsSubscription } ?? .unavailable
                    return ManagedSnapshot(
                        status: status, device: response.device, generation: response.generation,
                        rights: response.rights, service: response.capability, hostedPage: response.url)
                default: throw ManagedError.invalid
                }
            }
        }
    }
    let managedProvider: any ManagedProvider = TesseraProvider()
#else
    let managedProvider: any ManagedProvider = StandaloneProvider()
#endif
