import AvenCore
import Foundation
import LocalAuthentication

extension AvenStore {
    func storageProtection(_ method: SpaceProtection, portablePassword: Bool = false) -> SpaceProtectionSettings {
        SpaceProtectionSettings(method: method, storageVersion: 2, portablePassword: portablePassword)
    }

    func enrollStorage(
        _ space: AvenSpace, protection: SpaceProtectionSettings, secret: String,
        authentication: @escaping () -> LAContext?
    )
        async throws
    {
        guard let storage = privateStorage else { throw SpaceStorageError.unavailable }
        downloads.protectProfiles([space.profileID])
        try await storage.prepare(
            space, protection: protection, secret: secret, authentication: authentication, new: true)
        try await downloads.openProtectedProfile(space.profileID, directory: storage.profileDirectory(space.profileID))
        try storage.activate(space.profileID)
        try await storage.configureInitialDownloads(space.profileID)
    }

    func discardPrivateEnrollment(_ id: UUID, profile: UUID, protection: SpaceProtectionSettings) async {
        await discardStorage(AvenSpace(id: id, name: "Private Space", profileID: profile), protection: protection)
        await privateSpaces.discardEnrollment(id, protection: protection)
    }

    func discardStorage(_ space: AvenSpace, protection: SpaceProtectionSettings) async {
        guard let storage = privateStorage else { return }
        await downloads.closeProtectedProfile(space.profileID)
        do { try await storage.discard(space, protection: protection) } catch {
            self.error = "The cancelled private profile could not finish cleanup. Its storage remains protected."
        }
    }

    func unlockStorage(_ space: AvenSpace, secret: String, authentication: @escaping () -> LAContext?) async throws
        -> SpaceProtectionSettings
    {
        guard let original = space.protection else { throw SpaceStorageError.invalidData }
        guard let storage = privateStorage else { throw SpaceStorageError.unavailable }
        guard original.storageVersion == 2 else { throw SpaceStorageError.unavailable }
        if let opened = storage.sessions[space.profileID] {
            guard workspace.unsealedSpaces.contains(space.id),
                let currentSpace = workspace.spaces.first(where: { $0.id == space.id }),
                privateSpaces.isUnlocked(currentSpace),
                let current = currentSpace.protection
            else {
                throw SpaceStorageError.busy
            }
            let availability = try await opened.vault.availability()
            try await opened.vault.authenticate(
                secret: !secret.isEmpty || !availability.prefersDevice ? secret : nil, authentication: authentication)
            try Task.checkCancellation()
            return current
        }
        try await storage.prepare(
            space, protection: original, secret: secret, authentication: authentication, new: false)
        do {
            try Task.checkCancellation()
            guard let current = workspace.spaces.first(where: { $0.id == space.id }),
                current.profileID == space.profileID, current.protection == original
            else { throw SpaceStorageError.invalidData }
            guard let opened = storage.sessions[space.profileID] else { throw SpaceStorageError.unavailable }
            let protection = SpaceProtectionSettings(
                method: opened.identity.method,
                credentialID: original.credentialID, storageVersion: original.storageVersion,
                portablePassword: original.portablePassword)
            let updated = try storage.payload(space.profileID).restoring(
                in: workspace, verifiedMethod: protection.method)
            guard try session.updateWorkspace(updated, in: sessionWindowID, persist: { try $0.save(to: workspaceURL) })
            else {
                throw WorkspaceError.invalid
            }
            try await downloads.openProtectedProfile(
                space.profileID, directory: storage.profileDirectory(space.profileID))
            try Task.checkCancellation()
            try storage.activate(space.profileID)
            return protection
        } catch {
            sealLockedStorage()
            throw error
        }
    }

    func sealLockedStorage() {
        guard let storage = privateStorage else { return }
        for (profile, _) in storage.sessions {
            guard let space = workspace.protectedSpace(forProfile: profile), !privateSpaces.isUnlocked(space),
                privateSpaces.pendingSpace != space.id,
                storageSealingTasks[space.id] == nil, !protectionChanges.contains(space.id)
            else { continue }
            storageSealingTasks[space.id] = Task { [weak self] in
                guard let self else { return }
                privateSpaces.storageState(space.id, sealing: true)
                while true {
                    do {
                        // Persist the last model inside the mounted image before discarding its in-memory copy.
                        if workspace.unsealedSpaces.contains(space.id) {
                            try workspace.save(to: workspaceURL)
                            let hidden = try workspace.sealingSpaces([space.id])
                            releasePages(space.tabs)
                            session.updateWorkspace(hidden, in: sessionWindowID)
                        }
                        try await storage.beginLock(profile)
                        observedDownloadProfiles.remove(profile)
                        await downloads.closeProtectedProfile(profile)
                        try await storage.closeEngineProfile(profile)
                        try await storage.close(profile)
                        storageSealingTasks[space.id] = nil
                        privateSpaces.storageState(space.id, sealing: false)
                        return
                    } catch {
                        if storage.sessions[profile] == nil {
                            storageSealingTasks[space.id] = nil
                            privateSpaces.storageState(space.id, sealing: false, error: error)
                            return
                        }
                        privateSpaces.storageState(space.id, sealing: true, error: error)
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
            }
        }
    }

    func recoverPrivateStorage() {
        guard let storage = privateStorage else { return }
        do {
            for record in try storage.pendingRemovals() {
                guard let space = workspace.spaces.first(where: { $0.id == record.identity.space }),
                    space.profileID == record.identity.profile
                else { throw SpaceStorageError.unsafePath }
                if let protection = space.protection {
                    guard SpaceStorageIdentity(space, protection: protection) == record.identity else {
                        throw SpaceStorageError.unsafePath
                    }
                    try storage.rollbackRemoval(record)
                } else {
                    Task {
                        do {
                            try await downloads.releaseProtectedProfile(
                                space.profileID, directory: storage.profileDirectory(space.profileID))
                            try await storage.finishRemoval(record)
                        } catch {
                            self.error =
                                "Protection was removed, but its old encrypted storage could not finish cleanup."
                        }
                    }
                }
            }
        } catch { self.error = "An interrupted protection change could not be recovered. Its files were preserved." }
    }

    func removeStorageProtection(_ original: AvenSpace, secret: String) async -> Bool {
        guard let storage = privateStorage else { return false }
        guard original.protection?.storageVersion == 2 else { return false }
        let method: SpaceProtection
        do { method = try await storage.authenticationMethod(original) } catch {
            privateSpaces.report(error); return false
        }
        let authenticated = await privateSpaces.unlock(
            original, secret: secret, authenticationMethod: method,
            preparing: { authentication in
                try await self.unlockStorage(original, secret: secret, authentication: authentication)
            })
        guard authenticated, !Task.isCancelled, let current = workspace.spaces.first(where: { $0.id == original.id }),
            current.protection != nil, current.profileID == original.profileID,
            privateSpaces.isUnlocked(current)
        else { return false }
        var committed = false
        var publicationStarted = false
        do {
            try workspace.save(to: workspaceURL)
            releasePages(current.tabs)
            await downloads.closeProtectedProfile(current.profileID)
            try await storage.closeEngineProfile(current.profileID)
            let removal = try await storage.prepareRemoval(current.profileID)
            guard !Task.isCancelled, privateSpaces.isUnlocked(current),
                workspace.spaces.first(where: { $0.id == current.id })?.protection == current.protection
            else {
                throw CancellationError()
            }
            var updated = workspace
            guard updated.setSpaceProtection(nil, space: current.id, profile: current.profileID),
                storage.engineForget(current.profileID)
            else {
                throw SpaceStorageError.unavailable
            }
            publicationStarted = true
            guard try session.updateWorkspace(updated, in: sessionWindowID, persist: { try $0.save(to: workspaceURL) })
            else {
                throw WorkspaceError.invalid
            }
            committed = true
            privateSpaces.lock(current.id)
            try await downloads.releaseProtectedProfile(
                current.profileID, directory: storage.profileDirectory(current.profileID))
            try await storage.finishRemoval(removal)
            privateSpaceAccessDidChange()
            return true
        } catch {
            if committed {
                self.error =
                    "Protection was removed. Cleanup of its old encrypted storage will retry when Aven restarts."
                privateSpaceAccessDidChange()
                return true
            }
            if publicationStarted {
                // A failed atomic save may have published the ordinary workspace. Keep both copies until restart decides.
                privateSpaces.lock(current.id)
                self.error =
                    "The protection change could not confirm its save. Both copies were preserved; restart Aven to recover."
                return false
            }
            do {
                if let record = try storage.pendingRemovals().first(where: { $0.identity.space == current.id }) {
                    try storage.rollbackRemoval(record)
                }
                storage.register([current])
                if storage.sessions[current.profileID] == nil {
                    session.updateWorkspace(try workspace.sealingSpaces([current.id]), in: sessionWindowID)
                }
            } catch { self.error = "The protection change was interrupted. Its files were preserved for recovery." }
            privateSpaces.lock(current.id)
            self.error = self.error ?? "Could not remove Space protection. The encrypted profile was preserved."
            return false
        }
    }

}
