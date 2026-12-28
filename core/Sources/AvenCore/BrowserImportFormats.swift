import Foundation

package enum BrowserProfileSelection {
    package enum Gecko {
        case named(String), fallback, ambiguous
    }

    package static func chromium(_ data: Data?) -> String {
        if let data,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let profile = json["profile"] as? [String: Any],
            let name = profile["last_used"] as? String,
            name == "Default" || (name.hasPrefix("Profile ") && Int(name.dropFirst(8)) != nil)
        {
            return name
        }
        return "Default"
    }

    package static func gecko(_ data: Data?) -> Gecko {
        guard let data, let text = String(data: data, encoding: .utf8) else { return .fallback }
        var section = ""
        var sections = [String: [String: String]]()
        for line in text.split(whereSeparator: \.isNewline) {
            if line.first == "[", line.last == "]" {
                section = String(line.dropFirst().dropLast())
            } else {
                let pair = line.split(separator: "=", maxSplits: 1)
                if pair.count == 2 { sections[section, default: [:]][String(pair[0])] = String(pair[1]) }
            }
        }
        let installs = Set(sections.filter { $0.key.hasPrefix("Install") }.values.compactMap { $0["Default"] })
        let defaults = Set(
            sections.filter {
                $0.key.hasPrefix("Profile") && $0.value["IsRelative"] == "1" && $0.value["Default"] == "1"
            }.values.compactMap { $0["Path"] })
        let path = installs.count == 1 ? installs.first : (defaults.count == 1 ? defaults.first : nil)
        if let path, path.hasPrefix("Profiles/") {
            let name = String(path.dropFirst(9))
            if !name.isEmpty, name != ".", name != "..", !name.contains("/") {
                return .named(name)
            }
        }
        if !installs.isEmpty || !defaults.isEmpty { return .ambiguous }
        return .fallback
    }
}

extension BookmarkImport {
    package static func chromium(_ data: Data, opera: Bool = false) throws -> BookmarkImport {
        let decoder = JSONDecoder()
        let standard = try decoder.decode(ChromiumBookmarks.self, from: data).roots
        var roots = [standard.bookmarkBar, standard.other, standard.synced].compactMap { $0 }
        if opera {
            // Only Opera owns these additional roots. Ignore Speed Dial, Pinboards and Trash.
            let custom = try decoder.decode(OperaBookmarks.self, from: data).roots.customRoot
            roots += [custom?.userRoot, custom?.unsorted].compactMap { $0 }
        }
        guard !roots.isEmpty, roots.allSatisfy({ $0.type == "folder" }) else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        return try BookmarkImport(allowEmpty: true) { collect in
            func visit(_ node: ChromiumBookmarks.Node, path: [String]) throws {
                guard path.count < 32 else { throw WorkspaceMigrationError.invalidBookmarks }
                if node.type == "url", let url = node.url, node.children == nil {
                    try collect(url, node.name, path)
                } else if node.type == "folder", let children = node.children, node.url == nil {
                    for child in children { try visit(child, path: path + [node.name]) }
                } else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
            }
            for root in roots { try visit(root, path: []) }
        }
    }

    package static func safari(_ data: Data) throws -> BookmarkImport {
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw WorkspaceMigrationError.invalidBookmarks }
        return try BookmarkImport { collect in
            func visit(_ node: [String: Any], path: [String], depth: Int) throws {
                guard depth < 32 else { throw WorkspaceMigrationError.invalidBookmarks }
                if let url = node["URLString"] as? String {
                    let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? ""
                    try collect(url, title, path)
                } else if let children = node["Children"] as? [[String: Any]] {
                    let folder = node["Title"] as? String
                    let next = folder.map { path + [$0] } ?? path
                    for child in children { try visit(child, path: next, depth: depth + 1) }
                }
            }
            try visit(root, path: [], depth: 0)
        }
    }

    private struct ChromiumBookmarks: Decodable {
        struct Roots: Decodable {
            let bookmarkBar: Node?
            let other: Node?
            let synced: Node?

            private enum CodingKeys: String, CodingKey {
                case bookmarkBar = "bookmark_bar"
                case other, synced
            }
        }

        struct Node: Decodable {
            let type: String
            let name: String
            let url: String?
            let children: [Node]?
        }
        let roots: Roots
    }

    private struct OperaBookmarks: Decodable {
        struct Roots: Decodable {
            let customRoot: CustomRoot?

            private enum CodingKeys: String, CodingKey {
                case customRoot = "custom_root"
            }
        }

        struct CustomRoot: Decodable {
            let userRoot: ChromiumBookmarks.Node?
            let unsorted: ChromiumBookmarks.Node?
        }

        let roots: Roots
    }

    package struct GeckoBookmark {
        let id: Int64
        let parent: Int64
        let title: String
        let url: String?
        let guid: String?

        package init(id: Int64, parent: Int64, title: String, url: String?, guid: String?) {
            self.id = id
            self.parent = parent
            self.title = title
            self.url = url
            self.guid = guid
        }
    }

    package static func gecko(_ bookmarks: [GeckoBookmark]) throws -> BookmarkImport {
        guard bookmarks.count <= 20_000 else { throw WorkspaceMigrationError.oversizedFile }
        let children = Dictionary(grouping: bookmarks, by: \.parent)
        let rootGUIDs = Set(["toolbar_____", "menu________", "unfiled_____", "mobile______"])
        let roots = bookmarks.filter { $0.guid.map(rootGUIDs.contains) == true }
        return try BookmarkImport { collect in
            var visited = Set<Int64>()
            func visit(_ item: GeckoBookmark, path: [String]) throws {
                guard path.count < 32, visited.insert(item.id).inserted else { return }
                if let url = item.url {
                    try collect(url, item.title, path)
                } else {
                    for child in children[item.id] ?? [] { try visit(child, path: path + [item.title]) }
                }
            }
            for root in roots { try visit(root, path: []) }
        }
    }
}
