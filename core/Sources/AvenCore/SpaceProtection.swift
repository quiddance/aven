import Foundation

public enum SpaceProtection: String, Codable, Hashable, Sendable {
    case deviceOwner, password
}

public struct SpaceProtectionSettings: Codable, Hashable, Sendable {
    public let method: SpaceProtection
    public let credentialID: UUID
    public let storageVersion: Int?
    public let portablePassword: Bool
    public init(method: SpaceProtection, credentialID: UUID = UUID()) {
        self.init(method: method, credentialID: credentialID, storageVersion: nil)
    }
    public init(
        method: SpaceProtection, credentialID: UUID = UUID(), storageVersion: Int?, portablePassword: Bool = false
    ) {
        self.method = method
        self.credentialID = credentialID
        self.storageVersion = storageVersion
        self.portablePassword = portablePassword
    }

    // Old decoders reject an unknown method. An optional flag would disappear on a downgrade and save.
    private enum CodingKeys: CodingKey { case method, credentialID, storageVersion }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let route = try values.decode(String.self, forKey: .method)
        let portable = route == "portablePassword"
        let version = try values.decodeIfPresent(Int.self, forKey: .storageVersion)
        guard let method = portable ? SpaceProtection.password : SpaceProtection(rawValue: route),
            !portable || version == 2
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .method, in: values, debugDescription: "Unsupported protection method")
        }
        self.init(
            method: method, credentialID: try values.decode(UUID.self, forKey: .credentialID),
            storageVersion: version, portablePassword: portable)
    }

    public func encode(to encoder: Encoder) throws {
        guard !portablePassword || (method == .password && storageVersion == 2) else { throw WorkspaceError.invalid }
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(portablePassword ? "portablePassword" : method.rawValue, forKey: .method)
        try values.encode(credentialID, forKey: .credentialID)
        try values.encodeIfPresent(storageVersion, forKey: .storageVersion)
    }
}

extension Workspace {
    package mutating func prepareProtectedSpace(_ id: UUID, profile: UUID, protection: SpaceProtectionSettings) -> [(
        previous: UUID, next: UUID
    )]? {
        guard !protection.portablePassword || (protection.method == .password && protection.storageVersion == 2),
            let index = spaceIndex(id), spaces[index].protection == nil, profileCanProtectSpace(profile, space: id)
        else { return nil }
        var replacements: [(UUID, UUID)] = []
        let reopen = spaces[index].profileID != profile || spaces[index].tabs.contains { $0.profileID != nil }
        if spaces[index].profileID != profile {
            migrateSmartFeatures()
            detachSmartFolders(inSpace: index)
        }
        spaces[index].profileID = profile
        if reopen {
            let order = spaces[index].pinnedOrder
            let nested = spaces[index].nestedOrder
            spaces[index].pinnedOrder = nil
            spaces[index].nestedOrder = nil
            for tab in spaces[index].tabs.indices {
                let previous = spaces[index].tabs[tab].id
                let next = UUID()
                spaces[index].tabs[tab].id = next
                spaces[index].tabs[tab].profileID = nil
                spaces[index].tabs[tab].resetSharedEssentialForProfile()
                spaces[index].replaceSplitTab(previous, with: next)
                if spaces[index].selectedTabID == previous { spaces[index].selectedTabID = next }
                tabNavigation?.removeValue(forKey: previous)
                replacements.append((previous, next))
            }
            let tabIDs = Dictionary(uniqueKeysWithValues: replacements)
            func remap(_ item: AvenSpace.PinnedItem) -> AvenSpace.PinnedItem {
                if case .tab(let id) = item { return .tab(tabIDs[id] ?? id) }
                return item
            }
            spaces[index].pinnedOrder = order?.map(remap)
            spaces[index].nestedOrder = nested?.map(remap)
        }
        guard
            setSpaceProtection(
                protection.method, space: id, profile: profile, credentialID: protection.credentialID,
                storageVersion: protection.storageVersion, portablePassword: protection.portablePassword)
        else { return nil }
        return replacements
    }

    package func navigationProfile(_ profile: UUID?, inSpace index: Int) -> UUID? {
        guard spaces[index].protection == nil, let profile, protectedSpace(forProfile: profile) == nil else {
            return nil
        }
        return profile
    }

    package func canUseProfile(_ profile: UUID, inSpace id: UUID) -> Bool {
        guard let space = spaces.first(where: { $0.id == id }), profiles.contains(where: { $0.id == profile }) else {
            return false
        }
        if space.protection != nil { return space.profileID == profile }
        return protectedSpace(forProfile: profile) == nil
    }
    package func hidingLockedSpaces(_ locked: Set<UUID>) -> Workspace {
        guard !locked.isEmpty else { return self }
        var result = self
        let profiles = Set(spaces.filter { locked.contains($0.id) }.map(\.profileID))
        let tabs = Set(
            spaces.filter { locked.contains($0.id) }.flatMap { $0.tabs.map(\.id) }
                + (archivedTabs ?? []).filter { profiles.contains($0.profileID) }.map(\.tab.id))
        for index in result.spaces.indices where locked.contains(result.spaces[index].id) {
            result.spaces[index].dynamicEssentials = nil
            result.spaces[index].tabs = []
            result.spaces[index].folders = []
            result.spaces[index].splits = []
            result.spaces[index].selectedTabID = nil
        }
        for index in result.profiles.indices where profiles.contains(result.profiles[index].id) {
            result.profiles[index].name = "Private Profile"
            result.profiles[index].icon = nil
            result.profiles[index].preferences = nil
        }
        result.archivedTabs = result.archivedTabs?.filter { !profiles.contains($0.profileID) }
        result.glances = result.glances?.filter { !profiles.contains($0.profileID) }
        result.tabNavigation = result.tabNavigation?.filter { !tabs.contains($0.key) }
        result.preferences?.trafficRules.removeAll { locked.contains($0.spaceID) }
        if result.preferences?.defaultLinkSpaceID.map(locked.contains) == true {
            result.preferences?.defaultLinkSpaceID = nil
        }
        return result
    }

    public func protectedSpace(forProfile profile: UUID) -> AvenSpace? {
        spaces.first { $0.protection != nil && $0.profileID == profile }
    }

    public func profilesAvailable(toSpace id: UUID) -> [AvenProfile] {
        guard let space = spaces.first(where: { $0.id == id }) else { return [] }
        if space.protection != nil { return profiles.filter { $0.id == space.profileID } }
        return profiles.filter { protectedSpace(forProfile: $0.id) == nil }
    }

    public func profileCanProtectSpace(_ profile: UUID, space id: UUID) -> Bool {
        guard profiles.contains(where: { $0.id == profile }), spaceIndex(id) != nil else { return false }
        return !spaces.contains { space in
            space.id != id && (space.profileID == profile || space.tabs.contains { $0.profileID == profile })
        } && !(websiteProfiles ?? [:]).values.contains(profile)
            && !(archivedTabs ?? []).contains { $0.profileID == profile && $0.spaceID != id }
    }

    package mutating func setSpaceProtection(
        _ protection: SpaceProtection?, space id: UUID, profile: UUID, credentialID: UUID = UUID(),
        storageVersion: Int? = nil, portablePassword: Bool = false
    ) -> Bool {
        guard let index = spaceIndex(id), spaces[index].profileID == profile,
            !portablePassword || (protection == .password && storageVersion == 2),
            protection == nil || profileCanProtectSpace(profile, space: id),
            spaces[index].tabs.allSatisfy({ $0.profileID == nil || $0.profileID == profile })
        else { return false }
        if protection != nil {
            for tab in spaces[index].tabs.indices
            where spaces[index].tabs[tab].essentialLink != nil
                || spaces[index].tabs[tab].localEssentialSlot != nil
            {
                spaces[index].tabs[tab].essentialLink = nil
                spaces[index].tabs[tab].localEssentialSlot = nil
            }
        }
        spaces[index].protection = protection.map {
            SpaceProtectionSettings(
                method: $0, credentialID: credentialID, storageVersion: storageVersion,
                portablePassword: portablePassword)
        }
        if storageVersion == nil { unsealedSpaces.remove(id) }
        version =
            spaces.contains { $0.protection?.storageVersion != nil }
            ? 3 : spaces.contains { $0.protection != nil } ? 2 : 1
        return true
    }

    package func validateProtectedProfiles() throws {
        let protected = spaces.filter { $0.protection != nil }
        guard Set(protected.map(\.profileID)).count == protected.count,
            Set(protected.compactMap { $0.protection?.credentialID }).count == protected.count,
            protected.allSatisfy({ space in
                (space.protection?.storageVersion == nil || space.protection?.storageVersion == 1
                    || space.protection?.storageVersion == 2)
                    && (space.protection?.storageVersion == nil || version == 3)
                    && (space.protection?.portablePassword != true
                        || (space.protection?.storageVersion == 2 && space.protection?.method == .password))
                    && profileCanProtectSpace(space.profileID, space: space.id)
                    && space.tabs.allSatisfy { $0.profileID == nil || $0.profileID == space.profileID }
            })
        else { throw WorkspaceError.invalid }
        let encrypted = Set(protected.filter { $0.protection?.storageVersion != nil }.map(\.id))
        guard unsealedSpaces.isSubset(of: encrypted) else { throw WorkspaceError.invalid }
        try validateSealedSpaces()
        for archive in archivedTabs ?? [] {
            if let owner = protectedSpace(forProfile: archive.profileID) {
                guard archive.spaceID == owner.id,
                    archive.tab.profileID == nil || archive.tab.profileID == owner.profileID
                else { throw WorkspaceError.invalid }
            }
            if let binding = archive.tab.profileID, let owner = protectedSpace(forProfile: binding) {
                guard archive.profileID == binding, archive.spaceID == owner.id else { throw WorkspaceError.invalid }
            }
        }
    }
}
