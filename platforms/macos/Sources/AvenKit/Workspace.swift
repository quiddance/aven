import AppKit
import AvenCore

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

extension Workspace {
    public func export(to url: URL) throws {
        let data = try WorkspaceSnapshot.export(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL, migrateURLCredentials: Bool = false) throws -> Workspace {
        guard FileManager.default.fileExists(atPath: url.path) else { return Workspace() }
        let (workspace, changed) = try WorkspaceSnapshot.decode(Data(contentsOf: url))
        // Keep the sanitized workspace usable if the original file cannot be rewritten.
        if changed && migrateURLCredentials { try? workspace.save(to: url) }
        return workspace
    }

    public func save(to url: URL, includeSessionHistory: Bool = true) throws {
        let snapshot = try SpaceStorageFiles.snapshot(self, at: url)
        let data = try WorkspaceSnapshot.encode(snapshot, includeSessionHistory: includeSessionHistory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

extension NavigationInput {
    public static func resolve(_ text: String, searchEngine: SearchEngine = .duckDuckGo) -> Self? {
        resolve(text, searchEngine: searchEngine) { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }
}
