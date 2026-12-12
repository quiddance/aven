import Foundation
import AvenCore

#if AVEN_TESSERA
    import CTessera
    struct TesseraProvider: ManagedProvider {
        var availability: ManagedServiceStatus {
            tessera_capabilities_v1() & 1 == 1 ? .inactive : .excluded
        }

        var supportsDeviceRenaming: Bool { true }

        private struct Response: Decodable {
            let state: String
            let device: String?
            let currentDeviceName: String?
            let devices: [ManagedDevice]?
            let revision: Int?
            let generation: Int?
            let rights: Int?
            let url: URL?
            let capability: String?
            let active: Bool?
        }

        static func decode(_ data: Data, for operation: ManagedOperation) throws -> ManagedSnapshot {
            let response = try JSONDecoder().decode(Response.self, from: data)
            switch (operation, response.state) {
            case (.renameCurrentDevice(let membership, let name), "renamed"):
                return .connected(try membership.renamingCurrentDevice(to: name))
            case (.renameCurrentDevice, _): throw ManagedError.invalid
            case (.inspect, "empty"), (.refresh, "empty"), (.replaceKit, "empty"), (.checkout, "empty"),
                (.portal, "empty"):
                return .empty
            case (.inspect, "saved"): return .saved
            case (.refresh, "pending"): return .pending
            case (.refresh, "pendingRecovery"): return .pendingRecovery
            case (.refresh, "recoveryRequired"): return .recoveryRequired
            case (.refresh, "closed"): return .closed
            case (.inspect, _): throw ManagedError.invalid
            case (_, "connected"): break
            default: throw ManagedError.invalid
            }
            switch operation {
            case .checkout, .portal:
                guard response.url != nil else { throw ManagedError.invalid }
            default:
                guard response.url == nil else { throw ManagedError.invalid }
            }
            guard let id = response.device, let rights = response.rights,
                let devices = response.devices, let revision = response.revision,
                let generation = response.generation
            else { throw ManagedError.invalid }
            return .connected(
                try ManagedMembership(
                    current: ManagedDevice(id: id, rights: rights), devices: devices, revision: revision,
                    generation: generation, service: response.capability, active: response.active,
                    hostedPage: response.url, currentDeviceName: response.currentDeviceName ?? ""))
        }

        func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
            ).appendingPathComponent("Aven/Managed", isDirectory: true)
            return try await perform(operation, in: root)
        }

        private func start(_ operation: ManagedOperation, in root: URL) throws -> OpaquePointer? {
            let database = root.appendingPathComponent("identity.sqlite")
            let request: (UInt32, String)
            switch operation {
            case .renameCurrentDevice(let membership, let name):
                guard membership.hostedPage == nil, ManagedMembership.validDeviceName(name),
                    !membership.current.id.utf8.contains(0)
                else { throw ManagedError.invalid }
                return tessera_rename_device_v1(
                    database.path, membership.current.id, UInt64(membership.revision), membership.currentDeviceName,
                    name)
            case .inspect: request = (0, "")
            case .activateAndSave(let file): request = (1, file.path)
            case .recoverAndRevokeOthers(let file): request = (2, file.path)
            case .refresh: request = (3, "")
            case .replaceKit(let file): request = (4, file.path)
            case .checkout: request = (5, "")
            case .portal: request = (6, "")
            }
            if request.0 == 1 || request.0 == 2 {
                try FileManager.default.createDirectory(
                    at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            return tessera_start_v2(request.0, database.path, request.1)
        }

        func perform(_ operation: ManagedOperation, in root: URL) async throws -> ManagedSnapshot {
            try Task.checkCancellation()
            guard let handle = try start(operation, in: root) else {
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
                    return try Self.decode(Data(buffer.prefix(Int(result))), for: operation)
                default: throw ManagedError.invalid
                }
            }
        }
    }
    let managedProvider: any ManagedProvider = TesseraProvider()
#else
    let managedProvider: any ManagedProvider = StandaloneProvider()
#endif
