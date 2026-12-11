import AvenCore
import AvenBridge
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ChromiumExtensionImport: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let disabled: Bool
    public let unavailableReason: String?
    let directory: URL
    private let iconFiles: [URL]

    static func discover(in directory: URL) -> [Self] {
        var settings = [String: [String: Any]]()
        for name in ["Preferences", "Secure Preferences"] {
            guard
                let data = try? LocalBrowserImport.read(
                    directory.appendingPathComponent(name), limit: 16 * 1024 * 1024),
                let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let entries = (root["extensions"] as? [String: Any])?["settings"] as? [String: [String: Any]],
                entries.count <= 1024
            else { continue }
            settings.merge(entries) { _, secure in secure }
        }
        return settings.keys.sorted().compactMap { id in
            guard validID(id), let info = settings[id], let manifest = info["manifest"] as? [String: Any],
                manifest["theme"] == nil, manifest["app"] == nil, info["location"] as? Int != 5
            else { return nil }
            let raw = (manifest["name"] as? String ?? id).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = raw.isEmpty || raw.hasPrefix("__MSG_") ? id : String(raw.prefix(256))
            let updateURL = manifest["update_url"] as? String
            let compatibleUpdate =
                updateURL.map { value in
                    guard let url = URL(string: value) else { return false }
                    return url.scheme == "https" && url.host == "clients2.google.com"
                } ?? true
            let store = info["from_webstore"] as? Bool == true && compatibleUpdate
            let location = info["location"] as? Int
            let allowedLocation = location == 1
            let reasons = info["disable_reasons"]
            let disabled =
                (reasons as? Int ?? 0) != 0 || (reasons as? [Any])?.isEmpty == false || info["state"] as? Int == 0
            return .init(
                id: id, name: name, disabled: disabled,
                unavailableReason: store && allowedLocation
                    ? nil : "Only extensions installed from the Chrome Web Store can be migrated.",
                directory: directory, iconFiles: iconFiles(info: info, manifest: manifest, profile: directory, id: id))
        }
    }

    private static func iconFiles(info: [String: Any], manifest: [String: Any], profile: URL, id: String) -> [URL] {
        let root = profile.appendingPathComponent("Extensions", isDirectory: true)
        guard let path = info["path"] as? String, !path.isEmpty, path.utf8.count <= 4096, !path.contains("\0"),
            let icons = manifest["icons"] as? [String: String], icons.count <= 32
        else { return [] }
        let installed = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path))
            .standardizedFileURL
        guard
            installed.deletingLastPathComponent().standardizedFileURL
                == root.appendingPathComponent(id).standardizedFileURL,
            installed.resolvingSymlinksInPath().path == installed.standardizedFileURL.path
        else { return [] }
        return icons.compactMap { size, name -> (Int, String)? in
            let name = String(name.drop(while: { $0 == "/" }))
            guard let size = Int(size), (1...1024).contains(size), !name.isEmpty, name.utf8.count <= 4096,
                !name.contains("\0"), !name.contains("\\"),
                name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({
                    !$0.isEmpty && $0 != "." && $0 != ".."
                })
            else { return nil }
            return (size, name)
        }.sorted {
            ($0.0 < 48 ? 1 : 0, abs($0.0 - 48), $0.1) < ($1.0 < 48 ? 1 : 0, abs($1.0 - 48), $1.1)
        }.map { installed.appendingPathComponent($0.1) }
    }

    func previewIcon(byteLimit: Int) -> Data? {
        guard byteLimit > 0 else { return nil }
        for file in iconFiles {
            guard let data = try? LocalBrowserImport.read(file, limit: 1024 * 1024),
                let source = CGImageSourceCreateWithData(
                    data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                let type = CGImageSourceGetType(source) as String?,
                [
                    UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier, UTType.bmp.identifier,
                    UTType.ico.identifier,
                ].contains(type),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int,
                (1...1024).contains(width), (1...1024).contains(height),
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64,
                        kCGImageSourceShouldCacheImmediately: true,
                    ] as CFDictionary)
            else { continue }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
            else { continue }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination), output.length <= min(32_768, byteLimit) else { continue }
            return output as Data
        }
        return nil
    }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (97...112).contains($0) }
    }

    /// Copy only isolated Storage API databases. Never open a source LevelDB with a repairing writer.
    func snapshot() throws -> URL {
        var template = Array(
            FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
                "aven-extension-import.XXXXXX"
            ).path
                .utf8CString)
        guard let path = mkdtemp(&template) else { throw ProfileDataImportError.invalidFile }
        let destination = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        do {
            var total = 0
            for (name, output) in [("Local Extension Settings", "local"), ("Sync Extension Settings", "sync")] {
                let source = directory.appendingPathComponent(name).appendingPathComponent(id)
                guard FileManager.default.fileExists(atPath: source.path) else { continue }
                guard source.resolvingSymlinksInPath().path == source.standardizedFileURL.path else {
                    throw ProfileDataImportError.invalidFile
                }
                let descriptor = open(
                    source.appendingPathComponent("LOCK").path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
                guard descriptor >= 0 else { throw ProfileDataImportError.invalidFile }
                defer { close(descriptor) }
                var info = stat()
                guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                    throw ProfileDataImportError.invalidFile
                }
                var lock = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_RDLCK), l_whence: Int16(SEEK_SET))
                guard fcntl(descriptor, F_SETLK, &lock) == 0 else {
                    throw ProfileDataImportError.engine("Quit the source browser before importing extension settings.")
                }
                let files = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
                guard files.count <= 256 else { throw WorkspaceMigrationError.oversizedFile }
                let target = destination.appendingPathComponent(output)
                try FileManager.default.createDirectory(
                    at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                for file in files {
                    let name = file.lastPathComponent
                    if name == "LOCK" || name == "LOG" || name == "LOG.old" { continue }
                    guard
                        name == "CURRENT"
                            || name.range(of: "^(MANIFEST-[0-9]+|[0-9]+\\.(ldb|sst|log))$", options: .regularExpression)
                                != nil
                    else {
                        throw ProfileDataImportError.invalidFile
                    }
                    if (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize == 0, name.hasSuffix(".log") {
                        continue
                    }
                    let bytes = try LocalBrowserImport.read(file, limit: 64 * 1024 * 1024)
                    total += bytes.count
                    guard total <= 64 * 1024 * 1024 else { throw WorkspaceMigrationError.oversizedFile }
                    try bytes.write(to: target.appendingPathComponent(name), options: .withoutOverwriting)
                    try FileManager.default.setAttributes(
                        [.posixPermissions: 0o600], ofItemAtPath: target.appendingPathComponent(name).path)
                }
            }
            return destination
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

extension AvenStore {
    func importExtension(_ item: ChromiumExtensionImport, profile: UUID, settings: Bool) async
        -> BrowserImportReport.Row
    {
        if let reason = item.unavailableReason { return .init(.extensions, .failed(reason), title: item.name) }
        do {
            let engine = try beginProfileImport(profile)
            let owner = engineOwner
            defer { owner.profilesImporting.finish(profile) }
            guard engine.responds(to: #selector(AVEngine.importExtension(_:local:sync:disabled:profile:completion:)))
            else {
                throw ProfileDataImportError.engine("This Aven build doesn’t support extension migration.")
            }
            let snapshot =
                settings ? try await Task.detached(priority: .userInitiated) { try item.snapshot() }.value : nil
            defer { if let snapshot { try? FileManager.default.removeItem(at: snapshot) } }
            func store(_ name: String) -> URL? {
                guard let url = snapshot?.appendingPathComponent(name), FileManager.default.fileExists(atPath: url.path)
                else { return nil }
                return url
            }
            let (count, error): (Int, String?) = await withCheckedContinuation { continuation in
                engine.importExtension?(
                    item.id, local: store("local"), sync: store("sync"), disabled: item.disabled,
                    profile: profile.uuidString,
                    completion: {
                        continuation.resume(returning: ($0, $1))
                    })
            }
            if let error { throw ProfileDataImportError.engine(error) }
            let state = item.disabled ? "Kept disabled." : "Installed from the Chrome Web Store."
            let data =
                settings
                ? "\(count) Storage API settings restored. Other extension databases and browser sign-ins aren’t copied."
                : "Settings weren’t copied."
            return .init(
                .extensions, .imported(1, skipped: 0), title: item.name,
                detail: "\(state) \(data) You may need to sign in or reconnect its companion app.")
        } catch { return .init(.extensions, .failed(error.localizedDescription), title: item.name) }
    }
}
