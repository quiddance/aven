import Foundation

// Arc user-data compatibility informed by the MIT-licensed arc-export and Arc to Zen importers.
// Sources, versions and notices: docs/ARC_IMPORT.md and Arc-Import-LICENSE.txt.
public struct ArcSidebarImport: Sendable {
    private typealias SourceSpace = BrowserOrganizationImport.Space

    private let spaces: [SourceSpace]
    public let skipped: Int
    public var spaceCount: Int { spaces.count }
    public var tabCount: Int { spaces.reduce(0) { $0 + $1.space.tabs.count } }
    package var profileIDs: [String] { Array(Set(spaces.map(\.profile))).sorted() }
    public var hasUnassignedProfiles: Bool { spaces.contains { $0.profile.hasPrefix("Unassigned ") } }
    package func profileName(_ id: String) -> String? { spaces.first { $0.profile == id }?.space.name }

    package init(data: Data, windowData: Data? = nil, preservingSplits: Bool = false) throws {
        guard data.count <= 16 * 1024 * 1024 else { throw WorkspaceMigrationError.oversizedFile }
        let expanded = Self.expandedFolders(windowData)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let sidebar = root["sidebar"] as? [String: Any],
            let containers = sidebar["containers"] as? [Any],
            let local = containers.compactMap({ $0 as? [String: Any] }).first(where: {
                $0["items"] != nil && $0["spaces"] != nil
            })
        else { throw WorkspaceMigrationError.invalidBookmarks }
        let orderedItems = try Self.records(local["items"], maximum: 20_000)
        let orderedSpaces = try Self.records(local["spaces"], maximum: 256)
        let items = Dictionary(uniqueKeysWithValues: orderedItems)
        let sync = (root["firebaseSyncState"] as? [String: Any])?["syncData"] as? [String: Any]
        let metadata = try Self.records(sync?["spaceModels"] ?? [], maximum: 256)
        let metadataByID = Dictionary(uniqueKeysWithValues: metadata)
        var children = [String: [String]]()
        for (id, item) in orderedItems {
            if let parent = item["parentID"] as? String { children[parent, default: []].append(id) }
        }
        func childIDs(_ id: String) throws -> [String] {
            guard let explicit = items[id]?["childrenIds"] else { return children[id] ?? [] }
            guard let ids = explicit as? [String], ids.count <= 20_000 else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            return ids
        }
        var skipped = 0
        var separateGroups = Set<String>()
        func splitMarker(_ id: String) -> Any? {
            guard preservingSplits, let data = items[id]?["data"] as? [String: Any] else { return nil }
            return data["splitView"]
        }
        func completedSpace(_ space: AvenSpace, _ profile: String) -> SourceSpace {
            var row = SourceSpace(space: space, profile: profile)
            row.separateGroups = separateGroups
            separateGroups = []
            return row
        }
        func fill(_ rootID: String, in space: inout AvenSpace, pinned: Bool, essential: Bool = false) throws {
            var visited = Set<String>()
            var roots = space.pinnedOrder ?? []
            var nested = space.nestedOrder ?? []
            space.pinnedOrder = nil
            space.nestedOrder = nil
            func record(_ item: AvenSpace.PinnedItem, in parent: UUID?) {
                if parent == nil { roots.append(item) } else { nested.append(item) }
            }
            var essentialCount = space.tabs.filter(\.isEssential).count
            func visit(_ id: String, parent: String, path: [String], folderID: UUID?, ancestors: Set<String>) throws {
                guard !ancestors.contains(id), ancestors.count < 32 else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                guard visited.insert(id).inserted else { return }
                guard let item = items[id] else { skipped += 1; return }
                if let recordedParent = item["parentID"] as? String, recordedParent != parent {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                let payload = item["data"] as? [String: Any] ?? [:]
                if let list = payload["list"] as? [String: Any],
                    list["automaticLiveFolderData"] as? [String: Any] != nil
                {
                    skipped += 1; return
                }
                if let tab = payload["tab"] as? [String: Any] {
                    if tab["liveItemID"] as? [String: Any] != nil { skipped += 1; return }
                    guard let address = tab["savedURL"] as? String, let url = Self.webURL(address) else {
                        skipped += 1; return
                    }
                    let title = Self.label(item["title"] as? String ?? tab["savedTitle"] as? String ?? "")
                    var imported = AvenTab(url: url, title: title.isEmpty ? url.host ?? address : title, pinned: pinned)
                    imported.essential = folderID == nil && essential && essentialCount < AvenSpace.essentialsLimit
                    if imported.isEssential { essentialCount += 1 }
                    imported.folderID = folderID
                    space.tabs.append(imported)
                    if pinned && !imported.isEssential { record(.tab(imported.id), in: folderID) }
                } else {
                    let isFolder = payload["list"] != nil
                    let nextPath = isFolder && pinned ? path + [Self.label(item["title"] as? String ?? "Folder")] : path
                    var nextFolder = folderID
                    if isFolder, pinned {
                        let name = nextPath.joined(separator: " › ")
                        guard name.utf8.count <= 4096 else { throw WorkspaceMigrationError.oversizedFile }
                        var folder = AvenFolder(name: nextPath.last ?? "Folder")
                        folder.parentID = folderID
                        record(.folder(folder.id), in: folderID)
                        folder.collapsed = !expanded.contains(id)
                        space.folders.append(folder)
                        nextFolder = folder.id
                    }
                    let children = try childIDs(id)
                    let start = space.tabs.count
                    for child in children {
                        try visit(
                            child, parent: id, path: nextPath, folderID: nextFolder, ancestors: ancestors.union([id]))
                    }
                    if let marker = splitMarker(id) {
                        if let attributes = marker as? [String: Any], !isFolder, !essential,
                            !ancestors.contains(where: { splitMarker($0) != nil }),
                            (2...SplitLayout.limit).contains(children.count),
                            children.allSatisfy({ child in
                                let data = items[child]?["data"] as? [String: Any]
                                return data?["tab"] != nil && splitMarker(child) == nil
                            }),
                            let split = BrowserOrganizationImport.split(
                                Array(space.tabs[start...]), expected: children.count, layout: attributes["layout"])
                        {
                            space.splits.append(split)
                        } else {
                            separateGroups.insert(id)
                        }
                    }
                }
                guard space.tabs.count <= 20_000 else { throw WorkspaceMigrationError.oversizedFile }
            }
            for child in try childIDs(rootID) {
                try visit(child, parent: rootID, path: [], folderID: nil, ancestors: [rootID])
            }
            if !roots.isEmpty { space.pinnedOrder = roots }
            if !nested.isEmpty { space.nestedOrder = nested }
        }
        var favorites = [String: [String]]()
        for (id, item) in orderedItems {
            let payload = item["data"] as? [String: Any]
            let container = payload?["itemContainer"] as? [String: Any]
            let type = container?["containerType"] as? [String: Any]
            if let top = type?["topApps"] as? [String: Any] {
                let key = Self.profile(top["_0"]) ?? "Unassigned Favorites \(id)"
                favorites[key, default: []].append(id)
            }
        }
        var result = [SourceSpace]()
        var rootOwners = [String: String]()
        for (id, localInfo) in orderedSpaces {
            let stored = metadataByID[id]?["value"] as? [String: Any] ?? [:]
            let info = stored.merging(localInfo) { _, local in local }
            let profile =
                Self.profile(info["profile"])
                ?? (id == "thebrowser.company.defaultPersonalSpaceID" ? "Default" : "Unassigned Space \(id)")
            let fallback = id == "thebrowser.company.defaultPersonalSpaceID" ? "Personal" : "Space \(result.count + 1)"
            let name = Self.label(info["title"] as? String ?? fallback)
            var space = AvenSpace(name: name.isEmpty ? fallback : name, profileID: UUID())
            let custom = info["customInfo"] as? [String: Any]
            let icon = custom?["iconType"] as? [String: Any]
            let legacyEmoji = (icon?["emoji"] as? UInt32).flatMap(UnicodeScalar.init).map(String.init)
            space.symbol = SpaceSymbols.imported(
                icon?["emoji_v2"] as? String ?? icon?["icon"] as? String ?? legacyEmoji)
            for root in favorites[profile] ?? [] { try fill(root, in: &space, pinned: true, essential: true) }
            let sections = (info["containerIDs"] ?? info["newContainerIDs"]) as? [Any] ?? []
            guard sections.count <= 1024 else { throw WorkspaceMigrationError.oversizedFile }
            var pinned: Bool?
            for section in sections {
                if let marker = section as? String, ["pinned", "unpinned"].contains(marker) {
                    pinned = marker == "pinned"; continue
                }
                if let marker = section as? [String: Any], marker["pinned"] != nil || marker["unpinned"] != nil {
                    pinned = marker["pinned"] != nil; continue
                }
                guard let root = section as? String, let pinned else { continue }
                guard rootOwners[root] == nil || rootOwners[root] == profile else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                rootOwners[root] = profile
                try fill(root, in: &space, pinned: pinned)
            }
            result.append(completedSpace(space, profile))
        }
        for profile in favorites.keys.sorted() where !result.contains(where: { $0.profile == profile }) {
            var space = AvenSpace(name: "Arc Favorites", profileID: UUID())
            for root in favorites[profile] ?? [] { try fill(root, in: &space, pinned: true, essential: true) }
            result.append(completedSpace(space, profile))
        }
        guard !result.isEmpty, result.count <= 256,
            result.reduce(0, { $0 + $1.space.tabs.count }) <= 20_000
        else { throw WorkspaceMigrationError.invalidBookmarks }
        spaces = result
        self.skipped = skipped
    }

    package static func additions(
        organization: Self?, profiles source: [(id: String, name: String)], includingSpaces: Bool
    ) -> (profiles: [AvenProfile], spaces: [AvenSpace], destinations: [String: UUID]) {
        BrowserOrganizationImport.additions(
            organization: organization?.layout, profiles: source, includingSpaces: includingSpaces)
    }

    package var layout: BrowserOrganizationImport { .init(spaces: spaces, skipped: skipped) }

    package static func validProfileDirectory(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 256 && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }

    private static func expandedFolders(_ data: Data?) -> Set<String> {
        guard let data, data.count <= 16 * 1024 * 1024,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let windows = root["windows"] as? [[String: Any]], windows.count <= 256
        else { return [] }
        // Use the first saved regular window; peeked folders are temporary, not expanded.
        for window in windows {
            let standard = (window["style"] as? [String: Any])?["standard"] as? [String: Any]
            let context = standard?["sidebarContext"] as? [String: Any]
            guard context?["global"] as? [String: Any] != nil,
                let items = try? records(window["expandedItems"], maximum: 20_000)
            else { continue }
            return Set(items.filter { $0.1["expanded"] as? [String: Any] != nil }.map(\.0))
        }
        return []
    }

    private static func profile(_ value: Any?) -> String? {
        guard let profile = value as? [String: Any] else { return nil }
        if let tag = profile["default"] {
            guard profile["custom"] == nil else { return nil }
            if tag as? Bool == true || (tag as? [String: Any])?.isEmpty == true { return "Default" }
            return nil
        }
        let custom = (profile["custom"] as? [String: Any])?["_0"] as? [String: Any]
        guard let directory = custom?["directoryBasename"] as? String, validProfileDirectory(directory) else {
            return nil
        }
        return directory
    }

    private static func records(_ value: Any?, maximum: Int) throws -> [(String, [String: Any])] {
        guard let values = value as? [Any], values.count <= maximum * 2 else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        var records = [(String, [String: Any])](), seen = Set<String>(), index = 0
        while index < values.count {
            let id: String, record: [String: Any]
            if let key = values[index] as? String, index + 1 < values.count,
                let body = values[index + 1] as? [String: Any]
            {
                id = key; record = body; index += 2
            } else if let body = values[index] as? [String: Any], let key = body["id"] as? String {
                id = key; record = body; index += 1
            } else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            guard !id.isEmpty, id.utf8.count <= 512, seen.insert(id).inserted, records.count < maximum else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            records.append((id, record))
        }
        return records
    }

    package static func webURL(_ value: String) -> URL? {
        guard value.utf8.count <= 8192, let parts = URLComponents(string: value),
            ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
            parts.host?.isEmpty == false, parts.user == nil, parts.password == nil
        else { return nil }
        return parts.url
    }

    private static func label(_ value: String) -> String {
        String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
    }
}
