import AvenBridge
import AvenCore
import CustosMac
import Darwin
import Foundation
import LocalAuthentication

// The browser owns profile routing and consumer drain; custos owns the vault.
typealias SpaceStorageError = CustosMac.VaultError
typealias SpaceStorageMount = CustosMac.VaultMount

struct SpaceStorageIdentity: Codable, Equatable, Sendable {
    let space: UUID
    let profile: UUID
    let enrollment: UUID
    let method: SpaceProtection
    let portablePassword: Bool?
    init(_ space: AvenSpace, protection: SpaceProtectionSettings) {
        self.space = space.id; profile = space.profileID
        enrollment = protection.credentialID; method = protection.method
        portablePassword = protection.portablePassword ? true : nil
    }
}

@MainActor
final class SpaceStorage {
    struct Session {
        let identity: SpaceStorageIdentity
        let vault: MacVault
        let mount: VaultMount
    }
    private let engine: AVEngine
    let workspace: URL
    private let root: URL
    private let helper: URL
    private let cacheRoot: URL?
    private(set) var sessions = [UUID: Session]()
    private var opening = Set<UUID>()
    // Keep normal-seal proof across unlocks; the SDK clears its root key when sealing.
    private var vaults = [UUID: (identity: SpaceStorageIdentity, vault: MacVault)]()
    private var retainingVaults = true
    var isOpening: Bool { !opening.isEmpty }
    var recoveryKeySaver: ((Data, UUID) async throws -> Data)?

    init?(engine: AVEngine, workspace: URL) {
        guard engine.supportsEncryptedProfileStorage == true, let root = engine.profileStorageRoot ?? nil,
            let executable = Bundle.main.executableURL
        else { return nil }
        self.engine = engine; self.workspace = workspace
        self.root = root.resolvingSymlinksInPath()
        cacheRoot = engine.profileCacheStorageRoot ?? nil
        helper = executable.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Helpers/CustosGuardian").resolvingSymlinksInPath()
    }
    var directory: URL { workspace.deletingLastPathComponent().appendingPathComponent("PrivateSpaces") }
    func vaultDirectory(_ identity: SpaceStorageIdentity) -> URL {
        directory.appendingPathComponent(identity.enrollment.uuidString + ".vault")
    }
    func profileDirectory(_ profile: UUID) -> URL { root.appendingPathComponent("Profile " + profile.uuidString) }
    func register(_ spaces: [AvenSpace]) {
        engine.registerEncryptedProfiles?(spaces.filter { $0.protection != nil }.map { $0.profileID.uuidString })
    }
    func prepare(
        _ space: AvenSpace, protection: SpaceProtectionSettings, secret: String,
        authentication: @escaping () -> LAContext?, new: Bool
    ) async throws {
        guard protection.storageVersion == 2 else { throw SpaceStorageError.unavailable }
        let identity = SpaceStorageIdentity(space, protection: protection)
        guard sessions[identity.profile] == nil, opening.insert(identity.profile).inserted else {
            throw SpaceStorageError.busy
        }
        defer {
            opening.remove(identity.profile)
            if !retainingVaults, sessions[identity.profile] == nil { vaults[identity.profile] = nil }
        }
        engine.registerEncryptedProfiles?([identity.profile.uuidString])
        try await closeEngineProfile(identity.profile)
        try Task.checkCancellation()
        let vault = try managedVault(identity)
        var method = protection.method
        var password: String? = method == .password ? secret : nil
        do {
            if !new {
                let availability = try await vault.availability()
                method = availability.deviceMode ? .deviceOwner : .password
                password = !secret.isEmpty || !availability.prefersDevice ? secret : nil
            }
            if new {
                var kit = try await vault.prepare(
                    secret: password, passwordFallback: method == .deviceOwner && !secret.isEmpty ? secret : nil,
                    authentication: authentication)
                defer { kit.resetBytes(in: 0..<kit.count) }
                var saved: Data
                if let recoveryKeySaver {
                    saved = try await recoveryKeySaver(kit, identity.enrollment)
                } else {
                    saved = try await RecoveryKeyFile.choose(
                        kit, vault: identity.enrollment,
                        excluding: [workspace.deletingLastPathComponent(), root] + (cacheRoot.map { [$0] } ?? []))
                }
                defer { saved.resetBytes(in: 0..<saved.count) }
                try Task.checkCancellation()
                try await vault.create(savedRecovery: saved)
            }
            let mount = try await vault.unlock(secret: password, authentication: authentication)
            try Task.checkCancellation()
            SpaceStorageFiles.register(mount, profile: identity.profile, workspace: workspace)
            let verified = SpaceProtectionSettings(
                method: method, credentialID: protection.credentialID, storageVersion: protection.storageVersion,
                portablePassword: protection.portablePassword)
            sessions[identity.profile] = Session(
                identity: SpaceStorageIdentity(space, protection: verified), vault: vault, mount: mount)
        } catch {
            // No grant is published if creation, recovery or mounting is uncertain.
            try? await vault.sealIfOpen()
            throw error
        }
    }
    func vault(_ space: AvenSpace) throws -> MacVault {
        guard let protection = space.protection, protection.storageVersion == 2 else {
            throw SpaceStorageError.unavailable
        }
        return try managedVault(SpaceStorageIdentity(space, protection: protection))
    }
    private func managedVault(_ identity: SpaceStorageIdentity) throws -> MacVault {
        guard retainingVaults else { throw SpaceStorageError.unavailable }
        if let existing = vaults[identity.profile] {
            guard existing.identity.space == identity.space, existing.identity.enrollment == identity.enrollment,
                existing.identity.portablePassword == identity.portablePassword
            else {
                throw SpaceStorageError.unsafePath
            }
            return existing.vault
        }
        let vault = MacVault(
            id: identity.enrollment, storage: vaultDirectory(identity),
            mount: profileDirectory(identity.profile), guardian: helper,
            portablePassword: identity.portablePassword == true)
        vaults[identity.profile] = (identity, vault)
        return vault
    }
    func authenticationMethod(_ space: AvenSpace) async throws -> SpaceProtection {
        try await availability(space).prefersDevice ? .deviceOwner : .password
    }
    func availability(_ space: AvenSpace) async throws -> VaultAvailability {
        try await vault(space).availability()
    }
    func payload(_ profile: UUID) throws -> ProtectedSpacePayload {
        guard let session = sessions[profile] else { throw SpaceStorageError.unavailable }
        return try SpaceStorageFiles.payload(session.mount)
    }
    func activate(_ profile: UUID) throws {
        guard let session = sessions[profile],
            engine.openEncryptedProfile?(profile.uuidString, filesystem: session.mount.filesystem) == true
        else { throw SpaceStorageError.unavailable }
    }
    func configureInitialDownloads(_ profile: UUID) async throws {
        let downloads = profileDirectory(profile).appendingPathComponent("Downloads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: downloads.path) {
            try FileManager.default.createDirectory(
                at: downloads, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        }
        var info = stat()
        guard downloads.resolvingSymlinksInPath().path == downloads.path,
            lstat(downloads.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR
        else { throw SpaceStorageError.unsafePath }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            engine.profileSettings(profile.uuidString, changes: ["downloadPath": downloads.path]) { values, failure in
                if failure == nil, values != nil {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: SpaceStorageError.unavailable)
                }
            }
        }
    }
    func closeEngineProfile(_ profile: UUID) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            guard
                engine.sealEncryptedProfile?(
                    profile.uuidString,
                    completion: { failure in
                        if failure == nil {
                            continuation.resume()
                        } else {
                            continuation.resume(throwing: SpaceStorageError.busy)
                        }
                    }) != nil
            else { continuation.resume(throwing: SpaceStorageError.unavailable); return }
        }
    }
    func beginLock(_ profile: UUID) async throws {
        guard let session = sessions[profile] else { return }
        try await session.vault.beginLock()
    }
    func close(_ profile: UUID) async throws {
        guard let session = sessions[profile] else { return }
        do {
            try await session.vault.beginLock()
            try await session.vault.finishLock()
        } catch {
            if (try? await session.vault.storageIsSealed()) == true { unregister(profile, session: session) }
            throw error
        }
        unregister(profile, session: session)
    }
    private func unregister(_ profile: UUID, session: Session) {
        SpaceStorageFiles.unregister(profile, workspace: workspace, ticket: session.mount.ticket)
        sessions[profile] = nil
        if !retainingVaults { vaults[profile] = nil }
    }
    func discard(_ space: AvenSpace, protection: SpaceProtectionSettings) async throws {
        try await closeEngineProfile(space.profileID)
        try await close(space.profileID)
        _ = engineForget(space.profileID)
        // Unpublished/uncertain enrollments are retained, never removed by a path guess.
    }
    func engineForget(_ profile: UUID) -> Bool {
        guard sessions[profile] == nil, !opening.contains(profile),
            engine.forgetEncryptedProfile?(profile.uuidString) == true
        else { return false }
        vaults[profile] = nil
        return true
    }
    func shutdown() {
        retainingVaults = false
        vaults = vaults.filter { sessions[$0.key] != nil || opening.contains($0.key) }
    }
}
