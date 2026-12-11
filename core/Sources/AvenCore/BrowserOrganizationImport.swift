import Foundation

/// A detected browser layout. Source profile keys are replaced only when the import is applied.
package struct BrowserOrganizationImport: Sendable {
    package struct Space: Sendable {
        package var space: AvenSpace
        package let profile: String
        package var tabProfiles: [UUID: String] = [:]

        package init(space: AvenSpace, profile: String, tabProfiles: [UUID: String] = [:]) {
            self.space = space
            self.profile = profile
            self.tabProfiles = tabProfiles
        }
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
                let pinnedOrder = space.pinnedOrder
                var folderIDs = [UUID: UUID]()
                var tabIDs = [UUID: UUID]()
                for index in space.folders.indices {
                    let id = UUID()
                    folderIDs[space.folders[index].id] = id
                    space.folders[index].id = id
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
                space.pinnedOrder = pinnedOrder?.compactMap { item in
                    switch item {
                    case .tab(let id): tabIDs[id].map(AvenSpace.PinnedItem.tab)
                    case .folder(let id): folderIDs[id].map(AvenSpace.PinnedItem.folder)
                    }
                }
                spaces.append(space)
            }
        }
        for profile in profiles where !spaces.contains(where: { $0.profileID == profile.id }) {
            spaces.append(AvenSpace(name: profile.name, profileID: profile.id))
        }
        return (profiles, spaces, destinations)
    }
}
