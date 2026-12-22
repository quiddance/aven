import Foundation

public enum ManagedServiceStatus: Equatable, Sendable {
    case excluded, unavailable, inactive, needsIdentity, needsSubscription, entitled, disabled
}

public enum ManagedOperation: Sendable {
    // Read-only local hint. Never unlock credentials, create storage or contact a provider.
    case inspect
    case activateAndSave(URL)
    case checkKit(URL)
    case previewRecovery(URL)
    case confirmRecovery(ManagedRecoveryReview)
    case resumeRecovery(URL)
    case manage(ManagedMembership, ManagedChange)
    case refresh
    case renameCurrentDevice(ManagedMembership, name: String)
    case replaceKit(URL)
    case checkout
    case checkoutFor(BillingInterval)
    case portal
}

public enum BillingInterval: UInt8, Codable, Sendable, CaseIterable {
    case monthly = 1, quarterly = 3, annual = 12
}

/// Public display information only. The provider resolves checkout prices.
public struct SubscriptionOffer: Equatable, Sendable, Codable {
    public let months: BillingInterval
    public let currency: String
    public let amount: Int

    public init(months: BillingInterval, currency: String, amount: Int) throws {
        guard (1...99_999_999).contains(amount), currency.utf8.count == 3,
            currency.utf8.allSatisfy({ (97...122).contains($0) })
        else { throw ManagedError.invalid }
        self.months = months
        self.currency = currency
        self.amount = amount
    }

    private enum CodingKeys: String, CodingKey { case months, currency, amount }
    public init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            months: row.decode(BillingInterval.self, forKey: .months),
            currency: row.decode(String.self, forKey: .currency),
            amount: row.decode(Int.self, forKey: .amount))
    }
}

public enum ManagedChange: Sendable {
    case remove(ManagedDevice)
    case permissions(ManagedDevice, rights: Int)
    case close
}

// These values are short-lived comparison inputs. They never grant access.
public struct ManagedCheckpoint: Sendable {
    public let identity: String
    public let head: String

    public init(identity: String, head: String) throws {
        guard !identity.isEmpty, !head.isEmpty else { throw ManagedError.invalid }
        self.identity = identity
        self.head = head
    }
}

public struct ManagedRecoveryReview: Sendable {
    public let file: URL
    public let head: String
    public let generation: Int
    public let revision: Int
    public let deviceCount: Int

    public init(file: URL, head: String, generation: Int, revision: Int, deviceCount: Int) throws {
        guard file.isFileURL, !head.isEmpty, generation > 0, revision >= generation,
            deviceCount > 0, deviceCount <= revision
        else { throw ManagedError.invalid }
        self.file = file
        self.head = head
        self.generation = generation
        self.revision = revision
        self.deviceCount = deviceCount
    }
}

public enum ManagedError: Error {
    case unavailable, refused, storage, unsupported, conflict, invalid
}

public enum ManagedSnapshot: Sendable {
    case empty, saved, pending, pendingRecovery, recoveryRequired, closed
    case connected(ManagedMembership)
    case recoveryReview(ManagedRecoveryReview)
    case checkedKit(generation: Int, revision: Int)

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

    public let info: ManagedDeviceInfo?
    public init(id: String, rights: Int, info: ManagedDeviceInfo? = nil) {
        self.info = info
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
    public let checkpoint: ManagedCheckpoint?

    public var canManageIdentity: Bool {
        current.canAdminister && checkpoint != nil && hostedPage == nil
    }

    public func permits(_ change: ManagedChange) -> Bool {
        guard canManageIdentity else { return false }
        switch change {
        case .close: return true
        case .remove(let target):
            return target != current && devices.contains(target)
        case .permissions(let target, let rights):
            guard devices.contains(target), (0...7).contains(rights), target.rights != rights else { return false }
            return rights & 1 != 0 || devices.contains { $0 != target && $0.canAdminister }
        }
    }

    public init(
        current: ManagedDevice, devices: [ManagedDevice], revision: Int, generation: Int,
        service: String? = nil, active: Bool? = nil, hostedPage: URL? = nil, currentDeviceName: String = "",
        checkpoint: ManagedCheckpoint? = nil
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
        self.checkpoint = checkpoint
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
    var supportsHostedBilling: Bool { get }
    var supportsDeviceRenaming: Bool { get }
    var supportsRecoveryReview: Bool { get }
    func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot
    func subscriptionOffers() async throws -> [SubscriptionOffer]
    /// Read-only checks may run periodically for saved accounts. Never replay pending changes.
    func subscriptionOverview() async throws -> ManagedSnapshot
}

extension ManagedProvider {
    public func subscriptionOffers() async throws -> [SubscriptionOffer] { [] }
    public func subscriptionOverview() async throws -> ManagedSnapshot { .saved }
    public var supportsHostedBilling: Bool { false }
    public var supportsDeviceRenaming: Bool { false }
    public var supportsRecoveryReview: Bool { false }
}

public struct StandaloneProvider: ManagedProvider {
    public init() {}
    public var availability: ManagedServiceStatus { .excluded }
    public func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
        throw ManagedError.unsupported
    }
}
