import AvenCore
import Foundation

extension LocalBrowserImport.Source {
    /// Construct the picker location without probing the protected directory.
    var dataFolderPath: String {
        switch self {
        case .safari: return "Safari"
        case .firefox: return "Application Support/Firefox"
        case .zen: return "Application Support/zen"
        case .arc: return "Application Support/Arc"
        default:
            guard let chromium else { preconditionFailure("Missing browser data location") }
            return "Application Support/" + chromium.directory
        }
    }

    package var dataFolder: URL {
        LocalBrowserImport.library.appendingPathComponent(dataFolderPath, isDirectory: true)
    }

    var family: BrowserFolderLayout.Family {
        switch self {
        case .safari: .safari
        case .firefox: .firefox
        case .zen: .zen
        case .arc: .arc
        case .dia: .dia
        case .opera: .opera
        case .chrome, .brave, .vivaldi: .chromium
        }
    }
}

/// Hold the original security scope through preview and application. Never save a bookmark.
final class BrowserImportFolder: Sendable {
    private let url: URL
    let root: URL?
    let issues: Set<BrowserImportIssue>
    let layout: BrowserFolderLayout
    private let scoped: Bool

    init?(_ url: URL, source: LocalBrowserImport.Source, library: URL) {
        guard url.isFileURL else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        let scan = BrowserImportScan()
        let expected = library.appendingPathComponent(source.dataFolderPath, isDirectory: true)
        // On case-sensitive volumes a differently spelled selection is its own candidate.
        // Validate it in place without probing the unselected standard sibling.
        if url.path == expected.path
            || (url.path.caseInsensitiveCompare(expected.path) == .orderedSame
                && (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                    .volumeSupportsCaseSensitiveNames) == false)
        {
            root = scan.directory(in: library, named: source.dataFolderPath)
            layout = source == .arc ? .container : .data
        } else if let kind = Self.identify(url, source: source, library: library, scan: scan) {
            root = url
            layout = kind
        } else if !scan.issues.isDisjoint(with: [.accessDenied, .oversized, .unreadable, .tooManyProfiles]) {
            // Keep the failure for Try Again. A nil root cannot redirect discovery to the default.
            root = nil
            layout = .data
        } else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        issues = root == nil ? scan.issues : []
        self.scoped = scoped
        self.url = url
    }

    deinit {
        if scoped { url.stopAccessingSecurityScopedResource() }
    }

    private static func identify(
        _ url: URL, source: LocalBrowserImport.Source, library: URL, scan: BrowserImportScan
    ) -> BrowserFolderLayout? {
        let path = url.standardizedFileURL.path
        guard path == url.path, path != "/" else { return nil }
        if source.chromium != nil && url.pathComponents.contains(where: BrowserFolderLayout.reserved) {
            return nil
        }
        // Brand-specific credentials must never be associated with another known browser's data.
        let lower = path.lowercased()
        for browser in LocalBrowserImport.Source.allCases {
            let root = library.appendingPathComponent(browser.dataFolderPath, isDirectory: true).path.lowercased()
            if root.hasPrefix(lower + "/") {
                if source == .dia, browser == .dia, root == lower + "/user data" {
                    continue
                }
                return nil
            }
            if browser != source, lower == root || lower.hasPrefix(root + "/") { return nil }
        }
        guard scan.selectedDirectory(url)?.path == path else { return nil }
        return BrowserFolderLayout.identify(
            source.family, name: url.lastPathComponent,
            directory: { scan.directory(in: url, named: $0) != nil },
            file: { scan.file(in: url, named: $0, limit: 512 * 1024 * 1024) != nil },
            isChromiumProfile: { scan.chromiumProfile(url, chrome: source == .chrome) },
            hasChromiumProfiles: {
                var checked = 0
                for entry in scan.contents(of: url) {
                    guard let name = BrowserProfileSelection.standardChromiumName(entry.lastPathComponent),
                        let folder = scan.directory(in: url, named: name),
                        folder.lastPathComponent == entry.lastPathComponent
                    else { continue }
                    checked += 1
                    if checked > 256 {
                        scan.issues.insert(.tooManyProfiles)
                        return false
                    }
                    if scan.chromiumProfile(folder, chrome: source == .chrome) { return true }
                }
                return false
            })
    }
}

extension BrowserImportScan {
    func chromiumProfile(_ folder: URL, chrome: Bool) -> Bool {
        BrowserFolderLayout.chromiumProfile(
            chrome: chrome,
            file: { self.file(in: folder, named: $0, limit: 512 * 1024 * 1024) != nil },
            history: {
                guard let url = self.file(in: folder, named: "History", limit: 512 * 1024 * 1024),
                    let database = try? ImportDatabase(url)
                else { return false }
                return (try? database.hasTable("urls")) == true
            },
            json: { self.read(in: folder, named: $0, limit: 16 * 1024 * 1024) })
    }
}
