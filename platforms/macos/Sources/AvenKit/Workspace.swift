import AppKit
import AvenCore
import os

public typealias AvenProfile = AvenCore.AvenProfile
public typealias AvenTab = AvenCore.AvenTab
public typealias AvenFolder = AvenCore.AvenFolder
public typealias AvenSpace = AvenCore.AvenSpace
public typealias ArchivedTab = AvenCore.ArchivedTab
public typealias LibrarySection = AvenCore.LibrarySection
public typealias SidebarPosition = AvenCore.SidebarPosition
public typealias Workspace = AvenCore.Workspace
public typealias WorkspaceError = AvenCore.WorkspaceError
public typealias NavigationInput = AvenCore.NavigationInput
package typealias TabNavigation = AvenCore.TabNavigation

// Only the latest sealed snapshot for each URL needs to wait behind an
// in-flight write. Explicit saves and flushes must stay ordered with both.
final class WorkspaceWriter: Sendable {
    private let queue = DispatchQueue(label: "dev.aven.workspace-writer", qos: .userInitiated)
    private let submissions = OSAllocatedUnfairLock()
    private let pending = OSAllocatedUnfairLock(initialState: [URL: @Sendable () -> Void]())

    func enqueue(_ url: URL, write: @escaping @Sendable () -> Void) {
        submissions.withLock {
            let replaced = pending.withLock { $0.updateValue(write, forKey: url) != nil }
            guard !replaced else { return }
            queue.async { [pending] in
                let latest = pending.withLock { $0.removeValue(forKey: url) }
                latest?()
            }
        }
    }

    func sync(_ write: @Sendable () throws -> Void) rethrows {
        // A later submission cannot replace a job on the far side of a
        // synchronous save. Worker jobs never acquire the submission lock.
        try submissions.withLock { try queue.sync(execute: write) }
    }
}

private let workspaceWriter = WorkspaceWriter()

extension Workspace {
    static func finishDeferredWrites() { workspaceWriter.sync {} }

    public func export(to url: URL) throws {
        let data = try WorkspaceSnapshot.export(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL, migrateURLCredentials: Bool = false) throws -> Workspace {
        finishDeferredWrites()
        guard FileManager.default.fileExists(atPath: url.path) else { return Workspace() }
        let (workspace, changed) = try WorkspaceSnapshot.decode(Data(contentsOf: url))
        // Keep the sanitized workspace usable if the original file cannot be rewritten.
        if changed && migrateURLCredentials { try? workspace.save(to: url) }
        return workspace
    }

    public func save(to url: URL, includeSessionHistory: Bool = true) throws {
        let snapshot = try SpaceStorageFiles.snapshot(self, at: url)
        try workspaceWriter.sync { try snapshot.writeSnapshot(to: url, includeSessionHistory: includeSessionHistory) }
    }

    func saveDeferred(to url: URL, onFailure: @escaping @MainActor @Sendable (Error) -> Void) throws {
        // Keep mount validation and sealing synchronous. Only send the sealed value to the writer.
        let snapshot = try SpaceStorageFiles.snapshot(self, at: url)
        workspaceWriter.enqueue(url) {
            do {
                try snapshot.writeSnapshot(to: url, includeSessionHistory: true)
            } catch {
                Task { @MainActor in onFailure(error) }
            }
        }
    }

    private func writeSnapshot(to url: URL, includeSessionHistory: Bool) throws {
        let data = try WorkspaceSnapshot.encode(self, includeSessionHistory: includeSessionHistory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

extension NavigationInput {
    public static func resolve(_ text: String, searchEngine: SearchEngine = .duckDuckGo) -> Self? {
        resolve(text, searchEngine: searchEngine) { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }
}
