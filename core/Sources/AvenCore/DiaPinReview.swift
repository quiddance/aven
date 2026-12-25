import Foundation

/// Only ungrouped Tabs are ambiguous in Dia's Markdown export.
/// IDs belong to a single parsed layout, even when addresses or Space names repeat.
package struct DiaPinReview: Sendable {
    package struct Entry: Identifiable, Sendable {
        package let id: UUID
        package let spaceID: UUID
        package let spaceName: String
        package let position: Int
        package let address: String
    }

    package let entries: [Entry]

    package init(_ layout: BrowserOrganizationImport) {
        var rows = [Entry]()
        for source in layout.spaces {
            let space = source.space
            for tab in space.tabs where Self.eligible(tab) {
                // The visible label omits query and fragment data. Keep the imported URL intact.
                let address = tab.url.absoluteString.prefix { $0 != "?" && $0 != "#" }
                rows.append(
                    Entry(
                        id: tab.id, spaceID: space.id, spaceName: space.name, position: rows.count + 1,
                        address: String(address)))
            }
        }
        entries = rows
    }

    package func selectedCounts(_ selection: Set<UUID>) -> [UUID: Int] {
        guard !selection.isEmpty else { return [:] }
        return entries.reduce(into: [:]) { counts, entry in
            if selection.contains(entry.id) { counts[entry.spaceID, default: 0] += 1 }
        }
    }

    package static func applying(_ selection: Set<UUID>, to layout: BrowserOrganizationImport)
        -> BrowserOrganizationImport
    {
        guard !selection.isEmpty else { return layout }
        var result = layout
        for index in result.spaces.indices {
            var tabs = result.spaces[index].space.tabs
            for item in tabs.indices where selection.contains(tabs[item].id) && eligible(tabs[item]) {
                tabs[item].pinned = true
                tabs[item].pinnedURL = tabs[item].url
                tabs[item].pinnedTitle = tabs[item].title
            }
            result.spaces[index].space.tabs = tabs
        }
        return result
    }

    private static func eligible(_ tab: AvenTab) -> Bool {
        !tab.pinned && !tab.isEssential && tab.folderID == nil
    }
}
