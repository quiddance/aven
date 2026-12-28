import Foundation

/// Extract the visible layout only. No navigation history or browsing state is restored.
package struct FirefoxSessionImport: Sendable {
    package let organization: BrowserOrganizationImport

    package init(data: Data) throws {
        guard data.count <= BookmarkImport.maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
        let json = data.starts(with: "mozLz40\0".utf8) ? try MozillaLZ4.decode(data) : data
        do {
            organization = try JSONDecoder().decode(Layout.self, from: json).organization
        } catch is DecodingError {
            throw WorkspaceMigrationError.invalidBookmarks
        }
    }

    private enum Field: String, CodingKey {
        case windows, tabs, groups, id, name, groupId, pinned, userContextId
        case entries, index, url, title, isPrivate, privateBrowsingId, originAttributes
    }

    private typealias Fields = KeyedDecodingContainer<Field>

    private struct Destination: Hashable {
        let context: Int
        let group: String?
    }

    private struct Layout: Decodable {
        let organization: BrowserOrganizationImport

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Field.self)
            guard isRegular(root) else { throw WorkspaceMigrationError.invalidBookmarks }
            var windows = try root.nestedUnkeyedContainer(forKey: .windows)
            guard let count = windows.count, count <= 256 else { throw WorkspaceMigrationError.oversizedFile }
            var spaces = [BrowserOrganizationImport.Space]()
            var total = 0, imported = 0
            while !windows.isAtEnd {
                let windowNumber = windows.currentIndex + 1
                let row = try windows.superDecoder()
                guard let window = try? row.container(keyedBy: Field.self),
                    var tabs = try? window.nestedUnkeyedContainer(forKey: .tabs),
                    let tabCount = tabs.count
                else { continue }
                total += tabCount
                guard total <= 20_000 else { throw WorkspaceMigrationError.oversizedFile }
                guard isRegular(window) else { continue }
                let name = label(window, .name) ?? "Window \(windowNumber)"
                var groups = try groupIndex(window)
                var destinations = [Destination: Int]()
                while !tabs.isAtEnd {
                    let row = try tabs.superDecoder()
                    guard let (destination, tab) = try? selectedTab(row, excluding: groups.excluded) else { continue }
                    if let index = destinations[destination] {
                        spaces[index].space.tabs.append(tab)
                    } else {
                        guard spaces.count < 256 else { throw WorkspaceMigrationError.oversizedFile }
                        var title = name
                        if let group = destination.group {
                            let label = groups.names[group] ?? "Group \(groups.names.count + 1)"
                            groups.names[group] = label
                            title += " · \(label)"
                        }
                        var space = AvenSpace(name: title, profileID: UUID())
                        space.tabs.append(tab)
                        destinations[destination] = spaces.count
                        spaces.append(.init(space: space, profile: String(destination.context)))
                    }
                    imported += 1
                }
            }
            guard imported > 0 else { throw WorkspaceMigrationError.invalidBookmarks }
            organization = BrowserOrganizationImport(spaces: spaces, skipped: total - imported)
        }
    }

    private struct GroupIndex {
        var names = [String: String]()
        var excluded = Set<String>()
    }

    private static func groupIndex(_ window: Fields) throws -> GroupIndex {
        var index = GroupIndex()
        guard var groups = try? window.nestedUnkeyedContainer(forKey: .groups) else { return index }
        guard let count = groups.count, count <= 20_000 else { throw WorkspaceMigrationError.oversizedFile }
        while !groups.isAtEnd {
            let row = try groups.superDecoder()
            guard let group = try? row.container(keyedBy: Field.self),
                let id = try? group.decode(String.self, forKey: .id), !id.isEmpty, id.utf8.count <= 256,
                !index.excluded.contains(id)
            else { continue }
            // A conflicting record cannot make this group eligible again.
            guard isRegular(group) else {
                index.excluded.insert(id)
                index.names[id] = nil
                continue
            }
            if let name = label(group, .name) { index.names[id] = name }
        }
        return index
    }

    private static func selectedTab(_ row: Decoder, excluding excluded: Set<String>) throws -> (Destination, AvenTab)? {
        let tab = try row.container(keyedBy: Field.self)
        let context = tab.contains(.userContextId) ? try tab.decode(Int.self, forKey: .userContextId) : 0
        guard (0...1_000_000).contains(context), isRegular(tab, context: context) else { return nil }
        let group = try tab.decodeIfPresent(String.self, forKey: .groupId) ?? ""
        guard group.utf8.count <= 256, !excluded.contains(group) else { return nil }
        let pinned = try tab.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        var entries = try tab.nestedUnkeyedContainer(forKey: .entries)
        guard let count = entries.count, (1...20_000).contains(count) else { return nil }
        let index = tab.contains(.index) ? try tab.decode(Int.self, forKey: .index) : count
        guard (1...count).contains(index) else { return nil }
        // The selection is one-based. Don't fall back to another URL if it is invalid.
        while entries.currentIndex < index - 1 { _ = try entries.superDecoder() }
        let entry = try entries.nestedContainer(keyedBy: Field.self)
        guard isRegular(entry, context: context),
            let url = ArcSidebarImport.webURL(try entry.decode(String.self, forKey: .url)),
            !CollectionDocument.hasProtectedFields(url.query), !CollectionDocument.hasProtectedFields(url.fragment)
        else { return nil }
        let destination = Destination(context: context, group: group.isEmpty ? nil : group)
        return (destination, AvenTab(url: url, title: label(entry, .title) ?? url.host ?? "", pinned: pinned))
    }

    private static func isRegular(_ fields: Fields, context: Int = 0) -> Bool {
        // Missing indicators are ordinary. An explicitly malformed value must fail closed.
        func matches(_ record: Fields) -> Bool {
            (!record.contains(.isPrivate) || (try? record.decode(Bool.self, forKey: .isPrivate)) == false)
                && (!record.contains(.privateBrowsingId)
                    || (try? record.decode(Int.self, forKey: .privateBrowsingId)) == 0)
                && (!record.contains(.userContextId)
                    || (try? record.decode(Int.self, forKey: .userContextId)) == context)
        }
        guard matches(fields) else { return false }
        guard fields.contains(.originAttributes) else { return true }
        guard let attributes = try? fields.nestedContainer(keyedBy: Field.self, forKey: .originAttributes)
        else { return false }
        return matches(attributes)
    }

    private static func label(_ fields: Fields, _ key: Field) -> String? {
        guard let text = try? fields.decode(String.self, forKey: key), text.utf8.count <= 8192 else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(256))
    }
}
