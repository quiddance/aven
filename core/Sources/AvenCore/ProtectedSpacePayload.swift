import Foundation

package struct ProtectedSpacePayload: Codable, Equatable, Sendable {
    package let space: AvenSpace
    package let profile: AvenProfile
    package let archive: [ArchivedTab]
    package let glances: [GlanceRecord]
    package let navigation: [UUID: TabNavigation]
    package let trafficRules: [TrafficRule]
    // Only this Space's positions go into its encrypted payload. Older payloads have no order information.
    package struct RulePosition: Codable, Equatable, Sendable {
        let ordinaryBefore: Int
        let privateBefore: Int
    }
    package private(set) var trafficPositions: [RulePosition]?
    // Remember the public predecessors by identity inside this payload only.
    // Public settings never need markers for hidden rules or their positions.
    private var ordinaryRuleIDs: [UUID]?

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
        let positioned = workspace.positionedTrafficRules()
        let entries = positioned.filter { $0.rule.spaceID == id }
        trafficRules = entries.map(\.rule)
        trafficPositions = entries.isEmpty ? nil : entries.map(\.position)
        ordinaryRuleIDs =
            entries.isEmpty
            ? nil
            : positioned.compactMap {
                $0.position.privateBefore == .max ? $0.rule.id : nil
            }
    }

    // A withdrawn mount can miss ordinary rule edits. Rebase only placement metadata, after the
    // retained payload has been restored into the current workspace. The disk comparison stays exact.
    package func rebasedForRecovery(in restored: Workspace) throws -> Self {
        let candidate = try Self(workspace: restored, space: space.id)
        var expected = self
        expected.trafficPositions = candidate.trafficPositions
        expected.ordinaryRuleIDs = candidate.ordinaryRuleIDs
        guard expected == candidate else { throw WorkspaceError.invalid }
        return expected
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
        result.archivedTabs = (result.archivedTabs ?? []).filter { $0.profileID != profile.id } + archive
        result.glances = (result.glances ?? []).filter { $0.profileID != profile.id } + glances
        result.tabNavigation = (result.tabNavigation ?? [:]).merging(navigation) { _, stored in stored }
        try restoreRules(in: &result)
        result.migrateSmartFeatures()
        try result.validate()
        return result
    }

    private func restoreRules(in workspace: inout Workspace) throws {
        // Capture before marking the last Space open. Newly appended visible rules
        // must get the same sparse ranks here as when saving a partial workspace.
        let visible = workspace.positionedTrafficRules().filter { $0.rule.spaceID != space.id }
        workspace.unsealedSpaces.insert(space.id)
        guard let trafficPositions else {
            // Legacy payloads only recorded the relative order within their own Space.
            if !trafficRules.isEmpty {
                var preferences = workspace.preferences ?? BrowserPreferences()
                preferences.trafficRules.removeAll { $0.spaceID == space.id }
                preferences.trafficRules += trafficRules
                workspace.preferences = preferences
            }
            workspace.rememberPartialOrder(workspace.positionedTrafficRules())
            return
        }
        guard trafficPositions.count == trafficRules.count,
            trafficPositions.allSatisfy({ $0.ordinaryBefore >= 0 && (0..<Int.max).contains($0.privateBefore) }),
            zip(trafficPositions, trafficPositions.dropFirst()).allSatisfy({
                ($0.ordinaryBefore, $0.privateBefore) < ($1.ordinaryBefore, $1.privateBefore)
            })
        else { throw WorkspaceError.invalid }
        // Count surviving predecessors for each old gap. Two gaps may merge,
        // so complete workspaces assign a global rank independent of public rows.
        var positions = trafficPositions
        if let ordinaryRuleIDs {
            let remaining = Set(visible.compactMap { $0.position.privateBefore == .max ? $0.rule.id : nil })
            var gaps = [0]
            for id in ordinaryRuleIDs {
                gaps.append(gaps[gaps.count - 1] + (remaining.contains(id) ? 1 : 0))
            }
            positions = try trafficPositions.map { position in
                guard gaps.indices.contains(position.ordinaryBefore) else { throw WorkspaceError.invalid }
                return RulePosition(
                    ordinaryBefore: gaps[position.ordinaryBefore], privateBefore: position.privateBefore)
            }
        }
        // Earlier partial saves could reuse or decrease a rank after an ordinary
        // rule. Preserve this payload's order when deletion joins those gaps.
        positions = RulePosition.ordered(positions, acrossGaps: false)
        let restored = zip(trafficRules, positions).map { (rule: $0.0, position: $0.1) }
        let ordered = (visible + restored).sorted(by: Workspace.precedes)
        var preferences = workspace.preferences ?? BrowserPreferences()
        preferences.trafficRules = ordered.map(\.rule)
        workspace.preferences = preferences
        workspace.rememberPartialOrder(ordered)
    }
}

extension ProtectedSpacePayload.RulePosition {
    // Keep as much of each saved rank as possible while reserving room for
    // later rows. Int.max belongs exclusively to ordinary rules.
    fileprivate static func ordered(_ positions: [Self], acrossGaps: Bool) -> [Self] {
        var end = 0, next = 0
        return positions.enumerated().map { index, position in
            if index >= end {
                end =
                    acrossGaps
                    ? positions.count
                    : positions[index...].prefix {
                        $0.ordinaryBefore == position.ordinaryBefore
                    }.endIndex
                next = 0
            }
            let rank = min(Int.max - (end - index), max(next, position.privateBefore))
            next = rank + 1
            return Self(ordinaryBefore: position.ordinaryBefore, privateBefore: rank)
        }
    }
}

extension Workspace {
    fileprivate typealias PositionedRule = (rule: TrafficRule, position: ProtectedSpacePayload.RulePosition)

    fileprivate static func precedes(_ lhs: PositionedRule, _ rhs: PositionedRule) -> Bool {
        let a = lhs.position, b = rhs.position
        if a != b { return (a.ordinaryBefore, a.privateBefore) < (b.ordinaryBefore, b.privateBefore) }
        // Independently edited payloads can have equal ranks. Never break ties by unlock order.
        return (lhs.rule.id.uuidString, lhs.rule.spaceID.uuidString)
            < (rhs.rule.id.uuidString, rhs.rule.spaceID.uuidString)
    }

    fileprivate func positionedTrafficRules() -> [PositionedRule] {
        let rules = preferences?.trafficRules ?? []
        let encrypted = Set(spaces.filter { $0.protection?.storageVersion != nil }.map(\.id))
        let partial = !encrypted.isSubset(of: unsealedSpaces)
        let lastSaved = rules.lastIndex { partialTrafficOrder[$0.id] != nil } ?? -1
        var ordinary = 0, edited = false
        var positioned: [PositionedRule] = rules.enumerated().map { index, rule in
            guard encrypted.contains(rule.spaceID) else {
                defer { ordinary += 1 }
                return (rule, .init(ordinaryBefore: ordinary, privateBefore: .max))
            }
            guard partial else {
                return (rule, .init(ordinaryBefore: ordinary, privateBefore: index - ordinary))
            }
            let saved = partialTrafficOrder[rule.id]
            if saved?.ordinaryBefore != ordinary { edited = true }
            // Append behind dense ranks that may still be sealed.
            let rank = saved?.privateBefore ?? (index > lastSaved ? Int.max / 2 : 0)
            return (rule, .init(ordinaryBefore: ordinary, privateBefore: rank))
        }
        // A mere unlock must preserve independently saved ranks in different gaps.
        // Inserting or reordering visible rules establishes a new order across
        // gaps, so deleting an ordinary rule later cannot undo the edit.
        guard partial, edited || !zip(positioned, positioned.dropFirst()).allSatisfy(Self.precedes) else {
            return positioned
        }
        let indices = positioned.indices.filter { positioned[$0].position.privateBefore != .max }
        let ordered = ProtectedSpacePayload.RulePosition.ordered(
            indices.map { positioned[$0].position }, acrossGaps: true)
        for (index, position) in zip(indices, ordered) { positioned[index].position = position }
        return positioned
    }

    fileprivate mutating func rememberPartialOrder(_ entries: [PositionedRule]) {
        partialTrafficOrder = [:]
        guard spaces.contains(where: { $0.protection?.storageVersion != nil && !unsealedSpaces.contains($0.id) })
        else { return }
        for entry in entries where entry.position.privateBefore != .max && unsealedSpaces.contains(entry.rule.spaceID) {
            partialTrafficOrder[entry.rule.id] = entry.position
        }
    }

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
        result.rememberPartialOrder(positionedTrafficRules())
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
                    && $0.theme == nil && $0.themeColor == nil && $0.pinnedOrder == nil && $0.nestedOrder == nil
                    && $0.dynamicEssentials == nil
            }),
            profiles.filter({ profileIDs.contains($0.id) }).allSatisfy({
                $0.name == "Private Profile" && $0.icon == nil && $0.preferences == nil
            }), !(archivedTabs ?? []).contains(where: { profileIDs.contains($0.profileID) }),
            !(glances ?? []).contains(where: { profileIDs.contains($0.profileID) }),
            !(preferences?.trafficRules ?? []).contains(where: { ids.contains($0.spaceID) })
        else { throw WorkspaceError.invalid }
    }
}
