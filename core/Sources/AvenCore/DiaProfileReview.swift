import Foundation

/// The Markdown export has no profile identities. A choice belongs to one
/// parsed Space and may only reference a profile in the accompanying scan.
package struct DiaProfileReview: Sendable {
    package struct Option: Identifiable, Sendable {
        package let id: String
        package let name: String
    }

    package let options: [Option]
    package var explanation: String {
        options.isEmpty
            ? "Each Space gets a separate new profile. Go back and choose a Dia data folder to link a profile."
            : "Dia’s export doesn’t link Spaces to profiles. Choose the same profile to share site data."
    }

    private let spaceIDs: Set<UUID>
    private let profileIDs: Set<String>

    package init(layout: BrowserOrganizationImport, sources: [(id: String, name: String)]) {
        spaceIDs = Set(layout.spaces.map { $0.space.id })
        profileIDs = Set(sources.map(\.id))
        // A display name can itself include a suffix like "(Default)".
        // If names conflict, give every item a distinct leading folder label.
        let needsFolders = Set(sources.map { $0.name.lowercased() }).count < sources.count
        options = sources.map { item in
            Option(id: item.id, name: needsFolders ? "\(item.id) · \(item.name)" : item.name)
        }
    }

    package func validated(_ choices: [UUID: String]) -> [UUID: String] {
        choices.filter { spaceIDs.contains($0.key) && profileIDs.contains($0.value) }
    }

    package struct Destinations: Sendable {
        package let additional: [Option]
        package let count: Int
        package var exceedsLimit: Bool { count > 256 }
    }

    package func destinations(_ choices: [UUID: String], selectedSources: Set<String>) -> Destinations {
        let valid = validated(choices)
        let linked = Set(valid.values)
        let additional = options.filter { selectedSources.contains($0.id) && !linked.contains($0.id) }
        return Destinations(
            additional: additional, count: spaceIDs.count - valid.count + linked.count + additional.count)
    }

    package func applying(_ choices: [UUID: String], to layout: BrowserOrganizationImport)
        -> BrowserOrganizationImport
    {
        let valid = validated(choices)
        var result = layout
        result.spaces = layout.spaces.map { item in
            guard let key = valid[item.space.id] else { return item }
            return .init(space: item.space, profile: key, tabProfiles: item.tabProfiles)
        }
        return result
    }
}
