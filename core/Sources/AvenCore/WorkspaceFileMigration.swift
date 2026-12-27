import Foundation

package enum WorkspaceFileMigration {
    package enum Change {
        case restore(Workspace)
        case bookmarks(BookmarkImport, space: UUID)
    }

    package enum Outcome {
        case restored(recovery: URL)
        case bookmarks(BookmarkImport.Summary)
    }

    package enum CookieProfileMarker: String {
        case staged, publishing

        package func permitsDiscard(_ id: UUID, in workspace: Workspace?) -> Bool {
            guard self == .staged, let workspace else { return false }
            return !workspace.profiles.contains { $0.id == id }
        }
    }

    package static func apply(
        _ change: Change, current: Workspace, file: URL, canSave: Bool,
        reservedProfiles: Set<UUID> = [], pendingCookieProfiles: Set<UUID> = [],
        publishRestore: ((Data) throws -> Void)? = nil
    ) throws -> (workspace: Workspace, outcome: Outcome) {
        switch change {
        case .restore(let backup):
            let currentProfiles = Set(current.profiles.map(\.id))
            let restoredProfiles = Set(backup.profiles.map(\.id))
            let unpublished = pendingCookieProfiles.subtracting(currentProfiles)
            let published = pendingCookieProfiles.intersection(currentProfiles)
            guard restoredProfiles.isDisjoint(with: reservedProfiles.union(unpublished)),
                published.isSubset(of: restoredProfiles)
            else {
                throw WorkspaceMigrationError.unavailableWorkspace
            }
            var restored = try WorkspaceRestorePolicy.prepare(backup)
            WorkspaceRestorePolicy.preserveStyleConsent(
                canSave && current.preferences?.automaticSiteStyleUpdates == true, in: &restored)
            restored.removeURLCredentials()
            restored.regularWindowStates = nil
            restored.primaryWindowPlacement = nil
            restored.primaryWindowHidden = nil
            if canSave, current.onboardingPending == true {
                restored.onboardingPending = true
                restored.onboardingIntroSeen = current.onboardingIntroSeen
            }
            if canSave {
                restored.mobileExtensionInstallations = current.mobileExtensionInstallations?
                    .filter { restoredProfiles.contains($0.profile) }
            }
            let data = try WorkspaceSnapshot.encode(
                restored, includeSessionHistory: false, includeMobileExtensions: true)
            let recovery = try makeRecovery(current, file: file, canSave: canSave)
            // A scheduled desktop restore must consume the pending file
            // in the same atomic operation that publishes its contents.
            if let publishRestore {
                try publishRestore(data)
            } else {
                try data.write(to: file, options: .atomic)
            }
            return (restored, .restored(recovery: recovery))
        case let .bookmarks(bookmarks, space):
            guard canSave, let destination = current.spaceIndex(space) else {
                throw WorkspaceMigrationError.unavailableWorkspace
            }
            var updated = current
            let summary = bookmarks.addPins(to: &updated.spaces[destination])
            if summary.pins > 0 {
                try updated.saveMobile(
                    to: file, includeSessionHistory: false, includeWebKitHistory: true, includeMobileExtensions: true)
            }
            return (updated, .bookmarks(summary))
        }
    }

    package static func recoveryFiles(for file: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: WorkspaceRestorePolicy.recoveryDirectory(for: file), includingPropertiesForKeys: [.isRegularFileKey],
            options: .skipsHiddenFiles)
        return (files ?? []).filter { url in
            url.pathExtension == "json" && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static func makeRecovery(_ current: Workspace, file: URL, canSave: Bool) throws -> URL {
        let files = FileManager.default
        if files.fileExists(atPath: file.path) {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw WorkspaceMigrationError.unavailableWorkspace
            }
        }
        let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let recovery = WorkspaceRestorePolicy.recoveryDirectory(for: file)
            .appendingPathComponent("Aven Workspace \(date) \(UUID()).json")
        try files.createDirectory(at: recovery.deletingLastPathComponent(), withIntermediateDirectories: true)
        if canSave {
            let data = try WorkspaceSnapshot.encode(current, includeSessionHistory: false)
            // Decoding an older workspace can introduce new fields. Check
            // the final recovery payload against the reader's own limit.
            guard data.count <= WorkspaceRestorePolicy.maximumBackupSize else {
                throw WorkspaceMigrationError.oversizedFile
            }
            try data.write(to: recovery, options: .atomic)
        } else {
            let values = try file.resourceValues(forKeys: [.fileSizeKey])
            guard let size = values.fileSize, size <= WorkspaceRestorePolicy.maximumBackupSize else {
                throw WorkspaceMigrationError.oversizedFile
            }
            try files.copyItem(at: file, to: recovery)
        }
        return recovery
    }
}
