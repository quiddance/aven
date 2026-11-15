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

    package static func apply(
        _ change: Change, current: Workspace, file: URL, canSave: Bool
    ) throws -> (workspace: Workspace, outcome: Outcome) {
        switch change {
        case .restore(let backup):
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
            let data = try WorkspaceSnapshot.encode(restored, includeSessionHistory: false)
            let recovery = try makeRecovery(current, file: file, canSave: canSave)
            try data.write(to: file, options: .atomic)
            return (restored, .restored(recovery: recovery))
        case let .bookmarks(bookmarks, space):
            guard canSave, let destination = current.spaceIndex(space) else {
                throw WorkspaceMigrationError.unavailableWorkspace
            }
            var updated = current
            let summary = bookmarks.addPins(to: &updated.spaces[destination])
            if summary.pins > 0 {
                try updated.save(to: file, includeSessionHistory: false)
            }
            return (updated, .bookmarks(summary))
        }
    }

    package static func recoveryFiles(for file: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: recoveryDirectory(for: file), includingPropertiesForKeys: [.isRegularFileKey],
            options: .skipsHiddenFiles)
        return (files ?? []).filter { url in
            url.pathExtension == "json" && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static func recoveryDirectory(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent("Workspace Backups", isDirectory: true)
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
        let recovery = recoveryDirectory(for: file).appendingPathComponent("Aven Workspace \(date) \(UUID()).json")
        if canSave {
            try current.save(to: recovery, includeSessionHistory: false)
        } else {
            try files.createDirectory(at: recovery.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: file, to: recovery)
        }
        return recovery
    }
}
