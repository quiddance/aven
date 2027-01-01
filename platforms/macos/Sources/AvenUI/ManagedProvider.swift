#if !DEBUG && (AVEN_TESSERA || AVEN_MODULES || AVEN_PAIRING_PREVIEW || AVEN_FOLIO_OWNER_PREVIEW)
    #error("Identity and service bundles are development-only. Build the standalone browser for distribution.")
#endif

import Foundation
import AvenCore

#if AVEN_TESSERA
    import CTessera
    struct TesseraProvider: ManagedProvider {
        var availability: ManagedServiceStatus {
            tessera_capabilities_v1() & 1 == 1 ? .inactive : .excluded
        }

        var supportsHostedBilling: Bool { tessera_capabilities_v1() & 2 != 0 }
        var supportsDeviceRenaming: Bool { true }
        var supportsRecoveryReview: Bool { true }

        private struct Response: Decodable {
            let state: String
            let identity: String?
            let head: String?
            let deviceCount: Int?
            let canRecover: Bool?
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

        static func identifier(_ text: String?) throws -> String {
            guard let text, text.utf8.count == 43,
                !text.contains("+"), !text.contains("/"),
                let bytes = Data(
                    base64Encoded: text.replacingOccurrences(of: "-", with: "+")
                        .replacingOccurrences(of: "_", with: "/") + "="),
                bytes.count == 32, bytes.contains(where: { $0 != 0 }),
                bytes.base64EncodedString().dropLast().replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_") == text
            else { throw ManagedError.invalid }
            return text
        }

        static func decode(_ data: Data, for operation: ManagedOperation) throws -> ManagedSnapshot {
            let response = try JSONDecoder().decode(Response.self, from: data)
            switch (operation, response.state) {
            case (.checkKit(let file), "recoveryPreview"), (.previewRecovery(let file), "recoveryPreview"):
                guard let count = response.deviceCount, let eligible = response.canRecover,
                    let revision = response.revision, let generation = response.generation
                else { throw ManagedError.invalid }
                let review = try ManagedRecoveryReview(
                    file: file, head: identifier(response.head), generation: generation,
                    revision: revision, deviceCount: count)
                if case .checkKit = operation {
                    return .checkedKit(generation: generation, revision: revision)
                }
                guard eligible else { throw ManagedError.conflict }
                return .recoveryReview(review)
            case (.confirmRecovery, "recovered"), (.resumeRecovery, "recovered"):
                guard let revision = response.revision, let generation = response.generation,
                    generation > 0, revision > generation
                else { throw ManagedError.invalid }
                return .saved
            case (.manage(_, .close), "closed"): return .closed
            case (.manage(_, .permissions), "permissionsChanged"), (.manage(_, .remove), "revoked"):
                return .saved
            case (.manage, _), (.previewRecovery, _), (.checkKit, _), (.confirmRecovery, _), (.resumeRecovery, _):
                throw ManagedError.invalid
            case (.renameCurrentDevice(let membership, let name), "renamed"):
                return .connected(try membership.renamingCurrentDevice(to: name))
            case (.renameCurrentDevice, _): throw ManagedError.invalid
            case (.inspect, "empty"), (.refresh, "empty"), (.replaceKit, "empty"), (.checkout, "empty"),
                (.checkoutFor, "empty"),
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
            case .checkout, .checkoutFor, .portal:
                guard response.url != nil else { throw ManagedError.invalid }
            default:
                guard response.url == nil else { throw ManagedError.invalid }
            }
            guard let id = response.device, let rights = response.rights,
                let devices = response.devices, let revision = response.revision,
                let generation = response.generation
            else { throw ManagedError.invalid }
            let checkpoint = try ManagedCheckpoint(
                identity: identifier(response.identity), head: identifier(response.head))
            return .connected(
                try ManagedMembership(
                    current: ManagedDevice(id: id, rights: rights), devices: devices, revision: revision,
                    generation: generation, service: response.capability, active: response.active,
                    hostedPage: response.url, currentDeviceName: response.currentDeviceName ?? "",
                    checkpoint: checkpoint))
        }

        func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
            try await perform(operation, in: Self.managedRoot())
        }

        private func startManagement(
            _ change: ManagedChange, membership: ManagedMembership, database: URL
        ) throws -> OpaquePointer? {
            guard membership.permits(change), let checkpoint = membership.checkpoint else {
                throw ManagedError.refused
            }
            let identity = try Self.identifier(checkpoint.identity)
            let head = try Self.identifier(checkpoint.head)
            switch change {
            case .close:
                return tessera_manage_v1(TESSERA_CLOSE_IDENTITY.rawValue, database.path, identity, head, "", 0)
            case .remove(let device):
                return tessera_manage_v1(
                    TESSERA_REVOKE_DEVICE.rawValue, database.path, identity, head, try Self.identifier(device.id), 0)
            case .permissions(let device, let rights):
                return tessera_manage_v1(
                    TESSERA_SET_PERMISSIONS.rawValue, database.path, identity, head, try Self.identifier(device.id),
                    UInt32(rights))
            }
        }

        private func start(_ operation: ManagedOperation, in root: URL) throws -> OpaquePointer? {
            func path(_ url: URL) throws -> String {
                guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
                    url.path.hasPrefix("/"), !url.path.utf8.contains(0), url.path.utf8.count <= 4096
                else { throw ManagedError.invalid }
                return url.path
            }
            func prepareDirectory() throws {
                do {
                    try FileManager.default.createDirectory(
                        at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                } catch { throw ManagedError.storage }
            }
            let database = root.appendingPathComponent("identity.sqlite")
            _ = try path(database)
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
            case .activateAndSave(let file):
                request = (1, try path(file))
                try prepareDirectory()
            case .checkKit(let file), .previewRecovery(let file):
                return tessera_preview_recovery_v1(database.path, try path(file))
            case .confirmRecovery(let review):
                let file = try path(review.file)
                let head = try Self.identifier(review.head)
                try prepareDirectory()
                return tessera_recover_confirmed_v1(database.path, file, head)
            case .resumeRecovery(let file):
                return tessera_resume_recovery_v1(database.path, try path(file))
            case .manage(let membership, let change):
                return try startManagement(change, membership: membership, database: database)
            case .refresh: request = (3, "")
            case .replaceKit(let file): request = (4, try path(file))
            case .checkoutFor(let interval):
                guard supportsHostedBilling else { throw ManagedError.unsupported }
                switch interval {
                case .monthly: request = (5, "")
                case .quarterly: request = (8, "")
                case .annual: request = (9, "")
                }
            case .checkout, .portal:
                guard supportsHostedBilling else { throw ManagedError.unsupported }
                if case .checkout = operation { request = (5, "") } else { request = (6, "") }
            }
            return tessera_start_v2(request.0, database.path, request.1)
        }

        func subscriptionOverview() async throws -> ManagedSnapshot {
            try await subscriptionOverview(in: Self.managedRoot())
        }

        func subscriptionOverview(in root: URL) async throws -> ManagedSnapshot {
            try Task.checkCancellation()
            let database = root.appendingPathComponent("identity.sqlite")
            guard let handle = tessera_start_v2(7, database.path, "") else { return .saved }
            return try await poll(handle, for: .refresh)
        }

        func perform(_ operation: ManagedOperation, in root: URL) async throws -> ManagedSnapshot {
            try Task.checkCancellation()
            guard let handle = try start(operation, in: root) else {
                throw ManagedError.unavailable
            }
            return try await poll(handle, for: operation)
        }

        func subscriptionOffers() async throws -> [SubscriptionOffer] {
            guard let handle = tessera_start_v2(10, "", "") else { return [] }
            let data = try await receive(handle)
            let offers = try JSONDecoder().decode([SubscriptionOffer].self, from: data)
            guard offers.count <= 3, Set(offers.map(\.months)).count == offers.count else {
                throw ManagedError.invalid
            }
            return offers
        }

        private func poll(_ handle: OpaquePointer, for operation: ManagedOperation) async throws -> ManagedSnapshot {
            try Self.decode(await receive(handle), for: operation)
        }

    }
#elseif AVEN_FOLIO_SHARING
    import CTessera
    struct TesseraProvider {}
#endif

#if AVEN_TESSERA || AVEN_FOLIO_SHARING
    extension TesseraProvider {
        static func managedRoot() throws -> URL {
            #if AVEN_FOLIO_SHARING && DEBUG && !AVEN_FOLIO_DISTRIBUTION
                let directory = "Aven/ManagedFolioPreview"
            #elseif AVEN_PAIRING_PREVIEW && DEBUG
                let directory = "Aven/ManagedPairingPreview"
            #else
                let directory = "Aven/Managed"
            #endif
            return try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
            ).appendingPathComponent(directory, isDirectory: true)
        }

        func receive(_ handle: OpaquePointer, capacity: Int = 16384, pollInterval: Duration = .milliseconds(50))
            async throws -> Data
        {
            defer {
                if Task.isCancelled { tessera_cancel_v1(handle) }
                tessera_release_v1(handle)
            }
            var buffer = [UInt8](repeating: 0, count: capacity)
            while true {
                try Task.checkCancellation()
                let result = buffer.withUnsafeMutableBufferPointer { bytes in
                    tessera_poll_v1(handle, bytes.baseAddress, bytes.count)
                }
                try Task.checkCancellation()
                switch result {
                case 0: try await Task.sleep(for: pollInterval)
                case -2: throw ManagedError.refused
                case -3: throw ManagedError.storage
                case -4: throw ManagedError.unavailable
                case -5: throw ManagedError.unsupported
                case -6: throw ManagedError.conflict
                case -7: throw CancellationError()
                case 1...Int32(capacity):
                    return Data(buffer.prefix(Int(result)))
                default: throw ManagedError.invalid
                }
            }
        }
    }
#endif

/// Only the independent identity build can substitute another adapter. The managed
/// build always uses its bundled identity or excludes the account surface.
func configuredIdentity(_ independent: any ManagedProvider) -> any ManagedProvider {
    guard !AccountPolicy.primary.isEmpty else { return independent }
    #if AVEN_TESSERA
        guard independent is TesseraProvider else { return StandaloneProvider() }
        return independent
    #else
        return StandaloneProvider()
    #endif
}

// The sharing preview only calls Tessera from explicit Folio actions.
// Keep Settings and background account services in standalone mode.
#if AVEN_TESSERA && !AVEN_FOLIO_SHARING
    let managedProvider = configuredIdentity(TesseraProvider())
#else
    let managedProvider = configuredIdentity(StandaloneProvider())
#endif
