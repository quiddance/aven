import Foundation

public enum ManagedServiceStatus: Equatable, Sendable {
    case excluded, unavailable, inactive, needsIdentity, needsSubscription, entitled, disabled
}

public enum ManagedOperation: Sendable {
    case activateAndSave(URL)
    case recoverAndRevokeOthers(URL)
    case refresh
    case replaceKit(URL)
    case checkout
    case portal
}

public enum ManagedError: Error {
    case unavailable, refused, storage, unsupported, conflict, invalid
}

public struct ManagedSnapshot: Sendable {
    public let status: ManagedServiceStatus
    public let device: String?
    public let generation: Int?
    public let rights: Int
    public let service: String?
    public let hostedPage: URL?

    public init(
        status: ManagedServiceStatus, device: String? = nil, generation: Int? = nil,
        rights: Int = 0, service: String? = nil, hostedPage: URL? = nil
    ) {
        self.status = status
        self.device = device
        self.generation = generation
        self.rights = rights
        self.service = service
        self.hostedPage = hostedPage
    }
}

public protocol ManagedProvider: Sendable {
    // Discovery must be local, side-effect free and independent of connectivity.
    var availability: ManagedServiceStatus { get }
    func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot
}

public struct StandaloneProvider: ManagedProvider {
    public init() {}
    public var availability: ManagedServiceStatus { .excluded }
    public func perform(_ operation: ManagedOperation) async throws -> ManagedSnapshot {
        throw ManagedError.unsupported
    }
}
