import AvenCore
import Foundation

/// Confined to one synchronous discovery pass. Only the resulting reason leaves the scan.
final class BrowserImportScan {
    var issues = Set<BrowserImportIssue>()

    private func record(_ error: Error) {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain {
            switch error.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return
            case NSFileReadNoPermissionError:
                issues.insert(.accessDenied)
                return
            default: break
            }
        }
        issues.insert(.unreadable)
    }

    // Ask for the expected name first. Never search for a case-folded sibling or resolve a link
    // to get its target's spelling. Recheck the full path before accepting a file or folder.
    private func child(in parent: URL, named name: String, directory: Bool) -> URL? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { return nil }
        let requested = parent.appendingPathComponent(name, isDirectory: directory)
        do {
            let values = try requested.resourceValues(forKeys: [
                .nameKey, .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey,
            ])
            guard values.isSymbolicLink == false else {
                issues.insert(.linked)
                return nil
            }
            guard let spelling = values.name, directory ? values.isDirectory == true : values.isRegularFile == true
            else {
                issues.insert(.unsupportedLayout)
                return nil
            }
            let item = parent.appendingPathComponent(spelling, isDirectory: directory)
            guard item.resolvingSymlinksInPath().path == item.standardizedFileURL.path else {
                issues.insert(.linked)
                return nil
            }
            return item
        } catch {
            record(error)
            return nil
        }
    }

    func selectedDirectory(_ url: URL) -> URL? {
        child(in: url.deletingLastPathComponent(), named: url.lastPathComponent, directory: true)
    }

    func directory(in parent: URL, named path: String) -> URL? {
        var current = parent
        for name in path.components(separatedBy: "/") {
            guard let folder = child(in: current, named: name, directory: true) else { return nil }
            current = folder
        }
        return current
    }

    func contents(of folder: URL) -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: .skipsHiddenFiles)
        } catch {
            record(error)
            return []
        }
    }

    func subdirectories(in folder: URL) -> [URL] {
        contents(of: folder).compactMap { entry in
            do {
                let info = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if info.isSymbolicLink == true { issues.insert(.linked) }
                guard info.isDirectory == true, info.isSymbolicLink == false else { return nil }
                return entry
            } catch {
                record(error)
                return nil
            }
        }
    }

    func file(in folder: URL, named path: String, limit: Int, reportEmpty: Bool = false) -> URL? {
        let components = path.components(separatedBy: "/")
        guard let name = components.last else { return nil }
        let parent =
            components.count == 1 ? folder : directory(in: folder, named: components.dropLast().joined(separator: "/"))
        guard let parent, let item = child(in: parent, named: name, directory: false) else { return nil }
        do {
            guard let size = try item.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
                if reportEmpty { issues.insert(.unreadable) }
                return nil
            }
            guard size <= limit else {
                issues.insert(.oversized)
                return nil
            }
            guard FileManager.default.isReadableFile(atPath: item.path) else {
                issues.insert(.accessDenied)
                return nil
            }
            return item
        } catch {
            record(error)
            return nil
        }
    }

    func read(in folder: URL, named name: String, limit: Int) -> Data? {
        guard let url = file(in: folder, named: name, limit: limit) else { return nil }
        do {
            return try LocalBrowserImport.read(url, limit: limit)
        } catch {
            record(error)
            return nil
        }
    }
}
