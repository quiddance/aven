import Foundation

package enum WorkspaceSnapshot {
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
    public static func load(from url: URL, migrateURLCredentials: Bool = false) throws -> Workspace {
        guard FileManager.default.fileExists(atPath: url.path) else { return Workspace() }
        let (workspace, changed) = try WorkspaceSnapshot.decode(Data(contentsOf: url))
        // Keep the sanitized workspace usable if the original file cannot be rewritten.
        if changed && migrateURLCredentials {
            try? workspace.save(to: url, includeWebKitHistory: true, includeMobileExtensions: true)
        }
        return workspace
    }

    public func save(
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
