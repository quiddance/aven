import Foundation

/// A detected browser layout. Source profile keys are replaced only when the import is applied.
package struct BrowserOrganizationImport: Sendable {
    package struct Space: Sendable {
        package var space: AvenSpace
        package let profile: String
        package var separateGroups = Set<String>()
        package var tabProfiles: [UUID: String] = [:]

        package init(space: AvenSpace, profile: String, tabProfiles: [UUID: String] = [:]) {
            self.space = space
            self.profile = profile
            self.tabProfiles = tabProfiles
        }
    }

    // Only complete groups of peers are representable. Never infer a
    // missing pane or move tabs across a source profile or pin boundary.
    static func split(
        _ tabs: [AvenTab], expected: Int, layout: Any?, profiles: [UUID: String] = [:]
    ) -> AvenSplit? {
        guard (2...SplitLayout.limit).contains(expected), tabs.count == expected, let first = tabs.first,
            tabs.allSatisfy({
                !$0.isEssential && $0.pinned == first.pinned && $0.folderID == first.folderID
                    && profiles[$0.id] == profiles[first.id]
            })
        else { return nil }
        var destination = SplitLayout.automatic(tileCount: expected)
        if let layout {
            guard let raw = layout as? String, let explicit = SplitLayout(rawValue: raw), explicit.tileCount == expected
            else { return nil }
            destination = explicit
        }
        return AvenSplit(tabIDs: tabs.map(\.id), layout: destination, anchor: first.id)
    }

    package var spaces: [Space]
    package var skipped: Int
    package init(spaces: [Space], skipped: Int) {
        self.spaces = spaces
        self.skipped = skipped
    }
    package var profileIDs: [String] {
        Array(Set(spaces.map(\.profile) + spaces.flatMap { $0.tabProfiles.values })).sorted()
    }

    package static func additions(
        organization: Self?, profiles source: [(id: String, name: String)], includingSpaces: Bool
    ) -> (profiles: [AvenProfile], spaces: [AvenSpace], destinations: [String: UUID]) {
        let profiles = source.map { AvenProfile(name: $0.name) }
        let destinations = Dictionary(uniqueKeysWithValues: zip(source.map(\.id), profiles.map(\.id)))
        var spaces = [AvenSpace]()
        if includingSpaces, let organization {
            for imported in organization.spaces {
                guard let profile = destinations[imported.profile] else { continue }
                var space = imported.space
                space.id = UUID()
                space.profileID = profile
                space.pinnedOrder = nil
                space.nestedOrder = nil
                let folderIDs = Dictionary(space.folders.map { ($0.id, UUID()) }, uniquingKeysWith: { a, _ in a })
                var tabIDs = [UUID: UUID]()
                for index in space.folders.indices {
                    let original = space.folders[index]
                    space.folders[index].id = folderIDs[original.id] ?? UUID()
                    space.folders[index].parentID = original.parentID.flatMap { folderIDs[$0] }
                }
                for index in space.tabs.indices {
                    space.tabs[index].profileID = imported.tabProfiles[space.tabs[index].id].flatMap {
                        destinations[$0]
                    }
                    let original = space.tabs[index].id
                    space.tabs[index].id = UUID()
                    tabIDs[original] = space.tabs[index].id
                    space.tabs[index].folderID = space.tabs[index].folderID.flatMap { folderIDs[$0] }
                }
                func remap(_ item: AvenSpace.PinnedItem) -> AvenSpace.PinnedItem? {
                    switch item {
                    case .tab(let id): tabIDs[id].map(AvenSpace.PinnedItem.tab)
                    case .folder(let id): folderIDs[id].map(AvenSpace.PinnedItem.folder)
                    }
                }
                space.splits = imported.space.splits.compactMap { split in
                    let ids = split.tabIDs.compactMap { tabIDs[$0] }
                    guard ids.count == split.tabIDs.count, let anchor = tabIDs[split.anchor] else { return nil }
                    return AvenSplit(tabIDs: ids, layout: split.layout, anchor: anchor, sizing: split.sizing)
                }
                space.pinnedOrder = imported.space.pinnedOrder?.compactMap(remap)
                space.nestedOrder = imported.space.nestedOrder?.compactMap(remap)
                spaces.append(space)
            }
        }
        for profile in profiles where !spaces.contains(where: { $0.profileID == profile.id }) {
            spaces.append(AvenSpace(name: profile.name, profileID: profile.id))
        }
        return (profiles, spaces, destinations)
    }
}
