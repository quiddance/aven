import Foundation

public enum ManagedServiceStatus: Equatable, Sendable {
    case excluded, unavailable, inactive, needsIdentity, needsSubscription, entitled, disabled
}

public enum ManagedOperation: Sendable {
    // Read-only local hint. Never unlock credentials, create storage or contact a provider.
    case inspect
    case activateAndSave(URL)
    case recoverAndRevokeOthers(URL)
    case refresh
    case renameCurrentDevice(ManagedMembership, name: String)
    case replaceKit(URL)
    case checkout
    case portal
}

public enum ManagedError: Error {
    case unavailable, refused, storage, unsupported, conflict, invalid
}

public enum ManagedSnapshot: Sendable {
    case empty, saved, pending, pendingRecovery, recoveryRequired, closed
    case connected(ManagedMembership)

    public var canSetUp: Bool {
        if case .empty = self { return true }
        return false
    }

    public var canRefresh: Bool {
        switch self {
        case .closed, .empty: false
        default: true
        }
    }

    public var canRecover: Bool {
        switch self {
        case .empty, .pendingRecovery, .recoveryRequired: true
        default: false
        }
    }
}

public struct ManagedDevice: Identifiable, Decodable, Equatable, Sendable {
    public let id: String
    public let rights: Int

    public init(id: String, rights: Int) {
        self.id = id
        self.rights = rights
    }

    public var canAdminister: Bool { rights & 1 != 0 }
    public var canManageBilling: Bool { rights & 2 != 0 }
    public var canUseServices: Bool { rights & 4 != 0 }
}

public struct ManagedMembership: Sendable {
    public private(set) var currentDeviceName: String
    public let current: ManagedDevice
    public let devices: [ManagedDevice]
    public let revision: Int
    public let generation: Int
    public let status: ManagedServiceStatus
    public let service: String?
    public let hostedPage: URL?

    public init(
        current: ManagedDevice, devices: [ManagedDevice], revision: Int, generation: Int,
        service: String? = nil, active: Bool? = nil, hostedPage: URL? = nil, currentDeviceName: String = ""
    ) throws {
        guard Self.validDeviceName(currentDeviceName), generation > 0, revision >= generation,
            devices.contains(current), Set(devices.map(\.id)).count == devices.count,
            devices.allSatisfy({ !$0.id.isEmpty && (0...7).contains($0.rights) }),
            devices.contains(where: \.canAdminister),
            (active == nil) == (service == nil),
            service == nil || (current.canUseServices && service?.isEmpty == false),
            hostedPage == nil || (service == nil && current.canManageBilling)
        else { throw ManagedError.invalid }

        self.currentDeviceName = currentDeviceName
        self.current = current
        self.devices = [current] + devices.filter { $0.id != current.id }
        self.revision = revision
        self.generation = generation
        self.status = active.map { $0 ? .entitled : .needsSubscription } ?? .unavailable
        self.service = service
        self.hostedPage = hostedPage
    }

    public static func validDeviceName(_ name: String) -> Bool {
        guard name.utf8.count <= 96, name == name.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return name.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0...31, 127...159, 0x061C, 0x200E, 0x200F, 0x2028...0x202E, 0x2066...0x2069: false
            default: true
            }
        }
    }

    public func renamingCurrentDevice(to name: String) throws -> Self {
        guard hostedPage == nil, Self.validDeviceName(name) else { throw ManagedError.invalid }
        var updated = self
        updated.currentDeviceName = name
        return updated
    }
}

public protocol ManagedProvider: Sendable {
    // Discovery must be local, side-effect free and independent of connectivity.
    var availability: ManagedServiceStatus { get }
    var supportsDeviceRenaming: Bool { get }
    func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot
}

extension ManagedProvider {
    public var supportsDeviceRenaming: Bool { false }
}

public struct StandaloneProvider: ManagedProvider {
    public init() {}
    public var availability: ManagedServiceStatus { .excluded }
    public func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
        throw ManagedError.unsupported
    }
}
