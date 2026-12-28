import Foundation

/// Snapshot rendered by both clients. Essentials never inflate the pin count.
package struct BrowserSpaceCounts {
    package let essentials: Int
    package let pins: Int
    package let tabs: Int
    package let folders: Int

    package init(_ space: AvenSpace) {
        essentials = space.tabs.filter(\.isEssential).count
        pins = space.tabs.filter { $0.pinned && !$0.isEssential }.count
        tabs = space.tabs.filter { !$0.pinned }.count
        folders = space.folders.count
    }
}

/// Detached additions. Each source file gets its own profile namespace, even when
/// two Zen sessions use the same container IDs. No destination exists until consent.
package struct BrowserImportBatch {
    package struct NoPins: Error {
        package let skipped: Int
    }

    package enum Format: Int32 {
        case chromium, opera, zen, arc, dia, database, databaseWithVisits
        case firefox = 7
        case chromiumTabs = 8
    }
    private var importingChromiumTabs = false

    package private(set) var firefoxOnly = false
    package private(set) var canReuseFirefoxProfile = false
    package private(set) var firefoxDestination: FirefoxDestination?

    /// Existing profiles receive new Spaces. The selected Space is an ownership
    /// check, never a destination for merging or replacing tabs.
    package struct FirefoxDestination {
        let space: UUID
        let spaceName: String
        let profile: UUID
        package let profileName: String

        func available(in workspace: Workspace) -> Bool {
            workspace.spaces.contains {
                $0.id == space && $0.name == spaceName && $0.profileID == profile && $0.protection == nil
            } && workspace.profiles.contains { $0.id == profile && $0.name == profileName }
                && workspace.canUseProfile(profile, inSpace: space)
        }
    }

    package mutating func assignFirefoxProfile(space: UUID, profile: UUID, in workspace: Workspace) -> Bool {
        guard canReuseFirefoxProfile, let owner = workspace.spaces.first(where: { $0.id == space }),
            let destination = workspace.profiles.first(where: { $0.id == profile })
        else { return false }
        let target = FirefoxDestination(
            space: space, spaceName: owner.name, profile: profile, profileName: destination.name)
        guard target.available(in: workspace) else { return false }
        for index in spaces.indices { spaces[index].profileID = profile }
        profiles.removeAll()
        firefoxDestination = target
        canReuseFirefoxProfile = false
        return true
    }

    package private(set) var profiles = [AvenProfile]()
    package private(set) var spaces = [AvenSpace]()
    package private(set) var duplicates = 0
    package private(set) var skipped = 0
    private var fallbackGroupSpaces = [Set<UUID>]()
    private var archived = [AvenTab]()
    package private(set) var excess = 0

    package var archiveCount: Int { archived.count }
    package var splitCounts: (preserved: Int, separate: Int) {
        var preserved = 0
        for space in spaces where !excludedSpaces.contains(space.id) {
            preserved += space.splits.count
        }
        let separate = fallbackGroupSpaces.lazy.filter { !$0.isSubset(of: excludedSpaces) }.count
        return (preserved, separate)
    }

    package init?(archive: BookmarkImport) {
        let plan = archive.archivePlan()
        guard !plan.tabs.isEmpty else { return nil }
        let profile = AvenProfile(name: "Arc archive")
        profiles = [profile]
        spaces = [AvenSpace(name: profile.name, profileID: profile.id)]
        archived = plan.tabs
        duplicates = plan.duplicates
        skipped = plan.skipped
        excess = plan.excess
    }

    package func archivedTabs(now: Date = Date()) -> [ArchivedTab] {
        guard let space = spaces.first else { return [] }
        return archived.map { ArchivedTab(tab: $0, spaceID: space.id, profileID: space.profileID, closedAt: now) }
    }

    // One selected source at a time. Site icons must never match by URL
    // across different source profiles. A Zen database belongs to context 0.
    package private(set) var bookmarkSummary: BookmarkImport.Summary?
    package private(set) var historyDestination: UUID?
    package private(set) var historyProfiles = Set<UUID>()
    package private(set) var iconTargets = [String: [(Int, Int)]]()
    private var iconBytes = 0

    // A Dia export is a single-source import. Keep the original identities
    // through review, even when two links have identical titles and URLs.
    package private(set) var diaLayout: BrowserOrganizationImport?

    // Only a standalone organization export can be narrowed after scanning.
    // Keep the complete ordered draft so Back and reselect never need another read.
    package private(set) var allowsSpaceSelection = false
    package private(set) var excludedSpaces = Set<UUID>()

    package mutating func selectSpace(_ position: Int, included: Bool) -> Bool {
        guard allowsSpaceSelection, (-1...spaces.count).contains(position) else { return false }
        if position < 0 {
            excludedSpaces = included ? [] : Set(spaces.map(\.id))
        } else if position > 0 {
            let id = spaces[position - 1].id
            if included {
                excludedSpaces.remove(id)
            } else {
                excludedSpaces.insert(id)
            }
        }
        return true
    }

    package var selectedProfiles: [AvenProfile] {
        guard !excludedSpaces.isEmpty else { return profiles }
        var owners = Set<UUID>()
        for space in spaces where !excludedSpaces.contains(space.id) {
            owners.insert(space.profileID)
            // Zen tabs can use a different container from the Space.
            owners.formUnion(space.tabs.compactMap(\.profileID))
        }
        return profiles.filter { owners.contains($0.id) }
    }

    package var selectedDiaReview: DiaPinReview? {
        guard var layout = diaLayout else { return nil }
        layout.spaces = zip(spaces, layout.spaces).compactMap { excludedSpaces.contains($0.id) ? nil : $1 }
        return DiaPinReview(layout)
    }

    package func spacesForImport(pinning selection: Set<UUID>) -> [AvenSpace] {
        applyingPins(selection).filter { !excludedSpaces.contains($0.id) }
    }

    private func applyingPins(_ selection: Set<UUID>) -> [AvenSpace] {
        guard let diaLayout, !selection.isEmpty else { return spaces }
        let source = DiaPinReview.applying(selection, to: diaLayout)
        // OrganizationImport remaps IDs one-to-one without reordering rows.
        // Keep the reviewed destinations, folder bindings and any site icons.
        var result = spaces
        for (i, item) in source.spaces.enumerated() {
            var tabs = result[i].tabs
            for (j, tab) in item.space.tabs.enumerated() where selection.contains(tab.id) {
                tabs[j].pinned = tab.pinned
                tabs[j].pinnedURL = tab.pinnedURL
                tabs[j].pinnedTitle = tab.pinnedTitle
            }
            result[i].tabs = tabs
        }
        return result
    }

    /// Rebind only the destinations of a detached Dia export. Selecting the
    /// same source twice shares one fresh profile, never an existing one.
    /// No other data categories are selected by this desktop import.
    package func assigningDiaProfiles(
        _ choices: [UUID: String], review: DiaProfileReview, in workspace: Workspace
    ) -> Self? {
        guard let diaLayout, review.validated(choices) == choices,
            !review.destinations(choices, selectedSources: []).exceedsLimit
        else { return nil }
        let bound = review.applying(choices, to: diaLayout)
        var result = self
        result.profiles = []
        var names = Set(workspace.profiles.map { $0.name.lowercased() })
        var destinations = [String: UUID]()
        for (index, item) in bound.spaces.enumerated() {
            if let id = destinations[item.profile] {
                result.spaces[index].profileID = id
                continue
            }
            let label = review.options.first { $0.id == item.profile }?.name ?? "Dia — \(item.space.name)"
            let profile = AvenProfile(name: Self.reserve(label, in: &names))
            result.profiles.append(profile)
            destinations[item.profile] = profile.id
            result.spaces[index].profileID = profile.id
        }
        return result
    }

    package init() {}

    package mutating func attachIcon(_ png: Data, to address: String) -> Bool {
        guard let matches = iconTargets[address], png.count <= 65_536,
            png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
            iconBytes + png.count * matches.count <= 8 * 1024 * 1024
        else { return false }
        iconTargets[address] = nil
        iconBytes += png.count * matches.count
        for (space, tab) in matches { spaces[space].tabs[tab].faviconData = png }
        return true
    }

    /// Number repeated imports before review. Keep organization titles separate
    /// from Space names synthesized directly from the source profile label.
    package mutating func prepareNames(in workspace: Workspace) {
        var names = Set(workspace.profiles.map { $0.name.lowercased() })
        for index in profiles.indices {
            let original = profiles[index]
            let label = Self.reserve(original.name, in: &names)
            guard original.name != label else { continue }
            profiles[index].name = label
            for i in spaces.indices where spaces[i].profileID == original.id && spaces[i].name == original.name {
                spaces[i].name = label
            }
        }
    }

    private static func reserve(_ source: String, in names: inout Set<String>) -> String {
        var label = source
        var index = 1
        while !names.insert(label.lowercased()).inserted {
            index += 1
            label = "\(source) (\(index))"
        }
        return label
    }

    package func canAppend(to workspace: Workspace) -> Bool {
        if let firefoxDestination { return firefoxDestination.available(in: workspace) }
        let names = Set(workspace.profiles.map { $0.name.lowercased() })
        guard excludedSpaces.count < spaces.count else { return false }
        return selectedProfiles.allSatisfy { !names.contains($0.name.lowercased()) }
    }

    package mutating func add(
        format: Format, name: String, data: Data, preferences: Data? = nil, containers: Data? = nil,
        gecko: BookmarkImport? = nil
    ) throws {
        guard archived.isEmpty, spaces.isEmpty || importingChromiumTabs == (format == .chromiumTabs)
        else { throw WorkspaceMigrationError.invalidBookmarks }
        guard data.count <= BookmarkImport.maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
        guard name.utf8.count <= 4096, !name.isEmpty,
            firefoxDestination == nil, spaces.isEmpty || firefoxOnly == (format == .firefox)
        else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        let layout: BrowserOrganizationImport?
        let sources: [(id: String, name: String)]
        var bookmarks: BookmarkImport?
        switch format {
        case .chromiumTabs:
            guard preferences == nil, containers == nil, gecko == nil else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            layout = try ChromiumSessionImport.read(data)
            sources = [("regular", name)]
        case .database, .databaseWithVisits:
            // The desktop reader confirmed detached bookmarks or selected
            // history before requesting a database-only destination.
            layout = nil
            sources = [(name, name)]
            bookmarks = gecko
        case .chromium, .opera:
            layout = nil
            sources = [(name, name)]
            bookmarks = try .chromium(data, opera: format == .opera)
        case .firefox:
            guard preferences == nil, gecko == nil else { throw WorkspaceMigrationError.invalidBookmarks }
            var windows = try FirefoxSessionImport(data: data).organization
            for i in windows.spaces.indices {
                windows.spaces[i].space.name = "\(name) · \(windows.spaces[i].space.name)"
            }
            layout = windows
            let names = ZenSessionImport.containerNames(containers)
            sources = windows.profileIDs.map { id in
                let label = id == "0" ? "Default" : names[Int(id) ?? -1] ?? "Container \(id)"
                return (id, "\(name) · \(label)")
            }
        case .zen:
            let session: ZenSessionImport
            do {
                session = try ZenSessionImport(
                    data: data, containerSpecificEssentials: ZenSessionImport.separateEssentials(preferences),
                    preservingSplits: true)
            } catch WorkspaceMigrationError.oversizedFile {
                throw WorkspaceMigrationError.oversizedFile
            } catch {
                // Only a missing or unreadable current session can use a clean backup.
                throw WorkspaceMigrationError.unreadableFile
            }
            layout = session.organization
            let names = ZenSessionImport.containerNames(containers)
            bookmarks = gecko
            sources = session.contexts.union([0]).sorted().map { context in
                let label = names[context] ?? (context == 0 ? "Default" : "Container \(context)")
                return (String(context), "\(name) · \(label)")
            }
        case .arc:
            let sidebar = try ArcSidebarImport(data: data, preservingSplits: true)
            layout = sidebar.layout
            sources = sidebar.profileIDs.map { id in
                let label = id.hasPrefix("Unassigned ") ? sidebar.profileName(id) ?? "Separate profile" : id
                return (id, "Arc — \(label)")
            }
        case .dia:
            let dia = try DiaMarkdownImport(data: data)
            layout = dia.layout
            sources = dia.layout.spaces.map { ($0.profile, "Dia — \($0.space.name)") }
        }
        if layout == nil, format != .databaseWithVisits, let empty = bookmarks?.emptySummary {
            throw NoPins(skipped: empty.skipped)
        }
        guard profiles.count + sources.count <= 256 else { throw WorkspaceMigrationError.oversizedFile }
        guard !sources.isEmpty, Set(sources.map(\.id)).count == sources.count else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        // Display names can coincide, even for distinct container/profile IDs.
        // Disambiguate the actual additions so review and saved names always agree.
        var names = Set(profiles.map { $0.name.lowercased() })
        let distinct = sources.map { source in
            (id: source.id, name: Self.reserve(source.name, in: &names))
        }
        var additions = BrowserOrganizationImport.additions(
            organization: layout, profiles: distinct, includingSpaces: true)
        var summary: BookmarkImport.Summary?
        if let bookmarks {
            guard let profile = format == .zen ? additions.destinations["0"] : additions.profiles.first?.id,
                let index = additions.spaces.firstIndex(where: { $0.profileID == profile })
            else { throw WorkspaceMigrationError.invalidBookmarks }
            summary = bookmarks.addPins(to: &additions.spaces[index])
        }
        guard spaces.count + additions.spaces.count <= 256,
            (spaces + additions.spaces).reduce(0, { $0 + $1.tabs.count }) <= 20_000,
            (spaces + additions.spaces).reduce(0, { $0 + $1.folders.count }) <= 20_000
        else { throw WorkspaceMigrationError.oversizedFile }
        guard layout != nil || format == .databaseWithVisits || (summary?.pins ?? 0) > 0,
            additions.profiles.allSatisfy({ !$0.name.contains("\0") }),
            additions.spaces.allSatisfy({ space in
                !space.name.utf8.contains(0) && space.folders.allSatisfy { !$0.name.utf8.contains(0) }
                    && space.tabs.allSatisfy { tab in
                        ![tab.title, tab.pinnedTitle, tab.customTitle].contains { $0?.utf8.contains(0) == true }
                    }
            })
        else { throw WorkspaceMigrationError.invalidBookmarks }
        switch format {
        case .chromium, .opera, .database, .databaseWithVisits: historyDestination = additions.profiles.first?.id
        case .zen: historyDestination = additions.destinations["0"]
        case .dia, .arc, .firefox, .chromiumTabs: historyDestination = nil
        }
        bookmarkSummary = summary
        if let historyDestination { historyProfiles.insert(historyDestination) }
        iconTargets.removeAll()
        importingChromiumTabs = format == .chromiumTabs
        for (index, space) in additions.spaces.enumerated() where format != .firefox && !importingChromiumTabs {
            for (tabIndex, tab) in space.tabs.enumerated() {
                let address = tab.pinnedURL ?? tab.url
                guard ["https", "http"].contains(address.scheme?.lowercased() ?? "") else { continue }
                iconTargets[address.absoluteString, default: []].append((spaces.count + index, tabIndex))
            }
        }
        firefoxOnly = format == .firefox
        canReuseFirefoxProfile = firefoxOnly && spaces.isEmpty && sources.map(\.id) == ["0"]
        allowsSpaceSelection = !firefoxOnly && !importingChromiumTabs && spaces.isEmpty && layout != nil && gecko == nil
        diaLayout = format == .dia && spaces.isEmpty ? layout : nil
        if let layout {
            // A partial group can have eligible pages in several Spaces.
            // Its ID is meaningful only within the file currently being added.
            var affected = [String: Set<UUID>]()
            for (source, destination) in zip(layout.spaces, additions.spaces) {
                for group in source.separateGroups { affected[group, default: []].insert(destination.id) }
            }
            fallbackGroupSpaces += affected.values
        }
        profiles += additions.profiles
        spaces += additions.spaces
        duplicates += summary?.duplicates ?? 0
        skipped += (layout?.skipped ?? 0) + (summary?.skipped ?? 0)
    }
}
