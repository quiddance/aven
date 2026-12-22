import AvenCore
import Foundation

public struct ZenBrowserImport: Sendable {
    public struct Profile: Identifiable, Sendable {
        public let id: String
        public let name: String
        let context: Int
        let files: [LocalBrowserImport.Category: URL]
        let favicons: BrowserFaviconImport?
    }

    public let profiles: [Profile]
    public let organizationIssue: String?
    package let organization: BrowserOrganizationImport?
    public var categories: [LocalBrowserImport.Category] {
        LocalBrowserImport.Category.allCases.filter { category in
            category == .spaces ? organization != nil : profiles.contains { $0.files[category] != nil }
        }
    }

    init(root: URL?, layout: BrowserFolderLayout, includeProfileData: Bool, scan: BrowserImportScan) {
        let candidates: [URL]
        if layout == .profile {
            candidates = [root].compactMap { $0 }
        } else {
            let folders = layout == .profiles ? root : root.flatMap { scan.directory(in: $0, named: "Profiles") }
            candidates =
                folders.map { scan.subdirectories(in: $0) }?.sorted {
                    $0.lastPathComponent < $1.lastPathComponent
                } ?? []
        }
        if candidates.isEmpty { scan.issues.insert(.unsupportedLayout) }
        guard candidates.count <= 256 else {
            scan.issues.insert(.tooManyProfiles)
            profiles = []; organization = nil
            organizationIssue = "Too many Zen profiles were found. Import a browser export file instead."
            return
        }
        var profiles = [Profile](), layouts = [BrowserOrganizationImport.Space](), skipped = 0, issues = [String]()
        let names = layout == .data ? root.map { Self.profileNames($0, scan: scan) } ?? [:] : [:]
        for directory in candidates {
            let key = directory.lastPathComponent
            var session: ZenSessionImport?
            let prefs =
                scan.read(in: directory, named: "prefs.js", limit: 4 * 1024 * 1024)
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let separate =
                prefs.range(
                    of: #"user_pref\("zen\.workspaces\.separate-essentials",\s*true\s*\)"#, options: .regularExpression)
                != nil
            // Prefer the saved session, then Zen's clean backup. Never combine different generations.
            for name in ["zen-sessions.jsonlz4", "zen-sessions-backup/clean.jsonlz4"] {
                guard
                    let data = scan.read(in: directory, named: name, limit: 16 * 1024 * 1024)
                else { continue }
                if let parsed = try? ZenSessionImport(data: data, containerSpecificEssentials: separate) {
                    session = parsed
                    break
                }
                scan.issues.insert(.unreadable)
            }
            if let session {
                skipped += session.organization.skipped
                layouts += session.organization.spaces.map { imported in
                    .init(
                        space: imported.space, profile: "\(key)/\(imported.profile)",
                        tabProfiles: imported.tabProfiles.mapValues { "\(key)/\($0)" })
                }
            } else {
                issues.append(key)
            }
            let containers = Self.containers(directory, scan: scan)
            let contexts = (session?.contexts ?? []).union(containers.keys).union([0]).sorted()
            let places = scan.file(in: directory, named: "places.sqlite", limit: 512 * 1024 * 1024)
            let cookies =
                includeProfileData
                ? scan.file(in: directory, named: "cookies.sqlite", limit: 512 * 1024 * 1024) : nil
            for context in contexts {
                var files = [LocalBrowserImport.Category: URL]()
                // Gecko history and bookmarks belong to the whole source profile, not an individual container.
                if context == 0 {
                    files[.bookmarks] = places
                    if includeProfileData { files[.history] = places }
                }
                files[.cookies] = cookies
                profiles.append(
                    .init(
                        id: "\(key)/\(context)",
                        name:
                            "Zen — \(names[key] ?? key) · \(containers[context] ?? (context == 0 ? "Default" : "Container \(context)"))",
                        context: context, files: files,
                        favicons: BrowserFaviconImport.discover(in: directory, format: .gecko)))
            }
        }
        guard profiles.count <= 256, layouts.count <= 256 else {
            scan.issues.insert(.tooManyProfiles)
            self.profiles = []; organization = nil
            organizationIssue = "Too many Zen containers or Spaces were found. Import a browser export file instead."
            return
        }
        self.profiles = profiles
        organization = layouts.isEmpty ? nil : .init(spaces: layouts, skipped: skipped)
        organizationIssue =
            issues.isEmpty
            ? nil
            : "Some Zen layouts couldn’t be read. Quit Zen and try again. Current Zen saved sessions are supported; bookmarks and history remain available."
    }

    private static func containers(_ directory: URL, scan: BrowserImportScan) -> [Int: String] {
        guard
            let data = scan.read(in: directory, named: "containers.json", limit: 1024 * 1024),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let identities = json["identities"] as? [[String: Any]], identities.count <= 256
        else { return [:] }
        var result = [Int: String]()
        for identity in identities where identity["public"] as? Bool == true {
            guard let id = identity["userContextId"] as? Int, (1...1_000_000).contains(id) else { continue }
            let name = String((identity["name"] as? String ?? "Container \(id)").prefix(256))
            result[id] = name
        }
        return result
    }

    private static func profileNames(_ root: URL, scan: BrowserImportScan) -> [String: String] {
        guard let data = scan.read(in: root, named: "profiles.ini", limit: 256 * 1024),
            let text = String(data: data, encoding: .utf8)
        else { return [:] }
        var sections = [[String: String]](), current = [String: String]()
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") { sections.append(current); current = [:]; continue }
            let pair = line.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { current[String(pair[0])] = String(pair[1]) }
        }
        sections.append(current)
        var result = [String: String]()
        for section in sections where section["IsRelative"] == "1" {
            guard let path = section["Path"], path.hasPrefix("Profiles/"), let name = section["Name"] else { continue }
            let key = String(path.dropFirst(9))
            if ArcSidebarImport.validProfileDirectory(key) { result[key] = String(name.prefix(256)) }
        }
        return result
    }
}

extension AvenStore {
    public func importZen(
        _ source: ZenBrowserImport, categories selection: [LocalBrowserImport.Category],
        progress: BrowserImportObserver? = nil
    ) async
        -> BrowserImportReport
    {
        var report = BrowserImportReport(source: "Zen")
        let categories = BrowserImportCategory.selected(selection, available: source.categories)
        guard !categories.isEmpty else { return report }
        let profiles = source.profiles.filter { profile in
            categories.contains(.spaces) && source.organization?.profileIDs.contains(profile.id) == true
                || categories.contains { profile.files[$0] != nil }
        }
        let destinations: [String: (profile: UUID, space: UUID)]
        if categories.contains(.spaces) { progress?(.started(.category(.spaces))) }
        do {
            try validateArcImport(categories)
            destinations = try prepareBrowserImport(
                organization: source.organization,
                profiles: profiles.map { ($0.id, $0.name) }, includingSpaces: categories.contains(.spaces))
        } catch {
            report.failure = error.localizedDescription; return report
        }
        report.profilesCreated = destinations.count
        var faviconBudget = 8 * 1024 * 1024
        report.destinationProfiles = destinations.values.map(\.profile)
        if categories.contains(.spaces), let organization = source.organization {
            let tabs = Set(
                workspace.spaces.filter { space in destinations.values.contains { $0.profile == space.profileID } }
                    .flatMap { $0.tabs.map(\.id) })
            for profile in profiles {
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
                        tabs: organization.spaces.reduce(0) { $0 + $1.space.tabs.count }, skipped: organization.skipped)
                ))
            progress?(.finished(.category(.spaces), failed: false))
        }
        for profile in profiles {
            guard let target = destinations[profile.id] else { continue }
            var rows = [BrowserImportReport.Row]()
            for category in categories {
                guard let file = profile.files[category] else { continue }
                progress?(.started(.category(category)))
                do {
                    let imported: Int, skipped: Int
                    switch category {
                    case .bookmarks:
                        let bookmarks = try await Task.detached(priority: .userInitiated) {
                            try LocalBrowserImport.geckoBookmarks(file)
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
                    case .cookies:
                        let cookies = try await Task.detached(priority: .userInitiated) {
                            try BrowserCookieImport(file: file, live: true, geckoContext: profile.context)
                        }.value
                        let summary = try await importCookies(cookies, into: target.profile)
                        imported = summary.imported; skipped = summary.skipped
                    case .spaces, .passwords, .extensions: continue
                    }
                    rows.append(.init(category, .imported(imported, skipped: skipped)))
                } catch { rows.append(.init(category, .failed(error.localizedDescription))) }
                progress?(.finished(.category(category), failed: rows.last?.failed == true))
            }
            if !rows.isEmpty { report.profiles.append(.init(id: profile.id, name: profile.name, rows: rows)) }
        }
        return report
    }
}
