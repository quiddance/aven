import Foundation

/// For clients with a Web Store but no migration installer. A selection
/// creates only unloaded listing tabs in the matching new profile.
package struct BrowserExtensionReview {
    package struct Row {
        package let profile: UUID
        package let item: ChromiumExtensionMetadata
        var key: String { "\(profile.uuidString)/\(item.id)" }
    }

    package init() {}
    package private(set) var rows = [Row]()
    private var checked = Set<String>()

    package mutating func append(_ listings: [ChromiumExtensionMetadata], to profile: UUID) -> Bool {
        guard !rows.contains(where: { $0.profile == profile }),
            rows.count + listings.count <= 256
        else { return false }
        rows += listings.map { Row(profile: profile, item: $0) }
        return true
    }

    package mutating func select(_ positions: [Int32], in spaces: [AvenSpace]) -> Bool {
        guard positions.count <= rows.count, positions.allSatisfy({ rows.indices.contains(Int($0)) }) else {
            return false
        }
        let requested = Set(positions.map { rows[Int($0)].key })
        let selection = BrowserImportSelection(
            source: "Web Store", service: nil, available: [.extensions], selected: [.extensions],
            eligibleExtensions: Set(rows.filter(\.item.storeEligible).map(\.key)), checkedExtensions: requested,
            copySettings: false, diaPins: [])
        guard selection.extensions.count == positions.count,
            spaces.reduce(positions.count, { $0 + $1.tabs.count }) <= 20_000
        else { return false }
        checked = selection.extensions
        return true
    }

    package func applying(to spaces: [AvenSpace]) -> [AvenSpace]? {
        guard !checked.isEmpty else { return spaces }
        var result = spaces
        for row in rows where checked.contains(row.key) {
            guard let index = result.firstIndex(where: { $0.profileID == row.profile }),
                let url = URL(string: "https://chromewebstore.google.com/detail/\(row.item.id)")
            else { return nil }
            result[index].tabs.append(AvenTab(url: url, title: "Web Store — \(row.item.listingName)"))
        }
        return result
    }
}
