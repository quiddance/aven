import Foundation

package enum WorkspaceSnapshot {
    package static func export(_ workspace: Workspace) throws -> Data {
        try workspace.validate()
        var snapshot = workspace
        let spaces = Set(workspace.spaces.filter { $0.protection != nil }.map(\.id))
        let profiles = Set(workspace.spaces.filter { $0.protection != nil }.map(\.profileID))
        snapshot.spaces.removeAll { spaces.contains($0.id) }
        snapshot.unsealedSpaces = []
        snapshot.profiles.removeAll { profiles.contains($0.id) }
        snapshot.archivedTabs?.removeAll { spaces.contains($0.spaceID) || profiles.contains($0.profileID) }
        snapshot.glances?.removeAll { profiles.contains($0.profileID) }
        snapshot.websiteProfiles = snapshot.websiteProfiles?.filter { !profiles.contains($0.value) }
        snapshot.preferences?.trafficRules.removeAll { spaces.contains($0.spaceID) }
        if snapshot.preferences?.defaultLinkSpaceID.map(spaces.contains) == true {
            snapshot.preferences?.defaultLinkSpaceID = nil
        }
        if snapshot.spaces.isEmpty {
            let empty = Workspace()
            snapshot.spaces = empty.spaces
            snapshot.profiles += empty.profiles
        }
        if !snapshot.spaces.contains(where: { $0.id == snapshot.selectedSpaceID }) {
            snapshot.selectedSpaceID = snapshot.spaces[0].id
        }
        snapshot.version = 1
        // Exports contain ordinary pins, never active account connections or private feed URLs.
        for pi in snapshot.profiles.indices {
            snapshot.profiles[pi].preferences?.liveFolderSources = []
            snapshot.profiles[pi].preferences?.essentialPreviews = [:]
        }
        for si in snapshot.spaces.indices {
            var folders = snapshot.spaces[si].folders
            for fi in folders.indices { folders[fi].live = nil }
            snapshot.spaces[si].folders = folders
            var tabs = snapshot.spaces[si].tabs
            for ti in tabs.indices {
                tabs[ti].liveItem = nil
                tabs[ti].essentialPreview = nil
                tabs[ti].keepsSourceProfile = nil
            }
            snapshot.spaces[si].tabs = tabs
        }
        return try encode(snapshot, includeSessionHistory: false)
    }

    package static func decode(_ data: Data) throws -> (workspace: Workspace, removedCredentials: Bool) {
        var workspace = try JSONDecoder().decode(Workspace.self, from: data)
        let changed = workspace.removeURLCredentials()
        try workspace.validate()
        return (workspace, changed)
    }

    package static func encode(
        _ workspace: Workspace, includeSessionHistory: Bool, includeWebKitHistory: Bool = false,
        includeMobileExtensions: Bool = false
    ) throws -> Data {
        guard workspace.unsealedSpaces.isEmpty else { throw WorkspaceError.invalid }
        var snapshot = workspace
        snapshot.removeURLCredentials()
        try snapshot.validate()
        if !includeSessionHistory {
            snapshot.tabNavigation = nil
            snapshot.regularWindowStates = nil
            snapshot.primaryWindowPlacement = nil
            snapshot.primaryWindowHidden = nil
        }
        if includeWebKitHistory { snapshot.pruneWebKitTrails() } else { snapshot.webKitNavigation = nil }
        if !includeMobileExtensions { snapshot.mobileExtensionInstallations = nil }
        return try JSONEncoder().encode(snapshot)
    }
}

package enum WorkspaceRestorePolicy {
    package static let maximumBackupSize = 64 * 1024 * 1024

    package static func recoveryDirectory(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent("Workspace Backups", isDirectory: true)
    }

    package static func decodeBackup(_ data: Data) throws -> Workspace {
        guard data.count <= maximumBackupSize else { throw WorkspaceMigrationError.oversizedFile }
        do {
            return try WorkspaceSnapshot.decode(data).workspace
        } catch {
            throw WorkspaceMigrationError.invalidBackup
        }
    }

    package static func prepare(_ backup: Workspace) throws -> Workspace {
        try backup.validate()
        var restored = backup
        restored.preferences?.automaticSiteStyleUpdates = false
        restored.tabNavigation = nil
        restored.webKitNavigation = nil
        restored.mobileExtensionInstallations = nil
        restored.onboardingPending = nil
        restored.onboardingIntroSeen = nil
        for index in restored.spaces.indices {
            restored.spaces[index].selectedTabID = nil
        }
        if let glances = restored.glances, !glances.isEmpty {
            let archived = glances.map { glance in
                let space = restored.spaces.first { $0.profileID == glance.profileID }
                return ArchivedTab(
                    tab: AvenTab(url: glance.url, title: glance.title),
                    spaceID: space?.id ?? restored.selectedSpaceID, profileID: glance.profileID)
            }
            restored.archivedTabs = (restored.archivedTabs ?? []) + archived
            restored.glances = nil
        }
        return restored
    }

    package static func recovery(_ data: Data?) throws -> (styleConsent: Bool, sanitized: Data?) {
        var original = data.flatMap { try? JSONDecoder().decode(Workspace.self, from: $0) }
        let styleConsent = original?.preferences?.automaticSiteStyleUpdates == true
        if original?.removeURLCredentials() == true, let original {
            return (styleConsent, try JSONEncoder().encode(original))
        }
        return (styleConsent, nil)
    }

    package static func preserveStyleConsent(_ consent: Bool, in restored: inout Workspace) {
        if restored.preferences != nil || consent {
            var preferences = restored.preferences ?? BrowserPreferences()
            preferences.automaticSiteStyleUpdates = consent
            restored.preferences = preferences
        }
    }
}

extension Workspace {
    package static func loadMobile(from url: URL, migrateURLCredentials: Bool = false) throws -> Workspace {
        guard FileManager.default.fileExists(atPath: url.path) else { return Workspace() }
        let (workspace, changed) = try WorkspaceSnapshot.decode(Data(contentsOf: url))
        // Keep the sanitized workspace usable if the original file cannot be rewritten.
        if changed && migrateURLCredentials {
            try? workspace.saveMobile(to: url, includeWebKitHistory: true, includeMobileExtensions: true)
        }
        return workspace
    }

    package func saveMobile(
        to url: URL, includeSessionHistory: Bool = true, includeWebKitHistory: Bool = false,
        includeMobileExtensions: Bool = false
    ) throws {
        let data = try WorkspaceSnapshot.encode(
            self, includeSessionHistory: includeSessionHistory, includeWebKitHistory: includeWebKitHistory,
            includeMobileExtensions: includeMobileExtensions)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
