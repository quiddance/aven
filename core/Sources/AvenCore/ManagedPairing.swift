import Foundation

/// Only providers with an enabled pairing implementation adopt this contract.
/// The provider validates invitations, authorization, deadlines and the final receipt.
public protocol ManagedPairingProvider: ManagedProvider {
    var pairingEnabled: Bool { get }
    var pairingInfoSource: (@Sendable () async throws -> ManagedDeviceInfo)? { get }
    @MainActor func makePairing(_ request: PairingRequest, sharing: ManagedDeviceInfo?) throws -> any PairingAttempt
}

extension ManagedPairingProvider {
    public var pairingEnabled: Bool { true }
    public var pairingInfoSource: (@Sendable () async throws -> ManagedDeviceInfo)? { nil }
}

/// A peer's description of itself. Never use it to select an approval target.
public struct ManagedDeviceInfo: Decodable, Sendable, Equatable {
    public let name: String
    public let model: String
    public let platform: String

    public init(name: String, model: String, platform: String) throws {
        guard [name, model, platform].allSatisfy({ !$0.isEmpty && ManagedMembership.validDeviceName($0) }),
            model.utf8.count <= 80, platform.utf8.count <= 24
        else { throw ManagedError.invalid }
        self.name = name
        self.model = model
        self.platform = platform
    }

    private enum CodingKeys: String, CodingKey { case name, model, platform }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: container.decode(String.self, forKey: .name),
            model: container.decode(String.self, forKey: .model),
            platform: container.decode(String.self, forKey: .platform))
    }
}

public enum PairingRequest {
    case inviteComputer(ManagedMembership)
    case inviteMobile(ManagedMembership)
    case join(invitation: String)
}

public enum PairingEvent {
    case invitation(String)
    case qr(Data)
    case displayCode(String)
    case enterCode
    case invalidCode
    case approve(deviceID: String, info: ManagedDeviceInfo? = nil)
    case awaitingApproval
    case paired
    case expired
    case failed
}

public enum PairingReply {
    case code(String)
    case approve(deviceID: String)
}

@MainActor
public protocol PairingAttempt: AnyObject {
    /// Each notice carries the remaining provider lifetime. Never extend a reservation.
    func start(_ receive: @escaping @MainActor (PairingEvent, Duration) -> Void)
    func reply(_ answer: PairingReply)
    /// Release the single-use attempt and discard secrets, including after a terminal notice.
    func close()
}
