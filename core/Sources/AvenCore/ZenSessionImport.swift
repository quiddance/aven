#if canImport(CoreFoundation)
    import CoreFoundation
#endif
import Foundation

// Independently authored compatibility reader. Format/version references: docs/BROWSER_IMPORT.md.
package struct ZenSessionImport: Sendable {
    package let organization: BrowserOrganizationImport
    package var contexts: Set<Int> { Set(organization.profileIDs.compactMap(Int.init)) }

    package static func separateEssentials(_ data: Data?) -> Bool {
        guard let data, data.count <= 4 * 1024 * 1024, let prefs = String(data: data, encoding: .utf8) else {
            return false
        }
        return
            prefs.range(
                of: #"user_pref\("zen\.workspaces\.separate-essentials",\s*true\s*\)"#, options: .regularExpression)
            != nil
    }

    package static func containerNames(_ data: Data?) -> [Int: String] {
        guard let data, data.count <= 1024 * 1024,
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

    package init(data: Data, containerSpecificEssentials: Bool = false, preservingSplits: Bool = false) throws {
        let json = data.starts(with: Array("mozLz40\0".utf8)) ? try MozillaLZ4.decode(data) : data
        guard json.count <= 64 * 1024 * 1024 else { throw WorkspaceMigrationError.oversizedFile }
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any]
        else { throw WorkspaceMigrationError.invalidBookmarks }
        func records(_ key: String, maximum: Int) throws -> [[String: Any]] {
            if root[key] == nil && key != "spaces" { return [] }
            guard let rows = root[key] as? [[String: Any]] else { throw WorkspaceMigrationError.invalidBookmarks }
            guard rows.count <= maximum else { throw WorkspaceMigrationError.oversizedFile }
            return rows
        }
        let spaces = try records("spaces", maximum: 256)
        let spaceContexts = Set(spaces.compactMap { Self.context($0["containerTabId"]) })
        let tabs = try records("tabs", maximum: 20_000)
        let folders = try records("folders", maximum: 20_000)
        guard !spaces.isEmpty else { throw WorkspaceMigrationError.invalidBookmarks }
        var spaceIDs = Set<String>(), folderMap = [String: [String: Any]]()
        for folder in folders {
            guard let id = Self.id(folder["id"]), folderMap[id] == nil else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            folderMap[id] = folder
        }
        func ancestry(_ id: String) throws -> [String] {
            var path = [String](), next: String? = id
            while let key = next {
                guard path.count < 32, !path.contains(key), let folder = folderMap[key] else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                path.insert(key, at: 0)
                next = Self.id(folder["parentId"])
            }
            return path
        }
        var paths = [String: [String]]()
        for id in folderMap.keys { paths[id] = try ancestry(id) }
        let live = Set(
            paths.compactMap { id, path in
                path.contains { folderMap[$0]?["isLiveFolder"] as? Bool == true } ? id : nil
            })
        var seenTabs = Set<String>(), orderedTabs = [[String: Any]](), indices = [String: Int]()
        for tab in tabs {
            guard let id = Self.id(tab["zenSyncId"]) else { orderedTabs.append(tab); continue }
            if seenTabs.insert(id).inserted {
                indices[id] = orderedTabs.count
                orderedTabs.append(tab)
            } else if let index = indices[id] {
                let oldEntries = orderedTabs[index]["entries"] as? [[String: Any]] ?? []
                let entries = tab["entries"] as? [[String: Any]] ?? []
                let useful = entries.contains { ($0["url"] as? String).flatMap(ArcSidebarImport.webURL) != nil }
                let oldUseful = oldEntries.contains { ($0["url"] as? String).flatMap(ArcSidebarImport.webURL) != nil }
                if useful && (!oldUseful || tab["_zenIsActiveTab"] as? Bool == true) { orderedTabs[index] = tab }
            }
        }
        // Count original members before excluding private, invalid or
        // cross-workspace tabs. A partial group must not become a new split.
        var expected = [String: Int]()
        if preservingSplits {
            for tab in tabs {
                if let group = Self.id(tab["groupId"]) { expected[group, default: 0] += 1 }
            }
        }
        let parentsWithChildren = Set(folders.compactMap { Self.id($0["parentId"]) })
        var result = [BrowserOrganizationImport.Space](), skipped = 0
        for info in spaces {
            guard let id = Self.id(info["uuid"]), spaceIDs.insert(id).inserted,
                let context = Self.context(info["containerTabId"])
            else { throw WorkspaceMigrationError.invalidBookmarks }
            let profile = String(context)
            var space = AvenSpace(name: Self.label(info["name"], fallback: "Zen Space"), profileID: UUID())
            space.symbol = SpaceSymbols.imported(info["icon"] as? String)
            var folderIDs = [String: UUID](), tabProfiles = [UUID: String]()
            for folder in folders {
                guard let folderID = Self.id(folder["id"]), !live.contains(folderID),
                    folder["workspaceId"] as? String == id, folder["splitViewGroup"] as? Bool != true,
                    folder["pinned"] as? Bool != false
                else { continue }
                let path = paths[folderID] ?? []
                guard path.allSatisfy({ folderMap[$0]?["workspaceId"] as? String == id }) else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                let names = path.filter { folderMap[$0]?["splitViewGroup"] as? Bool != true }
                    .map { Self.label(folderMap[$0]?["name"], fallback: "Folder") }
                let name = names.joined(separator: " › ")
                guard name.utf8.count <= 4096 else { throw WorkspaceMigrationError.oversizedFile }
                var imported = AvenFolder(name: names.last ?? "Folder")
                imported.collapsed = folder["collapsed"] as? Bool ?? true
                folderIDs[folderID] = imported.id
                space.folders.append(imported)
            }
            // A child may precede its parent in the session. Skip non-folder split groups.
            let parents = Dictionary(
                uniqueKeysWithValues: folderIDs.compactMap { key, id -> (UUID, UUID)? in
                    guard let parent = paths[key]?.dropLast().reversed().compactMap({ folderIDs[$0] }).first else {
                        return nil
                    }
                    return (id, parent)
                })
            for index in space.folders.indices {
                space.folders[index].parentID = parents[space.folders[index].id]
            }
            var members = [String: [AvenTab]](), groupOrder = [String]()
            for tab in orderedTabs {
                let essential = tab["zenEssential"] as? Bool == true
                guard let tabContext = Self.context(tab["userContextId"]) else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                guard
                    essential
                        ? (!containerSpecificEssentials || tabContext == context
                            || (context == 0 && !spaceContexts.contains(tabContext)))
                        : tab["zenWorkspace"] as? String == id
                else {
                    continue
                }
                let group = Self.id(tab["groupId"])
                guard tab["zenIsEmpty"] as? Bool != true, tab["zenIsGlance"] as? Bool != true,
                    tab["isPrivate"] as? Bool != true, Self.id(tab["zenLiveFolderItemId"]) == nil,
                    group.map({ !live.contains($0) }) ?? true,
                    let entries = tab["entries"] as? [[String: Any]], entries.count <= 20_000,
                    let selected = Self.index(tab["index"], count: entries.count),
                    let address = entries[selected]["url"] as? String,
                    let url = ArcSidebarImport.webURL(address)
                else { skipped += 1; continue }
                let pinned = essential || tab["pinned"] as? Bool == true
                var imported = AvenTab(
                    url: url,
                    title: Self.label(
                        (tab["zenStaticLabel"] as? String) ?? (entries[selected]["title"] as? String),
                        fallback: url.host ?? address),
                    pinned: pinned)
                imported.essential = essential && space.tabs.filter(\.isEssential).count < AvenSpace.essentialsLimit
                if pinned, let initial = tab["_zenPinnedInitialState"] as? [String: Any],
                    let entry = initial["entry"] as? [String: Any],
                    let address = entry["url"] as? String, let pinnedURL = ArcSidebarImport.webURL(address)
                {
                    imported.pinnedURL = pinnedURL
                }
                if pinned, !imported.isEssential, let group {
                    imported.folderID = (paths[group] ?? [group]).reversed().compactMap { folderIDs[$0] }.first
                }
                if tabContext != context { tabProfiles[imported.id] = String(tabContext) }
                space.tabs.append(imported)
                if preservingSplits, !essential, let group, folderMap[group]?["splitViewGroup"] as? Bool == true {
                    if members[group] == nil { groupOrder.append(group) }
                    members[group, default: []].append(imported)
                }
            }
            guard result.reduce(0, { $0 + $1.space.tabs.count }) + space.tabs.count <= 20_000 else {
                throw WorkspaceMigrationError.oversizedFile
            }
            var row = BrowserOrganizationImport.Space(space: space, profile: profile, tabProfiles: tabProfiles)
            // Use the source tab order, including within each group.
            for group in groupOrder {
                guard let panes = members[group], let folder = folderMap[group]
                else { continue }
                if !parentsWithChildren.contains(group),
                    (paths[group] ?? []).allSatisfy({ folderMap[$0]?["workspaceId"] as? String == id }),
                    (paths[group] ?? []).dropLast().allSatisfy({ folderMap[$0]?["splitViewGroup"] as? Bool != true }),
                    let split = BrowserOrganizationImport.split(
                        panes, expected: expected[group] ?? 0, layout: folder["layout"], profiles: tabProfiles)
                {
                    row.space.splits.append(split)
                } else {
                    row.separateGroups.insert(group)
                }
            }
            result.append(row)
        }
        let unassigned = orderedTabs.filter {
            $0["zenEssential"] as? Bool != true && !spaceIDs.contains($0["zenWorkspace"] as? String ?? "")
        }.count
        organization = .init(spaces: result, skipped: skipped + live.count + unassigned)
    }

    private static func id(_ value: Any?) -> String? {
        guard let value = value as? String, !value.isEmpty, value.utf8.count <= 512 else { return nil }
        return value
    }

    private static func context(_ value: Any?) -> Int? {
        guard let value, !(value is NSNull) else { return 0 }
        guard let number = value as? NSNumber,
            number.doubleValue.rounded(.towardZero) == number.doubleValue,
            (0.0...1_000_000.0).contains(number.doubleValue)
        else { return nil }
        #if canImport(CoreFoundation)
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        #else
            // Typed JSON decoding rejects Boolean NSNumber values without CoreFoundation type IDs.
            guard let json = try? JSONSerialization.data(withJSONObject: [number]),
                (try? JSONDecoder().decode([Int].self, from: json))?.count == 1
            else { return nil }
        #endif
        return number.intValue
    }

    private static func index(_ value: Any?, count: Int) -> Int? {
        let index = value as? Int ?? count
        return index > 0 && index <= count ? index - 1 : nil
    }

    private static func label(_ value: Any?, fallback: String) -> String {
        let text = String((value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        return text.isEmpty ? fallback : text
    }
}
