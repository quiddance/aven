import Foundation

package struct ProtectedSpacePayload: Codable, Sendable {
    package let space: AvenSpace
    package let profile: AvenProfile
    package let archive: [ArchivedTab]
    package let glances: [GlanceRecord]
    package let navigation: [UUID: TabNavigation]
    package let trafficRules: [TrafficRule]

    package init(workspace: Workspace, space id: UUID) throws {
        let workspace = workspace.excludingLocalFolios()
        guard let space = workspace.spaces.first(where: { $0.id == id }),
            (1...2).contains(space.protection?.storageVersion ?? 0), workspace.unsealedSpaces.contains(id),
            let profile = workspace.profiles.first(where: { $0.id == space.profileID })
        else { throw WorkspaceError.invalid }
        try workspace.validate()
        self.space = space
        self.profile = profile
        archive = (workspace.archivedTabs ?? []).filter { $0.profileID == profile.id }
        glances = (workspace.glances ?? []).filter { $0.profileID == profile.id }
        let tabs = Set(space.tabs.map(\.id) + archive.map(\.tab.id))
        navigation = (workspace.tabNavigation ?? [:]).filter { tabs.contains($0.key) }
        trafficRules = (workspace.preferences?.trafficRules ?? []).filter { $0.spaceID == id }
    }

    // The caller supplies a method only after the shared vault has proved the credential.
    // Enrollment/profile/Space identities and storage format must still match exactly.
    package func restoring(in workspace: Workspace, verifiedMethod: SpaceProtection? = nil) throws -> Workspace {
        let tabIDs = Set(space.tabs.map(\.id) + archive.map(\.tab.id))
        guard let index = workspace.spaces.firstIndex(where: { $0.id == space.id }),
            workspace.spaces[index].profileID == profile.id, space.profileID == profile.id,
            space.protection?.portablePassword != true || verifiedMethod == nil || verifiedMethod == .password,
            workspace.spaces[index].protection == space.protection
                || (verifiedMethod != nil && space.protection?.storageVersion == 2
                    && workspace.spaces[index].protection?.storageVersion == 2
                    && workspace.spaces[index].protection?.portablePassword == space.protection?.portablePassword
                    && workspace.spaces[index].protection?.credentialID == space.protection?.credentialID),
            (1...2).contains(space.protection?.storageVersion ?? 0),
            let profileIndex = workspace.profiles.firstIndex(where: { $0.id == profile.id }),
            archive.allSatisfy({ $0.profileID == profile.id && $0.spaceID == space.id }),
            Set(navigation.keys).isSubset(of: tabIDs),
            glances.allSatisfy({ $0.profileID == profile.id }), trafficRules.allSatisfy({ $0.spaceID == space.id })
        else { throw WorkspaceError.invalid }
        var result = workspace
        result.spaces[index] = space
        if let verifiedMethod, let protection = space.protection {
            result.spaces[index].protection = SpaceProtectionSettings(
                method: verifiedMethod, credentialID: protection.credentialID,
                storageVersion: protection.storageVersion, portablePassword: protection.portablePassword
            )
        }
        result.profiles[profileIndex] = profile
        result.profiles[profileIndex].preferences?.migrateExtensionPins(to: [space.id])
        result.unsealedSpaces.insert(space.id)
        result.archivedTabs = (result.archivedTabs ?? []).filter { $0.profileID != profile.id } + archive
        result.glances = (result.glances ?? []).filter { $0.profileID != profile.id } + glances
        result.tabNavigation = (result.tabNavigation ?? [:]).merging(navigation) { _, stored in stored }
        if !trafficRules.isEmpty {
            var preferences = result.preferences ?? BrowserPreferences()
            preferences.trafficRules.removeAll { $0.spaceID == space.id }
            preferences.trafficRules += trafficRules
            result.preferences = preferences
        }
        result.migrateSmartFeatures()
        try result.validate()
        return result
    }
}

extension Workspace {
    package func sealingSpaces(_ ids: Set<UUID>) throws -> Workspace {
        var result = self
        let encrypted = spaces.filter { ids.contains($0.id) && (1...2).contains($0.protection?.storageVersion ?? 0) }
        let profiles = Set(encrypted.map(\.profileID))
        let tabs = Set(
            encrypted.flatMap { $0.tabs.map(\.id) }
                + (archivedTabs ?? []).filter { profiles.contains($0.profileID) }.map(\.tab.id))
        for space in encrypted {
            guard let index = result.spaces.firstIndex(where: { $0.id == space.id }),
                let profile = result.profiles.firstIndex(where: { $0.id == space.profileID })
            else { throw WorkspaceError.invalid }
            var placeholder = AvenSpace(
                id: space.id, name: "Private Space", symbol: "lock.fill", profileID: space.profileID)
            placeholder.protection = space.protection
            placeholder.dynamicEssentials = nil
            result.spaces[index] = placeholder
            result.profiles[profile].name = "Private Profile"
            result.profiles[profile].icon = nil
            result.profiles[profile].preferences = nil
            result.unsealedSpaces.remove(space.id)
        }
        result.archivedTabs?.removeAll { profiles.contains($0.profileID) }
        result.glances?.removeAll { profiles.contains($0.profileID) }
        result.tabNavigation = result.tabNavigation?.filter { !tabs.contains($0.key) }
        result.preferences?.trafficRules.removeAll { ids.contains($0.spaceID) }
        try result.validate()
        return result
    }

    package func validateSealedSpaces() throws {
        let sealed = spaces.filter { $0.protection?.storageVersion != nil && !unsealedSpaces.contains($0.id) }
        let ids = Set(sealed.map(\.id)), profileIDs = Set(sealed.map(\.profileID))
        guard
            sealed.allSatisfy({
                $0.name == "Private Space" && $0.symbol == "lock.fill"
                    && $0.tabs.isEmpty && $0.folders.isEmpty && $0.splits.isEmpty && $0.selectedTabID == nil
                    && $0.theme == nil && $0.themeColor == nil && $0.pinnedOrder == nil && $0.dynamicEssentials == nil
            }),
            profiles.filter({ profileIDs.contains($0.id) }).allSatisfy({
                $0.name == "Private Profile" && $0.icon == nil && $0.preferences == nil
            }), !(archivedTabs ?? []).contains(where: { profileIDs.contains($0.profileID) }),
            !(glances ?? []).contains(where: { profileIDs.contains($0.profileID) }),
            !(preferences?.trafficRules ?? []).contains(where: { ids.contains($0.spaceID) })
        else { throw WorkspaceError.invalid }
    }
}
