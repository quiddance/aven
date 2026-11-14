import Foundation

package enum WorkspaceSnapshot {
    package static func decode(_ data: Data) throws -> (workspace: Workspace, removedCredentials: Bool) {
        var workspace = try JSONDecoder().decode(Workspace.self, from: data)
        let changed = workspace.removeURLCredentials()
        try workspace.validate()
        return (workspace, changed)
    }

    package static func encode(_ workspace: Workspace, includeSessionHistory: Bool) throws -> Data {
        var snapshot = workspace
        snapshot.removeURLCredentials()
        try snapshot.validate()
        if !includeSessionHistory {
            snapshot.tabNavigation = nil
            snapshot.regularWindowStates = nil
            snapshot.primaryWindowPlacement = nil
            snapshot.primaryWindowHidden = nil
        }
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
