import AvenCore
import CustosMac
import Foundation
import LocalAuthentication

public typealias PrivateSpaceAvailability = CustosMac.VaultAvailability

extension AvenStore {
    public func chooseSpaceRecoveryKey() async -> URL? { await RecoveryKeyFile.select() }

    public func privateSpaceAuthenticationMethod(_ id: UUID) async throws -> SpaceProtection {
        guard let space = workspace.spaces.first(where: { $0.id == id }),
            let storage = engineOwner.privateStorage
        else { throw SpaceStorageError.unavailable }
        return try await storage.authenticationMethod(space)
    }

    public func privateSpaceAvailability(_ id: UUID) async throws -> PrivateSpaceAvailability {
        guard let space = workspace.spaces.first(where: { $0.id == id }), let storage = engineOwner.privateStorage
        else {
            throw SpaceStorageError.unavailable
        }
        return try await storage.availability(space)
    }

    public func changeSpaceProtection(
        _ id: UUID, currentSecret: String, method: SpaceProtection,
        newSecret: String
    ) async -> Bool {
        await updateSpaceProtection(id, currentSecret: currentSecret, method: method, newSecret: newSecret, kitURL: nil)
    }

    public func recoverSpaceProtection(_ id: UUID, key: URL, newSecret: String) async -> Bool {
        await updateSpaceProtection(id, currentSecret: "", method: .password, newSecret: newSecret, kitURL: key)
    }

    private func updateSpaceProtection(
        _ id: UUID, currentSecret: String, method: SpaceProtection,
        newSecret: String, kitURL: URL?
    ) async -> Bool {
        let owner = engineOwner
        guard !owner.protectionChanges.contains(id), owner.canProtectWorkspace,
            let original = owner.workspace.spaces.first(where: { $0.id == id }),
            original.protection?.storageVersion == 2, let storage = owner.privateStorage
        else { return false }
        if original.protection?.portablePassword == true {
            guard method == .password, PrivateSpaces.acceptsPassword(newSecret, portable: true) else {
                privateSpaces.report(SpaceCredentialError.invalidPassword)
                return false
            }
        } else if !((method != .password && newSecret.isEmpty) || PrivateSpaces.acceptsSecret(newSecret)) {
            privateSpaces.report(SpaceCredentialError.invalidSecret); return false
        }
        owner.protectionChanges.insert(id)
        defer { owner.protectionChanges.remove(id); owner.sealLockedStorage() }
        do {
            let currentMethod = kitURL == nil ? try await storage.authenticationMethod(original) : .password
            let authMethod: SpaceProtection =
                kitURL == nil && (currentMethod == .deviceOwner || method == .deviceOwner)
                ? .deviceOwner : .password
            let accepted = await owner.privateSpaces.unlock(
                original, secret: currentSecret,
                authenticationMethod: authMethod,
                preparing: { authentication in
                    if kitURL == nil {
                        _ = try await owner.unlockStorage(
                            original, secret: currentSecret, authentication: authentication)
                    } else if storage.sessions[original.profileID] != nil {
                        throw SpaceStorageError.busy
                    }
                    var kit = try kitURL.map { try RecoveryKeyFile.read($0) }
                    defer { if kit != nil { kit!.resetBytes(in: 0..<kit!.count) } }
                    // Keep the last complete organization in the encrypted payload before closing pages.
                    if owner.workspace.unsealedSpaces.contains(id) {
                        try owner.workspace.save(to: owner.workspaceURL)
                        let hidden = try owner.workspace.sealingSpaces([id])
                        owner.privateSpaces.revokeGrant(id)
                        owner.releasePages(owner.workspace.spaces.first(where: { $0.id == id })?.tabs ?? [])
                        owner.session.updateWorkspace(hidden, in: owner.sessionWindowID)
                    }
                    await owner.downloads.closeProtectedProfile(original.profileID)
                    try await storage.closeEngineProfile(original.profileID)
                    try await storage.close(original.profileID)
                    try Task.checkCancellation()
                    // Credential changes and the following unlock share the vault's single SDK owner.
                    do {
                        let vault = try storage.vault(original)
                        if let kit {
                            try await vault.recover(kit: kit, replacement: newSecret)
                        } else {
                            try await vault.changeAuthentication(
                                current: !currentSecret.isEmpty || currentMethod == .password ? currentSecret : nil,
                                replacement: method == .password ? newSecret : nil,
                                passwordFallback: method == .deviceOwner && !newSecret.isEmpty ? newSecret : nil,
                                authentication: authentication)
                        }
                    }
                    try Task.checkCancellation()
                    guard let hidden = owner.workspace.spaces.first(where: { $0.id == id }) else {
                        throw WorkspaceError.invalid
                    }
                    return try await owner.unlockStorage(hidden, secret: newSecret, authentication: authentication)
                })
            if accepted { owner.privateSpaceAccessDidChange(); owner.selectedPage?.focus() }
            return accepted
        } catch { owner.privateSpaces.report(error); return false }
    }
}
