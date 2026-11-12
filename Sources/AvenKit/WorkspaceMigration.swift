import Darwin
import Foundation

public enum WorkspaceMigrationError: LocalizedError {
    case unreadableFile, oversizedFile, invalidBookmarks, invalidSafariBookmarks, invalidBackup, unavailableWorkspace

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: "Choose a readable file."
        case .oversizedFile: "This file exceeds Aven’s import size limit."
        case .invalidBookmarks: "Choose a bookmark HTML export or a Markdown file containing links."
        case .invalidSafariBookmarks:
            "This ZIP file couldn’t be read as a Safari bookmark export. Choose an export with Bookmarks selected, or select the bookmark HTML file."
        case .invalidBackup: "This file is not a valid Aven workspace backup."
        case .unavailableWorkspace: "The destination workspace is unavailable."
        }
    }

    static func read(_ url: URL, maximumSize: Int) throws -> Data {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Self.unreadableFile
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maximumSize + 1) ?? Data()
        guard data.count <= maximumSize else { throw Self.oversizedFile }
        return data
    }
}

public struct BookmarkImport: Sendable {
    private struct Entry: Sendable {
        let url: URL
        let key: String
        let title: String
        let folder: String?
        let nested: Bool
    }

    public struct Summary: Equatable, Sendable {
        public fileprivate(set) var pins = 0
        public fileprivate(set) var folders = 0
        public fileprivate(set) var reusedFolders = 0
        public fileprivate(set) var duplicates = 0
        public fileprivate(set) var skipped = 0
        public fileprivate(set) var flattened = false
        public fileprivate(set) var sampleTitles = [String]()
    }

    private let entries: [Entry]
    private let skipped: Int
    private static let maximumFileSize = 16 * 1024 * 1024

    public init(file: URL) throws {
        let fileExtension = file.pathExtension.lowercased()
        let data =
            fileExtension == "zip"
            ? try Self.readSafariBookmarks(file)
            : try WorkspaceMigrationError.read(file, maximumSize: Self.maximumFileSize)
        guard let decoded = String(data: data, encoding: .utf8), !decoded.contains("\0") else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        let source = String(decoded.drop(while: { $0 == "\u{FEFF}" }))
        try self.init { collect in
            if ["md", "markdown"].contains(fileExtension) {
                try Self.readMarkdown(source, collect: collect)
            } else {
                try Self.readHTML(source, collect: collect)
            }
        }
    }

    init(readEntries: ((_ address: String, _ title: String, _ path: [String]) throws -> Void) throws -> Void) throws {
        var entries = [Entry]()
        var skipped = 0
        func collect(_ address: String, title: String, path: [String]) throws {
            guard entries.count + skipped < 20_000 else { throw WorkspaceMigrationError.oversizedFile }
            let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard address.utf8.count <= 8192, let url = URL(string: address),
                let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                parts.host?.isEmpty == false, parts.user == nil, parts.password == nil
            else { skipped += 1; return }
            let name = Self.label(title)
            let folder = path.joined(separator: " › ")
            guard folder.utf8.count <= 4096 else { throw WorkspaceMigrationError.oversizedFile }
            entries.append(
                Entry(
                    url: url, key: Self.urlKey(url), title: name.isEmpty ? url.host ?? address : name,
                    folder: folder.isEmpty ? nil : folder, nested: path.count > 1))
        }
        try readEntries(collect)
        guard !entries.isEmpty || skipped > 0 else { throw WorkspaceMigrationError.invalidBookmarks }
        self.entries = entries
        self.skipped = skipped
    }

    private static func readSafariBookmarks(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize else {
            throw WorkspaceMigrationError.unreadableFile
        }
        guard size <= maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
        let archive = try FileHandle(forReadingFrom: url)
        defer { try? archive.close() }
        guard try archive.read(upToCount: 4) == Data([0x50, 0x4B, 0x03, 0x04]) else {
            throw WorkspaceMigrationError.invalidSafariBookmarks
        }
        try archive.seek(toOffset: 0)
        // Safari localizes the filename. Stream only HTML members and never extract archive paths.
        let output = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-xOf", "-", "--include", "*.html"]
        process.environment = [:]
        process.standardInput = archive
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let reader = output.fileHandleForReading
        defer {
            try? reader.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        var data = Data()
        while let chunk = try reader.read(upToCount: 64 * 1024), !chunk.isEmpty {
            guard data.count + chunk.count <= maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
            data.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else {
            throw WorkspaceMigrationError.invalidSafariBookmarks
        }
        return data
    }

    public func preview(in space: AvenSpace) -> Summary {
        plan(for: space).summary
    }

    private func plan(for space: AvenSpace) -> (additions: [Entry], summary: Summary) {
        var summary = Summary()
        summary.skipped = skipped
        var additions = [Entry]()
        var pinned = Set(space.tabs.filter(\.pinned).map { Self.urlKey($0.pinnedURL ?? $0.url) })
        let existingNames = Set(space.folders.map(\.name))
        var usedNames = Set<String>()
        for entry in entries {
            guard pinned.insert(entry.key).inserted else { summary.duplicates += 1; continue }
            if let name = entry.folder, usedNames.insert(name).inserted {
                if existingNames.contains(name) { summary.reusedFolders += 1 } else { summary.folders += 1 }
            }
            summary.flattened = summary.flattened || entry.nested
            additions.append(entry)
        }
        summary.pins = additions.count
        summary.sampleTitles = additions.prefix(4).map(\.title)
        return (additions, summary)
    }

    func addPins(to space: inout AvenSpace) -> Summary {
        let (additions, summary) = plan(for: space)
        var folders = Dictionary(
            space.folders.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        for entry in additions {
            var tab = AvenTab(url: entry.url, title: entry.title, pinned: true)
            if let name = entry.folder {
                if folders[name] == nil {
                    let folder = AvenFolder(name: name)
                    space.folders.append(folder)
                    folders[name] = folder.id
                }
                tab.folderID = folders[name]
            }
            space.tabs.append(tab)
        }
        return summary
    }

    private static func urlKey(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        if parts.port == (parts.scheme == "https" ? 443 : 80) { parts.port = nil }
        return parts.string ?? url.absoluteString
    }

    private static func label(_ title: String) -> String {
        String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
    }

    private static func readHTML(
        _ source: String, collect: (String, String, [String]) throws -> Void
    ) throws {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let header = "<!DOCTYPE NETSCAPE-Bookmark-file-1>"
        guard String(text.prefix(header.count)).caseInsensitiveCompare(header) == .orderedSame else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        let body = String(text.dropFirst(header.count))
        guard body.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
            body.range(of: "<!ENTITY", options: .caseInsensitive) == nil,
            let document = try? XMLDocument(
                xmlString: body, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
            let root = document.rootElement()
        else { throw WorkspaceMigrationError.invalidBookmarks }

        func visit(
            _ element: XMLElement, path: [String], pendingFolder: inout String?, inList: Bool, depth: Int
        ) throws {
            guard depth < 128 else { throw WorkspaceMigrationError.oversizedFile }
            switch element.localName?.lowercased() {
            case "head", "script", "style", "template":
                return
            case "dl":
                let folder = pendingFolder
                pendingFolder = nil
                var nextFolder: String?
                let nextPath = path + (folder.map { [$0] } ?? [])
                for case let child as XMLElement in element.children ?? [] {
                    try visit(child, path: nextPath, pendingFolder: &nextFolder, inList: true, depth: depth + 1)
                }
            case "h3" where inList:
                let name = label(element.stringValue ?? "")
                pendingFolder = name.isEmpty ? nil : name
            case "a" where inList:
                let address = element.attribute(forName: "href")?.stringValue ?? ""
                try collect(address, element.stringValue ?? "", path)
                pendingFolder = nil
            default:
                for case let child as XMLElement in element.children ?? [] {
                    try visit(child, path: path, pendingFolder: &pendingFolder, inList: inList, depth: depth + 1)
                }
            }
        }
        var folder: String?
        try visit(root, path: [], pendingFolder: &folder, inList: false, depth: 0)
    }

    private static func readMarkdown(
        _ source: String, collect: (String, String, [String]) throws -> Void
    ) throws {
        var headings = [(level: Int, title: String)]()
        var fence: String?
        for raw in source.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let activeFence = fence {
                if line.hasPrefix(activeFence) { fence = nil }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(3))
                continue
            }
            let marker = line.prefix(while: { $0 == "#" })
            if (1...6).contains(marker.count), line.dropFirst(marker.count).first?.isWhitespace == true {
                let title = label(String(line.dropFirst(marker.count)))
                headings.removeAll { $0.level >= marker.count }
                if !title.isEmpty && title.caseInsensitiveCompare("Arc Data Export") != .orderedSame {
                    headings.append((marker.count, title))
                }
                continue
            }
            let bareLink = ["- ", "* ", "+ "].contains(String(line.prefix(2))) ? String(line.dropFirst(2)) : line
            guard line.contains("](") || line.contains("<") || bareLink.hasPrefix("http") else { continue }
            guard line.utf8.count <= 32_768 else { throw WorkspaceMigrationError.oversizedFile }
            let path = headings.map(\.title)
            let text = try AttributedString(
                markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            var link: URL?
            var title = ""
            var foundLink = false
            for run in text.runs {
                if run.link != link {
                    if let link { try collect(link.absoluteString, title, path) }
                    link = run.link
                    title = ""
                }
                if link != nil {
                    foundLink = true
                    title += String(text[run.range].characters)
                }
            }
            if let link { try collect(link.absoluteString, title, path) }
            if !foundLink && (bareLink.hasPrefix("https://") || bareLink.hasPrefix("http://")),
                !bareLink.contains(where: \.isWhitespace)
            {
                try collect(bareLink, "", path)
            }
        }
    }
}

public enum WorkspaceRestore {
    public static func readBackup(_ file: URL) throws -> Workspace {
        let data = try WorkspaceMigrationError.read(file, maximumSize: 64 * 1024 * 1024)
        do {
            var backup = try JSONDecoder().decode(Workspace.self, from: data)
            backup.removeURLCredentials()
            try backup.validate()
            return backup
        } catch {
            throw WorkspaceMigrationError.invalidBackup
        }
    }

    static func pendingURL(for workspace: URL) -> URL {
        workspace.appendingPathExtension("pending-restore")
    }

    public static func recoveryDirectory(for workspace: URL) -> URL {
        workspace.deletingLastPathComponent().appendingPathComponent("Workspace Backups", isDirectory: true)
    }

    static func schedule(_ backup: Workspace, for workspace: URL) throws {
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
        try restored.save(to: pendingURL(for: workspace), includeSessionHistory: false)
    }

    static func apply(to workspace: URL) throws {
        let fileManager = FileManager.default
        let pending = pendingURL(for: workspace)
        guard fileManager.fileExists(atPath: pending.path) else { return }
        var restored = try readBackup(pending)
        var automaticSiteStyleUpdates = false
        if fileManager.fileExists(atPath: workspace.path) {
            guard try workspace.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw WorkspaceMigrationError.unavailableWorkspace
            }
            let directory = recoveryDirectory(for: workspace)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let recovery = directory.appendingPathComponent("Aven Workspace \(timestamp) \(UUID()).json")
            let data = try? WorkspaceMigrationError.read(workspace, maximumSize: 64 * 1024 * 1024)
            var original = data.flatMap { try? JSONDecoder().decode(Workspace.self, from: $0) }
            automaticSiteStyleUpdates = original?.preferences?.automaticSiteStyleUpdates == true
            if original?.removeURLCredentials() == true, let original {
                try JSONEncoder().encode(original).write(to: recovery, options: .atomic)
            } else {
                try fileManager.copyItem(at: workspace, to: recovery)
            }
        }
        if restored.preferences != nil || automaticSiteStyleUpdates {
            var preferences = restored.preferences ?? BrowserPreferences()
            preferences.automaticSiteStyleUpdates = automaticSiteStyleUpdates
            restored.preferences = preferences
        }
        try restored.save(to: pending, includeSessionHistory: false)
        // The same-directory rename commits the workspace and consumes the pending file together.
        if rename(pending.path, workspace.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
