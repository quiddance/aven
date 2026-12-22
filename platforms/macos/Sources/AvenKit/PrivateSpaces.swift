import AvenCore
import CustosMac
import Combine
import Foundation
import LocalAuthentication

public typealias SpaceProtection = AvenCore.SpaceProtection
public typealias SpaceProtectionSettings = AvenCore.SpaceProtectionSettings

enum SpaceCredentialError: LocalizedError {
    case unavailable, invalidSecret, invalidPassword, systemUnavailable
    var errorDescription: String? {
        switch self {
        case .unavailable: "Shared encrypted storage is unavailable. The Space remains locked."
        case .invalidPassword: "Use at least 12 characters, not just numbers."
        case .invalidSecret: "Use a password of at least 8 characters or a passcode of 6 to 12 digits."
        case .systemUnavailable: "Mac authentication is unavailable. Check your Mac’s login settings and try again."
        }
    }
}

// Presentation grants are published only after custos has opened the vault.
@MainActor
public final class PrivateSpaces: ObservableObject {
    @Published public private(set) var pendingSpace: UUID?
    @Published public private(set) var failure: String?
    @Published public private(set) var revision: UInt = 0
    @Published public private(set) var sealingSpaces = Set<UUID>()
    @Published public private(set) var authenticationSuspended = false
    @Published private var grants: [UUID: Grant] = [:]
    var onChange: (() -> Void)?
    private struct Grant: Equatable { let profile: UUID; let protection: SpaceProtectionSettings }
    private let hardwareAvailable: () -> Bool
    private let deviceAvailable: () -> Bool
    private let deviceStorageAvailable: () -> Bool
    // Retry state belongs to the shared core and survives restart.
    private var context: LAContext?
    private var generation = UUID()
    private var preparation: Task<SpaceProtectionSettings?, Error>?

    public convenience init() {
        self.init(
            deviceAvailable: { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) },
            deviceStorageAvailable: { MacVault.supportsDeviceAuthentication })
    }
    init(
        deviceAvailable: @escaping () -> Bool, deviceStorageAvailable: @escaping () -> Bool = { true },
        hardwareAvailable: @escaping () -> Bool = { MacVault.supportsHardwareBinding }
    ) {
        self.hardwareAvailable = hardwareAvailable
        self.deviceAvailable = deviceAvailable
        self.deviceStorageAvailable = deviceStorageAvailable
    }
    public var supportsHardwareBinding: Bool { hardwareAvailable() }
    public static func acceptsPassword(_ secret: String, portable: Bool) -> Bool {
        portable ? MacVault.acceptsPortablePassword(secret) : acceptsSecret(secret)
    }
    public var supportsDeviceAuthentication: Bool { deviceAvailable() && deviceStorageAvailable() }
    public static func acceptsSecret(_ secret: String) -> Bool { MacVault.acceptsSecret(secret) }
    public func isUnlocked(_ space: AvenSpace) -> Bool {
        guard let protection = space.protection else { return true }
        return grants[space.id] == Grant(profile: space.profileID, protection: protection)
    }
    func storageState(_ space: UUID, sealing: Bool, error: Error? = nil) {
        if sealing { sealingSpaces.insert(space) } else { sealingSpaces.remove(space) }
        if let error { failure = error.localizedDescription }
        notify()
    }
    public func lock(_ space: UUID) {
        guard grants[space] != nil || pendingSpace == space else { return }
        grants[space] = nil
        if pendingSpace == space { cancel() }
        notify()
    }
    public func lockAll() { grants.removeAll(); cancel(); notify() }
    func systemWillSleep() { authenticationSuspended = true; lockAll() }
    func systemDidWake() { authenticationSuspended = false; notify() }
    func revokeGrant(_ space: UUID) { grants[space] = nil; notify() }
    func report(_ error: Error) { failure = error.localizedDescription; notify() }
    func applicationResignedActive() {
        // Focus changes do not lock encrypted Spaces or interrupt a recovery-key dialog.
    }
    public func cancel() {
        generation = UUID(); preparation?.cancel(); preparation = nil
        context?.invalidate(); context = nil; pendingSpace = nil; failure = nil
    }
    public func unlock(_ space: AvenSpace, secret: String = "") async -> Bool {
        // The owning store must supply the shared vault operation.
        await unlock(space, secret: secret, preparing: nil)
    }
    func unlock(
        _ space: AvenSpace, secret: String, authenticationMethod: SpaceProtection? = nil,
        preparing: ((@escaping () -> LAContext?) async throws -> SpaceProtectionSettings?)?
    ) async -> Bool {
        guard !authenticationSuspended, let protection = space.protection, pendingSpace == nil,
            !sealingSpaces.contains(space.id)
        else {
            return false
        }
        let ticket = begin(space.id)
        do {
            guard let preparing else { throw SpaceCredentialError.unavailable }
            let method = authenticationMethod ?? protection.method
            if method == .deviceOwner && secret.isEmpty && !supportsDeviceAuthentication {
                throw SpaceCredentialError.systemUnavailable
            }
            let factory = authenticationFactory(space, ticket: ticket, purpose: "Unlock")
            let prepared = try await prepare { try await preparing(factory) }
            try Task.checkCancellation()
            guard generation == ticket else { return false }
            guard let prepared else { throw SpaceCredentialError.unavailable }
            grants[space.id] = Grant(profile: space.profileID, protection: prepared)
            _ = finish(ticket); notify(); return true
        } catch {
            return finish(ticket, error: error)
        }
    }
    func enroll(
        _ space: AvenSpace, protection: SpaceProtectionSettings, secret: String,
        preparing: ((@escaping () -> LAContext?) async throws -> Void)? = nil
    ) async -> Bool {
        guard !authenticationSuspended, space.protection == nil, pendingSpace == nil else { return false }
        let ticket = begin(space.id)
        do {
            guard let preparing else { throw SpaceCredentialError.unavailable }
            if protection.portablePassword {
                guard !supportsHardwareBinding, protection.method == .password, protection.storageVersion == 2 else {
                    throw SpaceCredentialError.unavailable
                }
                guard MacVault.acceptsPortablePassword(secret) else { throw SpaceCredentialError.invalidPassword }
            } else {
                guard supportsHardwareBinding else { throw SpaceCredentialError.unavailable }
                if (protection.method == .password || !secret.isEmpty), !Self.acceptsSecret(secret) {
                    throw SpaceCredentialError.invalidSecret
                }
            }
            if protection.method == .deviceOwner && !supportsDeviceAuthentication {
                throw SpaceCredentialError.systemUnavailable
            }
            let factory = authenticationFactory(space, ticket: ticket, purpose: "Protect")
            _ = try await prepare {
                try await preparing(factory); return protection
            }
            try Task.checkCancellation()
            guard generation == ticket else { return false }
            grants[space.id] = Grant(profile: space.profileID, protection: protection)
            _ = finish(ticket); return true
        } catch { return finish(ticket, error: error) }
    }
    func discardEnrollment(_ space: UUID, protection: SpaceProtectionSettings) async {
        if grants[space]?.protection == protection { lock(space) }
    }
    private func authenticationFactory(_ space: AvenSpace, ticket: UUID, purpose: String) -> () -> LAContext? {
        let create: @MainActor () -> LAContext? = { [weak self] in
            guard let self, generation == ticket, pendingSpace == space.id, preparation?.isCancelled != true else {
                return nil
            }
            let context = LAContext()
            context.localizedReason = "\(purpose) the private Space “\(space.name)”"
            self.context = context
            return context
        }
        // The SDK requests a fresh, unevaluated context only after reserving its retry attempt.
        return {
            if Thread.isMainThread { return MainActor.assumeIsolated { create() } }
            return DispatchQueue.main.sync { MainActor.assumeIsolated { create() } }
        }
    }
    private func notify() { revision &+= 1; onChange?() }
    private func prepare(_ work: @escaping () async throws -> SpaceProtectionSettings?) async throws
        -> SpaceProtectionSettings?
    {
        let ticket = generation
        let worker = Task { try await work() }; preparation = worker
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
            Task { @MainActor [weak self] in
                guard let self, generation == ticket else { return }
                cancel()
            }
        }
    }
    private func begin(_ space: UUID) -> UUID {
        generation = UUID(); pendingSpace = space; failure = nil; return generation
    }
    @discardableResult
    private func finish(_ ticket: UUID, error: Error? = nil) -> Bool {
        guard generation == ticket else { return false }
        context?.invalidate(); context = nil; preparation = nil; pendingSpace = nil
        if let error {
            let cancelled =
                error is CancellationError || (error as? CustosError)?.code == 4
                || (error as? LAError).map { [.userCancel, .appCancel, .systemCancel].contains($0.code) } == true
            failure = cancelled ? nil : error.localizedDescription
        }
        return false
    }
}
