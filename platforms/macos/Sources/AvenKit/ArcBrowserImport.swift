import AvenCore
import Foundation

public struct ArcBrowserImport: Sendable {
    public struct Profile: Identifiable, Sendable {
        public let id: String
        public fileprivate(set) var name: String
        let files: [LocalBrowserImport.Category: [URL]]
        let chromeBookmarks: ChromeBookmarkFiles?
        let favicons: BrowserFaviconImport?
        public let extensions: [ChromiumExtensionImport]

        func hasData(_ categories: [LocalBrowserImport.Category], extensionIDs: Set<String>?) -> Bool {
            categories.contains { category in
                category == .extensions
                    ? extensions.contains { extensionIDs?.contains("\(id)/\($0.id)") ?? true }
                    : !(files[category] ?? []).isEmpty
            }
        }
    }

    private let source: LocalBrowserImport.Source
    public let profiles: [Profile]
    public let organization: ArcSidebarImport?
    public let organizationIssue: String?
    let diaProfileReview: DiaProfileReview?
    public var profileNotice: String? { diaProfileReview?.explanation }
    public let name: String
    package private(set) var layout: BrowserOrganizationImport?

    var diaPinReview: DiaPinReview? {
        guard source == .dia, let layout else { return nil }
        let review = DiaPinReview(layout)
        return review.entries.isEmpty ? nil : review
    }

    package func diaDestinations(
        _ choices: [UUID: String], categories: [BrowserImportCategory], extensionIDs: Set<String>?
    ) -> DiaProfileReview.Destinations? {
        guard categories.contains(.spaces), let diaProfileReview else { return nil }
        let ids = profiles.filter { $0.hasData(categories, extensionIDs: extensionIDs) }.map(\.id)
        return diaProfileReview.destinations(choices, selectedSources: Set(ids))
    }

    fileprivate func selectingDia(pins: Set<UUID>, profiles: [UUID: String]) -> Self {
        guard let diaProfileReview, let layout else { return self }
        var copy = self
        let bound = diaProfileReview.applying(profiles, to: layout)
        copy.layout = DiaPinReview.applying(pins, to: bound)
        return copy
    }

    package var isChrome: Bool { source == .chrome }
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

    func readBookmarks(_ file: URL) throws -> BookmarkImport {
        let data = try LocalBrowserImport.read(file, limit: BookmarkImport.maximumFileSize)
        return try BookmarkImport.chromium(data, opera: source == .opera)
    }

    init(
        root: URL?, folderLayout: BrowserFolderLayout, includeProfileData: Bool, source: LocalBrowserImport.Source,
        diaExport: URL?, scan: BrowserImportScan
    ) {
        self.source = source
        name = source.rawValue
        keychainService = source.chromium?.keychain ?? ""
        let userData: URL?
        switch folderLayout {
        case .container:
            userData = root.flatMap { scan.directory(in: $0, named: "User Data") }
            if userData == nil { scan.issues.insert(.missingFolder) }
        case .data: userData = root
        case .profile, .profiles: userData = nil
        }
        var organization: ArcSidebarImport?
        var issue: String?
        if source == .arc, folderLayout == .container, let root,
            let sidebar = scan.file(in: root, named: "StorableSidebar.json", limit: 16 * 1024 * 1024)
        {
            do {
                let windows = scan.read(in: root, named: "StorableWindows.json", limit: 16 * 1024 * 1024)
                organization = try ArcSidebarImport(
                    data: LocalBrowserImport.read(sidebar, limit: 16 * 1024 * 1024), windowData: windows)
            } catch {
                scan.issues.insert(.unreadable)
                issue =
                    "Arc’s Spaces couldn’t be read. Quit Arc and try again, or use its Markdown export under Advanced."
            }
        } else if source == .arc {
            issue = "Arc’s saved Spaces weren’t found. You can also import Arc’s Markdown export under Advanced."
        }
        self.organization = organization
        let state = userData.flatMap { scan.read(in: $0, named: "Local State", limit: 8 * 1024 * 1024) }
        let cache = BrowserProfileSelection.profileNames(state)
        var directories = [String: URL]()
        if folderLayout == .profile, let root {
            directories[BrowserProfileSelection.standardChromiumName(root.lastPathComponent) ?? "Selected profile"] =
                root
        }
        if let userData {
            var bindings = [String: [String]]()
            for id in organization?.layout.profileIDs ?? [] {
                guard BrowserProfileSelection.standardChromiumName(id) != nil,
                    let folder = scan.directory(in: userData, named: id)
                else { continue }
                bindings[folder.lastPathComponent, default: []].append(id)
            }
            for entry in scan.contents(of: userData) {
                let name = entry.lastPathComponent
                guard let standard = BrowserProfileSelection.standardChromiumName(name),
                    let folder = scan.directory(in: userData, named: standard), folder.lastPathComponent == name
                else { continue }
                guard
                    let id = BrowserProfileSelection.chromiumBinding(
                        standard: standard, spelling: name, bindings: bindings[name] ?? [])
                else { continue }
                directories[id] = folder
                if directories.count > 256 { break }
            }
            if source == .opera,
                BrowserFolderLayout.chromiumFiles.contains(where: {
                    scan.file(in: userData, named: $0, limit: 512 * 1024 * 1024) != nil
                })
            {
                directories["Opera"] = userData
            }
            if directories.isEmpty { scan.issues.insert(.unsupportedLayout) }
        }
        var importedLayout = organization?.layout
        if source == .dia {
            if let diaExport {
                do {
                    let imported = try DiaMarkdownImport(
                        data: LocalBrowserImport.read(diaExport, limit: 16 * 1024 * 1024))
                    importedLayout = imported.layout
                    issue =
                        "Tab titles, Space icons, pin flags and folder collapse state aren’t in Dia’s export. Groups become collapsed pinned folders; Pull Requests groups are omitted."
                } catch {
                    scan.issues.insert(.unreadableExport)
                    issue =
                        "Dia’s export couldn’t be read. Choose its Markdown export again; other readable data can still be imported."
                }
            } else {
                issue =
                    "Choose Dia’s Markdown export on the source screen to include profiles, Favorites, groups and tabs."
            }
        }
        organizationIssue =
            organization?.hasUnassignedProfiles == true
            ? "Some Arc Space profile links are unavailable. These Spaces will stay in separate profiles without copying sign-ins."
            : issue
        var ids = Set(importedLayout?.profileIDs ?? [])
        ids.formUnion(directories.keys)
        // Export placeholders and scanned Dia profiles can overlap at apply time.
        // The destination coordinator still caps actual destinations at 256.
        guard ids.count <= 256 || (source == .dia && directories.count <= 256) else {
            diaProfileReview = nil
            layout = nil
            scan.issues.insert(.tooManyProfiles)
            profiles = []; return
        }
        layout = importedLayout
        var scanned = ids.sorted().map { id in
            var directory = directories[id]
            if directory == nil, let userData, ArcSidebarImport.validProfileDirectory(id),
                !id.hasPrefix("Unassigned "), !BrowserFolderLayout.reserved(id),
                let custom = scan.directory(in: userData, named: id),
                custom.lastPathComponent == id
            {
                directory = custom
            }
            var files = [LocalBrowserImport.Category: [URL]]()
            var chromeBookmarks: ChromeBookmarkFiles?
            if let directory {
                if source == .chrome {
                    chromeBookmarks = ChromeBookmarkFiles(directory: directory, scan: scan)
                    if let paths = chromeBookmarks?.files, !paths.isEmpty { files[.bookmarks] = paths }
                } else if let file = scan.file(in: directory, named: "Bookmarks", limit: BookmarkImport.maximumFileSize)
                {
                    files[.bookmarks] = [file]
                }
                if includeProfileData {
                    for (category, names) in [
                        (LocalBrowserImport.Category.history, ["History"]),
                        (.passwords, ["Login Data", "Login Data For Account"]),
                    ] {
                        let found = names.compactMap {
                            scan.file(in: directory, named: $0, limit: 512 * 1024 * 1024)
                        }
                        if !found.isEmpty { files[category] = found }
                    }
                    if let file = scan.file(
                        in: directory, named: "Network/Cookies", limit: 512 * 1024 * 1024)
                        ?? scan.file(in: directory, named: "Cookies", limit: 512 * 1024 * 1024)
                    {
                        files[.cookies] = [file]
                    }
                }
            }
            let fallback =
                id.hasPrefix("Unassigned ")
                ? importedLayout?.spaces.first { $0.profile == id }?.space.name ?? "Separate profile"
                : source == .opera && id == "Opera" ? "Main profile" : id
            let metadata =
                source == .dia && directory == nil
                ? nil : cache[id] ?? directory.flatMap { cache[$0.lastPathComponent] }
            let name = BrowserProfileSelection.profileLabel(metadata, fallback: fallback, id: id)
            return Profile(
                id: id, name: "\(source.rawValue) — \(name)", files: files,
                chromeBookmarks: chromeBookmarks,
                favicons: directory.flatMap { BrowserFaviconImport.discover(in: $0, format: .chromium) },
                extensions: includeProfileData
                    ? directory.map { ChromiumExtensionImport.discover(in: $0, scan: scan) } ?? [] : [])
        }
        if source == .dia, let importedLayout {
            let sources = scanned.filter { directories[$0.id] != nil }.map { (id: $0.id, name: $0.name) }
            let review = DiaProfileReview(layout: importedLayout, sources: sources)
            let labels = Dictionary(uniqueKeysWithValues: review.options.map { ($0.id, $0.name) })
            for index in scanned.indices {
                if let label = labels[scanned[index].id] { scanned[index].name = label }
            }
            diaProfileReview = review
        } else {
            diaProfileReview = nil
        }
        profiles = scanned
    }
}

extension AvenStore {
    public func importArc(
        _ plan: ArcBrowserImport, categories selection: [LocalBrowserImport.Category],
        extensions selectionIDs: Set<String>? = nil, extensionSettings: Bool = false,
        diaPins: Set<UUID> = [], diaProfiles: [UUID: String] = [:], progress: BrowserImportObserver? = nil
    ) async
        -> BrowserImportReport
    {
        var report = BrowserImportReport(source: plan.name)
        var categories = BrowserImportCategory.selected(selection, available: plan.categories)
        if plan.diaDestinations(diaProfiles, categories: categories, extensionIDs: selectionIDs)?.exceedsLimit == true {
            report.failure = "Import up to 256 profiles at a time. Choose fewer data categories or a smaller export."
            return report
        }
        let source = categories.contains(.spaces) ? plan.selectingDia(pins: diaPins, profiles: diaProfiles) : plan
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
        // Without an organization import, read each profile before reserving
        // its destination so an empty or failed tree creates no Space.
        let deferBookmarks = categories.contains(.bookmarks) && !categories.contains(.spaces)
        let destinations: [String: (profile: UUID, space: UUID)]
        var faviconBudget = 8 * 1024 * 1024
        if categories.contains(.spaces) { progress?(.started(.category(.spaces))) }
        do {
            destinations =
                deferBookmarks ? [:] : try prepareArcImport(source, categories: categories, extensionIDs: selectionIDs)
        } catch {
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
            var rows = [BrowserImportReport.Row]()
            var target = destinations[profile.id]
            var chrome: ChromeBookmarks?
            var pendingBookmarks: BookmarkImport?
            if deferBookmarks {
                if let stores = profile.chromeBookmarks {
                    progress?(.started(.category(.bookmarks)))
                    let result = await Task.detached(priority: .userInitiated) { stores.read() }.value
                    if result.hasPins {
                        chrome = result
                        pendingBookmarks = result.bookmarks
                    } else {
                        if let empty = result.emptyRow { rows.append(empty) }
                        rows += result.failures.map(\.failure)
                        progress?(.finished(.category(.bookmarks), failed: !result.failures.isEmpty))
                    }
                } else if let file = profile.files[.bookmarks]?.first {
                    progress?(.started(.category(.bookmarks)))
                    do {
                        let tree = try await Task.detached(priority: .userInitiated) {
                            try source.readBookmarks(file)
                        }.value
                        if let empty = tree.emptySummary {
                            rows.append(.init(.bookmarks, .imported(0, skipped: empty.skipped)))
                            progress?(.finished(.category(.bookmarks), failed: false))
                        } else {
                            pendingBookmarks = tree
                        }
                    } catch {
                        rows.append(.init(.bookmarks, .failed(error.localizedDescription)))
                        progress?(.finished(.category(.bookmarks), failed: true))
                    }
                }
                if pendingBookmarks != nil
                    || profile.hasData(categories.filter { $0 != .bookmarks }, extensionIDs: selectionIDs)
                {
                    do {
                        try validateArcImport(categories)
                        target = try prepareBrowserImport(
                            organization: nil, profiles: [(id: profile.id, name: profile.name)], includingSpaces: false
                        )[profile.id]
                        if let target {
                            report.destinationProfiles.append(target.profile)
                            report.profilesCreated += 1
                        }
                    } catch {
                        report.failure = error.localizedDescription
                        return report
                    }
                }
            }
            guard let target else {
                if !rows.isEmpty { report.profiles.append(.init(id: profile.id, name: profile.name, rows: rows)) }
                continue
            }
            for category in categories where category != .spaces {
                if category == .bookmarks && deferBookmarks && pendingBookmarks == nil { continue }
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
                if category != .bookmarks || !deferBookmarks { progress?(.started(.category(category))) }
                var failures = [BrowserImportReport.Row]()
                do {
                    let imported: Int, skipped: Int
                    var detail: String?
                    switch category {
                    case .spaces, .extensions: continue
                    case .bookmarks:
                        let bookmarks: BookmarkImport
                        if let pendingBookmarks {
                            bookmarks = pendingBookmarks
                            failures = chrome?.failures.map(\.failure) ?? []
                        } else {
                            bookmarks = try await Task.detached(priority: .userInitiated) {
                                try source.readBookmarks(file)
                            }.value
                        }
                        let previous = Set(workspace.spaces.flatMap { $0.tabs.map(\.id) })
                        let summary = try importBookmarks(bookmarks, into: target.space)
                        let added = Set(workspace.spaces.first { $0.id == target.space }?.tabs.map(\.id) ?? [])
                            .subtracting(previous)
                        faviconBudget -= try await importFavicons(
                            profile.favicons, profile: target.profile, tabs: added, byteLimit: faviconBudget)
                        imported = summary.pins
                        skipped = summary.skipped
                        detail = summary.duplicateDetail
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
                    let title = category == .bookmarks ? chrome?.importedTitle : nil
                    rows.append(.init(category, .imported(imported, skipped: skipped), title: title, detail: detail))
                } catch {
                    rows.append(.init(category, .failed(error.localizedDescription)))
                }
                rows += failures
                progress?(.finished(.category(category), failed: rows.last?.failed == true))
            }
            if !rows.isEmpty {
                report.profiles.append(.init(id: profile.id, name: profile.name, rows: rows))
            }
        }
        return report
    }
}
