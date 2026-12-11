import Foundation

package struct ProtectedSpaceIdentity: Equatable {
    package let space: UUID
    package let profile: UUID
    package let protection: SpaceProtectionSettings

    package init?(_ space: AvenSpace) {
        guard let protection = space.protection else { return nil }
        self.space = space.id
        profile = space.profileID
        self.protection = protection
    }
}

// Grants belong to this process and this exact enrollment, never to a UUID alone.
package struct ProtectedSpaceAccess {
    private var grants: [UUID: ProtectedSpaceIdentity] = [:]

    package init() {}

    package func isAccessible(_ space: AvenSpace) -> Bool {
        guard let identity = ProtectedSpaceIdentity(space) else { return true }
        return grants[space.id] == identity
    }

    package func isProfileAccessible(_ profile: UUID, in workspace: Workspace) -> Bool {
        guard workspace.profiles.contains(where: { $0.id == profile }) else { return false }
        return workspace.protectedSpace(forProfile: profile).map(isAccessible) ?? true
    }

    package func presentation(_ workspace: Workspace) -> Workspace {
        workspace.hidingLockedSpaces(Set(workspace.spaces.filter { !isAccessible($0) }.map(\.id)))
    }

    @discardableResult
    package mutating func grant(_ expected: ProtectedSpaceIdentity, in workspace: Workspace) -> Bool {
        guard let current = workspace.spaces.first(where: { $0.id == expected.space }),
            ProtectedSpaceIdentity(current) == expected
        else { return false }
        grants[expected.space] = expected
        return true
    }

    package mutating func lock(_ space: UUID? = nil) {
        if let space { grants[space] = nil } else { grants.removeAll() }
    }

    package mutating func prune(in workspace: Workspace) {
        grants = grants.filter { id, grant in
            workspace.spaces.first(where: { $0.id == id }).flatMap(ProtectedSpaceIdentity.init) == grant
        }
    }

    package func permitsMutation(
        from previous: Workspace, to updated: Workspace, changingProtection authorized: UUID? = nil
    ) -> Bool {
        for space in previous.spaces {
            let next = updated.spaces.first(where: { $0.id == space.id })
            if space.id != authorized && next?.protection != space.protection { return false }
            if !isAccessible(space), space.id != authorized, next != space { return false }
        }
        for space in updated.spaces where space.protection != nil {
            if !previous.spaces.contains(where: { $0.id == space.id }), space.id != authorized { return false }
        }
        let locked = previous.spaces.filter { !isAccessible($0) && $0.id != authorized }
        let spaces = Set(locked.map(\.id))
        let profiles = Set(locked.map(\.profileID))
        let tabs = Set(
            locked.flatMap { $0.tabs.map(\.id) }
                + (previous.archivedTabs ?? []).filter { profiles.contains($0.profileID) }.map(\.tab.id))
        let previousDefault = previous.preferences?.defaultLinkSpaceID
        let updatedDefault = updated.preferences?.defaultLinkSpaceID
        if previousDefault.map(spaces.contains) == true || updatedDefault.map(spaces.contains) == true {
            guard previousDefault == updatedDefault else { return false }
        }
        guard
            previous.profiles.filter({ profiles.contains($0.id) })
                == updated.profiles.filter({ profiles.contains($0.id) }),
            (previous.archivedTabs ?? []).filter({ profiles.contains($0.profileID) })
                == (updated.archivedTabs ?? []).filter({ profiles.contains($0.profileID) }),
            (previous.glances ?? []).filter({ profiles.contains($0.profileID) })
                == (updated.glances ?? []).filter({ profiles.contains($0.profileID) }),
            (previous.tabNavigation ?? [:]).filter({ tabs.contains($0.key) })
                == (updated.tabNavigation ?? [:]).filter({ tabs.contains($0.key) }),
            (previous.websiteProfiles ?? [:]).filter({ profiles.contains($0.value) })
                == (updated.websiteProfiles ?? [:]).filter({ profiles.contains($0.value) }),
            (previous.preferences?.trafficRules ?? []).filter({ spaces.contains($0.spaceID) })
                == (updated.preferences?.trafficRules ?? []).filter({ spaces.contains($0.spaceID) })
        else { return false }
        return true
    }
}
