import Foundation

/// Only the document crosses the device boundary. Local IDs remain in the review binding.
package struct LinkCollection: Equatable {
    package enum Scope: Equatable {
        case space, folder(UUID), tabs(Set<UUID>), split(UUID)
    }

    package let spaceID: UUID
    package let scope: Scope
    package let document: CollectionDocument
    private let profile: UUID

    package init?(space: AvenSpace, scope: Scope, isPrivate: Bool) {
        guard !isPrivate, space.protection == nil else { return nil }
        let tree = FolderTree(pathsIn: space)
        let tabs = Dictionary(space.tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let split: AvenSplit?
        var doc: CollectionDocument
        switch scope {
        case .space:
            split = nil
            doc = .init(kind: .space, title: CollectionDocument.label(space.name))
        case .folder(let id):
            guard let folder = tree.folders[id], folder.live == nil else { return nil }
            split = nil
            doc = .init(kind: .folder, title: CollectionDocument.label(folder.name))
        case .tabs(let ids):
            guard ids.count > 1 else { return nil }
            split = nil
            doc = .init(kind: .tabs, title: "Shared Tabs")
        case .split(let id):
            guard let source = space.splits.first(where: { $0.id == id }) else { return nil }
            split = source
            doc = .init(kind: .split, title: "Split View")
        }

        var folders = [UUID: Int]()
        var position = [UUID: Int]()
        for id in split?.tabIDs ?? space.selectionOrder(includingHidden: true) {
            guard let tab = tabs[id], !tab.isEssential, tab.liveItem == nil, tab.keepsSourceProfile != true,
                tab.profileID == nil || tab.profileID == space.profileID,
                var item = CollectionDocument.Item(tab: tab)
            else { continue }
            if case .tabs(let ids) = scope, !ids.contains(id) { continue }
            var path = tab.folderID.flatMap(tree.path) ?? []
            guard (tab.folderID == nil || !path.isEmpty), path.allSatisfy({ $0.live == nil }) else { continue }
            if case .folder(let folder) = scope {
                guard let index = path.firstIndex(where: { $0.id == folder }) else { continue }
                path.removeFirst(index + 1)
            }
            if doc.kind == .space || doc.kind == .folder {
                for folder in path {
                    if folders[folder.id] == nil {
                        folders[folder.id] = doc.folders.count
                        doc.folders.append(CollectionDocument.label(folder.name))
                    }
                    if let index = folders[folder.id] { item.path.append(index) }
                }
            }
            position[id] = doc.items.count
            doc.items.append(item)
            guard doc.items.count <= CollectionDocument.limit else { return nil }
        }
        for group in space.splits {
            guard let first = group.tabIDs.first.flatMap({ position[$0] }),
                group.tabIDs.enumerated().allSatisfy({ position[$0.element] == first + $0.offset })
            else { continue }
            doc.items[first].split = group.layout
        }
        guard doc.isValid else { return nil }
        spaceID = space.id
        profile = space.profileID
        self.scope = scope
        document = doc
    }
}

package struct CollectionDocument: Codable, Equatable, Sendable {
    package enum Kind: String, Codable, Sendable { case space, folder, tabs, split }
    package struct Item: Codable, Equatable, Sendable {
        package let title: String
        package let address: String
        package let pinned: Bool
        package var path = [Int]()
        package var split: SplitLayout?
    }

    package static let limit = 500
    package static let maxBytes = 512 * 1024
    private var schema = 1
    package let kind: Kind
    package let title: String
    package var folders = [String]()
    package var items = [Item]()

    fileprivate init(kind: Kind, title: String) {
        self.kind = kind
        self.title = title
    }

    fileprivate static func label(_ title: String) -> String {
        let words = title.components(separatedBy: CharacterSet.controlCharacters.union(.whitespacesAndNewlines))
        let cleaned = words.filter { !$0.isEmpty }.joined(separator: " ")
        return String(cleaned.prefix(256))
    }

    package var hasParameters: Bool { items.contains { $0.address.contains("?") || $0.address.contains("#") } }

    package var isValid: Bool {
        func valid(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.count <= 1024 && Self.label(text) == text && !text.contains("://")
        }
        guard schema == 1, valid(title), (1...Self.limit).contains(items.count),
            folders.count <= Self.limit, folders.allSatisfy(valid)
        else { return false }
        var parents = [Int: Int]()
        var splitEnd = 0
        for (index, item) in items.enumerated() {
            guard valid(item.title), Self.allowed(item.address),
                item.path.count + (kind == .folder ? 1 : 0) <= FolderTree.maximumLevels,
                item.path.isEmpty || (item.pinned && (kind == .space || kind == .folder))
            else { return false }
            var parent = -1
            for folder in item.path {
                guard folders.indices.contains(folder), folder > parent,
                    parents[folder] == nil || parents[folder] == parent
                else { return false }
                parents[folder] = parent
                parent = folder
            }
            if let layout = item.split {
                guard index >= splitEnd else { return false }
                splitEnd = index + layout.tileCount
                guard splitEnd <= items.count else { return false }
            }
        }
        return parents.count == folders.count && (kind != .split || items.first?.split?.tileCount == items.count)
    }

    fileprivate static func allowed(_ address: String) -> Bool {
        guard address.utf8.count <= 8192, let url = URL(string: address), url.absoluteString == address,
            let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host(percentEncoded: false)?.lowercased(), url.user == nil, url.password == nil,
            host.contains("."), !host.contains(":"), !host.contains("%"), !host.hasSuffix("."),
            let suffix = host.split(separator: ".").last, suffix.contains(where: { $0.isLetter }),
            !suffix.hasPrefix("0x"), !["local", "lan", "internal", "home", "localhost"].contains(suffix),
            !host.hasSuffix(".home.arpa"),
            !DeveloperMode.isLocalDevelopmentURL(url)
        else { return false }
        return !hasProtectedFields(url.query) && !hasProtectedFields(url.fragment)
    }

    private static func hasProtectedFields(_ section: String?) -> Bool {
        guard let section else { return false }
        let decoded = section.removingPercentEncoding ?? section
        return decoded.split(whereSeparator: { "&;?/#".contains($0) }).contains { field in
            guard let equals = field.firstIndex(of: "=") else { return false }
            let key = field[..<equals].lowercased().trimmingCharacters(in: .whitespaces)
            return PageLink.isProtectedParameter(key)
                || ["password", "passwd", "secret", "api_key", "apikey", "session", "sessionid"].contains(key)
                || key.hasSuffix("_token")
        }
    }
}

extension CollectionDocument.Item {
    fileprivate init?(tab: AvenTab) {
        let original = tab.pinnedURL ?? tab.url
        guard original.user == nil, original.password == nil, let url = tab.spaceWebLink,
            CollectionDocument.allowed(url.absoluteString)
        else { return nil }
        address = url.absoluteString
        pinned = tab.pinned
        let savedName = tab.pinned && tab.customTitleURL == nil ? tab.customTitle : nil
        let label = savedName ?? (tab.isAwayFromPinnedURL ? tab.pinnedTitle ?? "" : tab.spaceLinkTitle)
        let cleaned = CollectionDocument.label(label)
        title = cleaned.isEmpty || cleaned.contains("://") ? url.host ?? "Web page" : cleaned
    }
}
