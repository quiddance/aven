import AvenCore
import Foundation

extension AvenStore {
    public func addPrivateSpace(
        id: UUID, name: String, method: SpaceProtection, secret: String,
        portablePassword: Bool = false, symbol: String = "circle.fill", vpn: SpaceVPNSettings = SpaceVPNSettings()
    ) async -> Bool {
        let owner = engineOwner
        let name = BrowserEditorInput.name(name)
        guard !Task.isCancelled, !isPrivate, owner.canProtectWorkspace, !name.isEmpty, SpaceSymbols.accepts(symbol),
            !owner.protectionChanges.contains(id), !owner.workspace.spaces.contains(where: { $0.id == id })
        else { return false }
        owner.protectionChanges.insert(id)
        defer { owner.protectionChanges.remove(id); owner.sealLockedStorage() }
        let profile = AvenProfile(name: name + " (Private)")
        let space = AvenSpace(id: id, name: name, symbol: symbol, profileID: profile.id)
        let protection = owner.storageProtection(method, portablePassword: portablePassword)
        guard
            await owner.privateSpaces.enroll(
                space, protection: protection, secret: secret,
                preparing: { authentication in
                    try await owner.enrollStorage(
                        space, protection: protection, secret: secret, authentication: authentication)
                })
        else {
            let failure = owner.privateSpaces.failure
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            if let failure { self.error = failure }
            return false
        }
        guard !Task.isCancelled, owner.canProtectWorkspace,
            !owner.workspace.spaces.contains(where: { $0.id == id })
        else {
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            return false
        }
        var updated = workspace
        updated.profiles.append(profile)
        updated.spaces.append(space)
        updated.selectedSpaceID = id
        guard
            updated.setSpaceProtection(
                method, space: id, profile: profile.id, credentialID: protection.credentialID,
                storageVersion: protection.storageVersion, portablePassword: protection.portablePassword)
        else {
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            return false
        }
        if protection.storageVersion != nil { updated.unsealedSpaces.insert(id) }
        do {
            try owner.spaceVPN.prepareSpace(id, settings: vpn)
            guard
                try owner.session.updateWorkspace(
                    updated, in: sessionWindowID, persist: { try $0.save(to: owner.workspaceURL) })
            else { throw WorkspaceError.invalid }
        } catch {
            owner.spaceVPN.discardPreparedSpace(id)
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            self.error = "Could not create the private Space: \(error.localizedDescription)"
            return false
        }
        owner.privateSpaceAccessDidChange()
        return true
    }

    public func unlockSpace(_ id: UUID, secret: String = "") async -> Bool {
        guard let original = workspace.spaces.first(where: { $0.id == id }), workspace.selectedSpaceID == id else {
            return false
        }
        let owner = engineOwner
        let method: SpaceProtection
        do { method = try await privateSpaceAuthenticationMethod(id) } catch {
            privateSpaces.report(error); return false
        }
        let unlocked = await privateSpaces.unlock(
            original, secret: secret, authenticationMethod: method,
            preparing: { authentication in
                try await owner.unlockStorage(original, secret: secret, authentication: authentication)
            })
        guard unlocked, !Task.isCancelled,
            let current = workspace.spaces.first(where: { $0.id == id }), current.profileID == original.profileID,
            privateSpaces.isUnlocked(current), workspace.selectedSpaceID == id
        else { owner.sealLockedStorage(); return false }
        if let protection = current.protection {
            for index in pendingProtectedNavigation.indices
            where pendingProtectedNavigation[index].space == id
                && pendingProtectedNavigation[index].protection == original.protection
            {
                pendingProtectedNavigation[index].protection = protection
            }
        }
        privateSpaceAccessDidChange()
        resumeProtectedNavigation()
        selectedPage?.focus()
        return true
    }

    public func protectSpace(_ id: UUID, method: SpaceProtection, secret: String, portablePassword: Bool = false) async
        -> Bool
    {
        let owner = engineOwner
        guard !owner.protectionChanges.contains(id) else { return false }
        owner.protectionChanges.insert(id)
        defer { owner.protectionChanges.remove(id); owner.sealLockedStorage() }
        guard owner.canProtectWorkspace, let original = owner.workspace.spaces.first(where: { $0.id == id }),
            original.protection == nil
        else { return false }
        let profile = AvenProfile(name: original.name + " (Private)")
        let reopen = !original.tabs.isEmpty
        if reopen {
            let approved = await withCheckedContinuation { continuation in
                owner.confirmClose(currentPages: { store in original.tabs.compactMap { store.pages[$0.id] } }) {
                    continuation.resume(returning: $0)
                }
            }
            guard approved, !Task.isCancelled else { return false }
        }
        let approvedPages = original.tabs.compactMap { owner.pages[$0.id] }.map(ObjectIdentifier.init)
        guard let before = owner.workspace.spaces.first(where: { $0.id == id }), before.protection == nil,
            before.profileID == original.profileID, before.hasSameTabs(as: original), !Task.isCancelled
        else { return false }
        let protection = owner.storageProtection(method, portablePassword: portablePassword)
        var enrollment = original
        enrollment.profileID = profile.id
        guard
            await owner.privateSpaces.enroll(
                enrollment, protection: protection, secret: secret,
                preparing: { authentication in
                    try await owner.enrollStorage(
                        enrollment, protection: protection, secret: secret, authentication: authentication)
                })
        else {
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            return false
        }
        guard !Task.isCancelled else {
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            return false
        }
        guard let current = owner.workspace.spaces.first(where: { $0.id == id }), current.protection == nil,
            current.profileID == original.profileID, current.hasSameTabs(as: original),
            owner.privateWindowProfileID != profile.id, !owner.profilesImporting.contains(profile.id),
            (!reopen || current.tabs.compactMap { owner.pages[$0.id] }.map(ObjectIdentifier.init) == approvedPages)
        else {
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            error = "The Space changed while protection was being configured. Please try again."
            return false
        }
        var updated = owner.workspace
        updated.profiles.append(profile)
        guard let replacements = updated.prepareProtectedSpace(id, profile: profile.id, protection: protection) else {
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            error = "The dedicated profile could not be assigned. Please try again."
            return false
        }
        if protection.storageVersion != nil { updated.unsealedSpaces.insert(id) }
        do {
            guard
                try owner.session.updateWorkspace(
                    updated, in: owner.sessionWindowID, replacingOutsideTabs: replacements,
                    persist: {
                        try $0.save(to: owner.workspaceURL)
                    })
            else { throw WorkspaceError.invalid }
        } catch {
            await owner.discardPrivateEnrollment(id, profile: profile.id, protection: protection)
            self.error = "Could not save Space protection: \(error.localizedDescription)"
            return false
        }
        if reopen { owner.releasePages(current.tabs) }
        owner.privateSpaceAccessDidChange()
        selectSpace(id)
        owner.persist()
        return true
    }

    public func removeSpaceProtection(_ id: UUID, secret: String = "") async -> Bool {
        let owner = engineOwner
        guard !owner.protectionChanges.contains(id) else { return false }
        owner.protectionChanges.insert(id)
        defer { owner.protectionChanges.remove(id); owner.sealLockedStorage() }
        guard owner.canProtectWorkspace, let original = owner.workspace.spaces.first(where: { $0.id == id }),
            original.protection != nil
        else { return false }
        return await owner.removeStorageProtection(original, secret: secret)
    }
}
