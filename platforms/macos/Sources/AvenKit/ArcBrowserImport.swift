import AvenCore
import Foundation

public struct ArcBrowserImport: Sendable {
    public struct Profile: Identifiable, Sendable {
        public let id: String
        public let name: String
        let files: [LocalBrowserImport.Category: [URL]]
        let favicons: BrowserFaviconImport?
        public let extensions: [ChromiumExtensionImport]
    }

    private let source: LocalBrowserImport.Source
    public let profiles: [Profile]
    public let organization: ArcSidebarImport?
    public let organizationIssue: String?
    public let profileNotice: String?
    public let name: String
    package let layout: BrowserOrganizationImport?
    let keychainService: String
    public var categories: [LocalBrowserImport.Category] {
        LocalBrowserImport.Category.allCases.filter { category in
            category == .spaces
                ? layout != nil
                : profiles.contains {
                    category == .extensions ? !$0.extensions.isEmpty : !($0.files[category] ?? []).isEmpty
                }
        }
    }

    // Preserve the on-disk spelling of each configured component. Resolving the entire
    // path here would also follow links and defeat the profile and file checks below.
    private static func userDataDirectory(in library: URL, path: String) -> URL {
        var directory = library.resolvingSymlinksInPath()
        for component in ["Application Support"] + path.components(separatedBy: "/") {
            let child = directory.appendingPathComponent(component, isDirectory: true)
            let values = try? child.resourceValues(forKeys: [.nameKey, .isDirectoryKey, .isSymbolicLinkKey])
            if let values, values.isDirectory == true, values.isSymbolicLink == false, let name = values.name {
                directory.appendPathComponent(name, isDirectory: true)
            } else {
                directory = child
            }
        }
        return directory
    }

    func readBookmarks(_ file: URL) throws -> BookmarkImport {
        let data = try LocalBrowserImport.read(file, limit: BookmarkImport.maximumFileSize)
        return try BookmarkImport.chromium(data, opera: source == .opera)
    }

    init(library: URL, includeProfileData: Bool, source: LocalBrowserImport.Source = .arc, diaExport: URL? = nil) {
        self.source = source
        name = source.rawValue
        keychainService = source.chromium?.keychain ?? ""
        guard let configuration = source.chromium else {
            profiles = []; organization = nil; organizationIssue = nil; profileNotice = nil; layout = nil
            return
        }
        let userData = Self.userDataDirectory(in: library, path: configuration.directory)
        let root = source == .arc ? userData.deletingLastPathComponent() : userData
        let sidebar = LocalBrowserImport.file(in: root, named: "StorableSidebar.json", limit: 16 * 1024 * 1024)
        var organization: ArcSidebarImport?
        var issue: String?
        var profileNotice: String?
        if source == .arc, let sidebar {
            do {
                let windows = try? LocalBrowserImport.read(
                    root.appendingPathComponent("StorableWindows.json"), limit: 16 * 1024 * 1024)
                organization = try ArcSidebarImport(
                    data: LocalBrowserImport.read(sidebar, limit: 16 * 1024 * 1024), windowData: windows)
            } catch {
                issue =
                    "Arc’s Spaces couldn’t be read. Quit Arc and try again, or use its Markdown export under Advanced."
            }
        } else if source == .arc {
            issue = "Arc’s saved Spaces weren’t found. You can also import Arc’s Markdown export under Advanced."
        }
        self.organization = organization
        let state = try? LocalBrowserImport.read(userData.appendingPathComponent("Local State"), limit: 8 * 1024 * 1024)
        let json = state.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let cache = (json?["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] ?? [:]
        var directories: [URL] = []
        if userData.resolvingSymlinksInPath().path == userData.standardizedFileURL.path {
            directories =
                (try? FileManager.default.contentsOfDirectory(
                    at: userData, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        }
        var standard = directories.map(\.lastPathComponent).filter {
            $0 == "Default" || $0.range(of: "^Profile [0-9]+$", options: .regularExpression) != nil
        }
        let rootProfile =
            source == .opera
            && [
                "Bookmarks", "History", "Login Data", "Login Data For Account", "Cookies", "Network/Cookies",
                "Preferences", "Secure Preferences",
            ].contains { LocalBrowserImport.file(in: userData, named: $0, limit: 512 * 1024 * 1024) != nil }
        if rootProfile { standard.append("Opera") }
        var importedLayout = organization?.layout
        if source == .dia {
            if let diaExport {
                do {
                    let imported = try DiaMarkdownImport(
                        data: LocalBrowserImport.read(diaExport, limit: 16 * 1024 * 1024))
                    let regular = standard.filter {
                        let path = userData.appendingPathComponent($0)
                        return path.resolvingSymlinksInPath().path == path.standardizedFileURL.path
                    }
                    if regular.count == 1, let id = regular.first {
                        importedLayout = .init(
                            spaces: imported.layout.spaces.map { .init(space: $0.space, profile: id) },
                            skipped: imported.layout.skipped)
                        profileNotice =
                            "All exported Spaces will share one new profile using the selected Dia website data."
                    } else {
                        importedLayout = imported.layout
                        profileNotice =
                            "The export doesn’t identify website-data stores. Exported Spaces get empty profiles; other selected data uses separate source-data profiles."
                    }
                    issue =
                        "Tab titles, Space icons, pin flags and folder collapse state aren’t in Dia’s export. Groups become collapsed pinned folders; Pull Requests groups are omitted."
                } catch {
                    issue =
                        "Dia’s export couldn’t be read. Choose its Markdown export again; other readable data can still be imported."
                }
            } else {
                issue =
                    "Choose Dia’s Markdown export on the source screen to include profiles, Favorites, groups and tabs."
            }
        }
        layout = importedLayout
        self.profileNotice = profileNotice
        organizationIssue =
            organization?.hasUnassignedProfiles == true
            ? "Some Arc Space profile links are unavailable. These Spaces will stay in separate profiles without copying sign-ins."
            : issue
        var ids = Set(importedLayout?.profileIDs ?? [])
        ids.formUnion(standard)
        guard ids.count <= 256 else {
            profiles = []; return
        }
        profiles = ids.sorted().map { id in
            let directory = rootProfile && id == "Opera" ? userData : userData.appendingPathComponent(id)
            let valid =
                ArcSidebarImport.validProfileDirectory(id)
                && !id.hasPrefix("Unassigned ")
                && directory.resolvingSymlinksInPath().path == directory.standardizedFileURL.path
            var files = [LocalBrowserImport.Category: [URL]]()
            if valid {
                if let file = LocalBrowserImport.file(in: directory, named: "Bookmarks", limit: 16 * 1024 * 1024) {
                    files[.bookmarks] = [file]
                }
                if includeProfileData {
                    for (category, names) in [
                        (LocalBrowserImport.Category.history, ["History"]),
                        (.passwords, ["Login Data", "Login Data For Account"]),
                    ] {
                        let found = names.compactMap {
                            LocalBrowserImport.file(in: directory, named: $0, limit: 512 * 1024 * 1024)
                        }
                        if !found.isEmpty { files[category] = found }
                    }
                    if let file = LocalBrowserImport.file(
                        in: directory, named: "Network/Cookies", limit: 512 * 1024 * 1024)
                        ?? LocalBrowserImport.file(in: directory, named: "Cookies", limit: 512 * 1024 * 1024)
                    {
                        files[.cookies] = [file]
                    }
                }
            }
            let fallback =
                id.hasPrefix("Unassigned ")
                ? importedLayout?.spaces.first { $0.profile == id }?.space.name ?? "Separate profile"
                : rootProfile && id == "Opera" ? "Main profile" : id
            let name = String(
                (cache[id]?["name"] as? String ?? fallback).trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
            return Profile(
                id: id, name: "\(source.rawValue) — \(name.isEmpty ? id : name)", files: files,
                favicons: valid ? BrowserFaviconImport.discover(in: directory, format: .chromium) : nil,
                extensions: valid && includeProfileData ? ChromiumExtensionImport.discover(in: directory) : [])
        }
    }
}

extension AvenStore {
    public func importArc(
        _ source: ArcBrowserImport, categories selection: [LocalBrowserImport.Category],
        extensions selectionIDs: Set<String>? = nil, extensionSettings: Bool = false,
        progress: BrowserImportObserver? = nil
    ) async
        -> BrowserImportReport
    {
        var report = BrowserImportReport(source: source.name)
        var categories = BrowserImportCategory.selected(selection, available: source.categories)
        guard !categories.isEmpty else { return report }
        do { try validateArcImport(categories) } catch {
            report.failure = error.localizedDescription
            return report
        }
        let decryptor: ArcDecryptor?
        let signInCategories = categories.filter(\.requiresCredentialAuthorization)
        if categories.contains(.passwords) || categories.contains(.cookies) {
            progress?(.authorizing(signInCategories))
            decryptor = await Task.detached(priority: .userInitiated) {
                try? ArcDecryptor.fromKeychain(service: source.keychainService)
            }.value
            progress?(.authorized(signInCategories, granted: decryptor != nil))
        } else {
            decryptor = nil
        }
        let signInsDenied = decryptor == nil && (categories.contains(.passwords) || categories.contains(.cookies))
        if signInsDenied {
            for category in categories where category == .passwords || category == .cookies {
                report.rows.append(.init(category, .failed(ArcImportError.keychain.localizedDescription)))
            }
            categories.removeAll { $0 == .passwords || $0 == .cookies }
            guard !categories.isEmpty else { return report }
        }
        let destinations: [String: (profile: UUID, space: UUID)]
        var faviconBudget = 8 * 1024 * 1024
        if categories.contains(.spaces) { progress?(.started(.category(.spaces))) }
        do { destinations = try prepareArcImport(source, categories: categories, extensionIDs: selectionIDs) } catch {
            report.failure = error.localizedDescription
            return report
        }
        if categories.contains(.spaces), let organization = source.layout {
            let tabs = Set(
                workspace.spaces.filter { space in destinations.values.contains { $0.profile == space.profileID } }
                    .flatMap { $0.tabs.map(\.id) })
            for profile in source.profiles {
                guard let target = destinations[profile.id] else { continue }
                do {
                    faviconBudget -= try await importFavicons(
                        profile.favicons, profile: target.profile, tabs: tabs, byteLimit: faviconBudget)
                } catch { report.failure = error.localizedDescription }
            }
            report.rows.append(
                .init(
                    .spaces,
                    .organization(
                        spaces: organization.spaces.count,
                        tabs: organization.spaces.reduce(0) { $0 + $1.space.tabs.count },
                        skipped: organization.skipped)))
            progress?(.finished(.category(.spaces), failed: false))
        }
        report.profilesCreated = destinations.count
        report.destinationProfiles = destinations.values.map(\.profile)
        for profile in source.profiles {
            guard let target = destinations[profile.id] else { continue }
            var rows = [BrowserImportReport.Row]()
            for category in categories where category != .spaces {
                if category == .extensions {
                    for item in profile.extensions where selectionIDs?.contains("\(profile.id)/\(item.id)") ?? true {
                        progress?(.started(.category(.extensions)))
                        let row = await importExtension(item, profile: target.profile, settings: extensionSettings)
                        rows.append(row)
                        progress?(.finished(.category(.extensions), failed: row.failed))
                    }
                    continue
                }
                guard let files = profile.files[category], let file = files.first else { continue }
                progress?(.started(.category(category)))
                do {
                    let imported: Int, skipped: Int
                    switch category {
                    case .spaces, .extensions: continue
                    case .bookmarks:
                        let bookmarks = try await Task.detached(priority: .userInitiated) {
                            try source.readBookmarks(file)
                        }.value
                        let previous = Set(workspace.spaces.flatMap { $0.tabs.map(\.id) })
                        let summary = try importBookmarks(bookmarks, into: target.space)
                        let added = Set(workspace.spaces.first { $0.id == target.space }?.tabs.map(\.id) ?? [])
                            .subtracting(previous)
                        faviconBudget -= try await importFavicons(
                            profile.favicons, profile: target.profile, tabs: added, byteLimit: faviconBudget)
                        imported = summary.pins; skipped = summary.skipped + summary.duplicates
                    case .history:
                        let history = try await Task.detached(priority: .userInitiated) {
                            try BrowserHistoryImport(file: file, live: true)
                        }.value
                        let summary = try await importHistory(history, into: target.profile)
                        imported = summary.imported; skipped = summary.skipped
                    case .passwords:
                        guard let decryptor else { throw ArcImportError.keychain }
                        let passwords = try await Task.detached(priority: .userInitiated) {
                            try ArcPasswordImport(files: files, decryptor: decryptor)
                        }.value
                        let summary = try await importPasswords(passwords, into: target.profile)
                        imported = summary.imported; skipped = summary.skipped
                    case .cookies:
                        guard let decryptor else { throw ArcImportError.keychain }
                        let cookies = try await Task.detached(priority: .userInitiated) {
                            try BrowserCookieImport(arc: file, decryptor: decryptor)
                        }.value
                        let summary = try await importCookies(cookies, into: target.profile)
                        imported = summary.imported; skipped = summary.skipped
                    }
                    rows.append(.init(category, .imported(imported, skipped: skipped)))
                } catch {
                    rows.append(.init(category, .failed(error.localizedDescription)))
                }
                progress?(.finished(.category(category), failed: rows.last?.failed == true))
            }
            if !rows.isEmpty {
                report.profiles.append(.init(id: profile.id, name: profile.name, rows: rows))
            }
        }
        return report
    }
}
