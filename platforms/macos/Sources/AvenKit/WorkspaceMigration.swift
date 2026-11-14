import AvenCore
import Darwin
import Foundation

public typealias WorkspaceMigrationError = AvenCore.WorkspaceMigrationError
public typealias BookmarkImport = AvenCore.BookmarkImport

extension WorkspaceMigrationError {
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

private struct BookmarkElement: BookmarkHTMLNode {
    let document: XMLDocument
    let element: XMLElement
    var bookmarkName: String? { element.localName }
    var bookmarkText: String { element.stringValue ?? "" }
    var bookmarkHref: String { element.attribute(forName: "href")?.stringValue ?? "" }
    var bookmarkChildren: [Self] {
        (element.children ?? []).compactMap { child in
            (child as? XMLElement).map { Self(document: document, element: $0) }
        }
    }
}

extension BookmarkImport {
    public init(file: URL) throws {
        let fileExtension = file.pathExtension.lowercased()
        let data =
            fileExtension == "zip"
            ? try Self.readSafariBookmarks(file)
            : try WorkspaceMigrationError.read(file, maximumSize: Self.maximumFileSize)
        if ["md", "markdown"].contains(fileExtension) {
            try self.init(markdown: data, links: Self.inlineLinks)
        } else {
            try self.init(html: data) { body in
                guard
                    let document = try? XMLDocument(
                        xmlString: body, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
                    let root = document.rootElement()
                else { throw WorkspaceMigrationError.invalidBookmarks }
                return BookmarkElement(document: document, element: root)
            }
        }
    }

    private static func inlineLinks(_ line: String) throws -> [(URL, String)] {
        let text = try AttributedString(
            markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        var link: URL?
        var title = ""
        var links = [(URL, String)]()
        for run in text.runs {
            if run.link != link {
                if let link { links.append((link, title)) }
                link = run.link
                title = ""
            }
            if link != nil {
                title += String(text[run.range].characters)
            }
        }
        if let link { links.append((link, title)) }
        return links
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
}

public enum WorkspaceRestore {
    public static func readBackup(_ file: URL) throws -> Workspace {
        try WorkspaceRestorePolicy.decodeBackup(
            WorkspaceMigrationError.read(file, maximumSize: WorkspaceRestorePolicy.maximumBackupSize))
    }

    static func pendingURL(for workspace: URL) -> URL {
        workspace.appendingPathExtension("pending-restore")
    }

    public static func recoveryDirectory(for workspace: URL) -> URL {
        workspace.deletingLastPathComponent().appendingPathComponent("Workspace Backups", isDirectory: true)
    }

    static func schedule(_ backup: Workspace, for workspace: URL) throws {
        try WorkspaceRestorePolicy.prepare(backup).save(to: pendingURL(for: workspace), includeSessionHistory: false)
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
            let data = try? WorkspaceMigrationError.read(
                workspace, maximumSize: WorkspaceRestorePolicy.maximumBackupSize)
            let (consent, sanitized) = try WorkspaceRestorePolicy.recovery(data)
            automaticSiteStyleUpdates = consent
            if let sanitized {
                try sanitized.write(to: recovery, options: .atomic)
            } else {
                try fileManager.copyItem(at: workspace, to: recovery)
            }
        }
        WorkspaceRestorePolicy.preserveStyleConsent(automaticSiteStyleUpdates, in: &restored)
        try restored.save(to: pending, includeSessionHistory: false)
        // The same-directory rename commits the workspace and consumes the pending file together.
        if rename(pending.path, workspace.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
