import Foundation

/// Reads Dia's user-facing Markdown export, without consulting its private application state.
package struct DiaMarkdownImport: Sendable {
    package var layout: BrowserOrganizationImport

    package init(data: Data) throws {
        guard data.count <= 16 * 1024 * 1024 else { throw WorkspaceMigrationError.oversizedFile }
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw WorkspaceMigrationError.invalidBookmarks
        }
        var spaces = [BrowserOrganizationImport.Space]()
        var section: String?
        var path = [String]()
        var ancestors = [UUID]()
        var folderID: UUID?
        var skipGroup = false
        // Empty Spaces and empty groups are valid. A Markdown task list
        // under a Tabs heading alone is not evidence of an exported layout.
        var hasList = false
        var hasAddress = false
        var skipped = 0
        var items = 0
        for raw in text.drop(while: { $0 == "\u{FEFF}" }).split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let level = line.prefix(while: { $0 == "#" }).count
                guard level <= 6, line.dropFirst(level).first == " " else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                let name = String(line.dropFirst(level + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, name.utf8.count <= 4096 else { throw WorkspaceMigrationError.invalidBookmarks }
                if level == 1 {
                    guard spaces.count < 256 else { throw WorkspaceMigrationError.oversizedFile }
                    spaces.append(
                        .init(
                            space: AvenSpace(name: String(name.prefix(256)), profileID: UUID()),
                            profile: "Unassigned Dia \(spaces.count + 1)"))
                    section = nil; path = []; ancestors = []; folderID = nil; skipGroup = false
                } else {
                    guard !spaces.isEmpty else { throw WorkspaceMigrationError.invalidBookmarks }
                    if level == 2 {
                        guard ["Favorites", "Tabs"].contains(name) else {
                            throw WorkspaceMigrationError.invalidBookmarks
                        }
                        section = name; path = []; ancestors = []; folderID = nil; skipGroup = false
                    } else {
                        guard section == "Tabs", level - 3 <= path.count else {
                            throw WorkspaceMigrationError.invalidBookmarks
                        }
                        path = Array(path.prefix(level - 3)) + [name]
                        skipGroup = path.contains {
                            ["pull requests", "github pull requests"].contains($0.lowercased())
                        }
                        items += 1
                        if skipGroup {
                            skipped += 1; folderID = nil
                        } else {
                            let title = path.joined(separator: " › ")
                            guard title.utf8.count <= 4096 else { throw WorkspaceMigrationError.oversizedFile }
                            ancestors = Array(ancestors.prefix(level - 3))
                            var folder = AvenFolder(name: name)
                            folder.parentID = ancestors.last
                            ancestors.append(folder.id)
                            folder.collapsed = true
                            spaces[spaces.count - 1].space.folders.append(folder)
                            folderID = folder.id
                        }
                    }
                }
            } else if line.hasPrefix("- ") {
                guard !spaces.isEmpty, let section else { throw WorkspaceMigrationError.invalidBookmarks }
                items += 1
                guard items <= 20_000 else { throw WorkspaceMigrationError.oversizedFile }
                let address = String(line.dropFirst(2))
                hasList = true
                // Recognize the scheme independently of the link limit.
                // An overlong link still belongs to the exported layout.
                if !hasAddress, let colon = address.utf8.prefix(8192).firstIndex(of: UInt8(ascii: ":")) {
                    let prefix = String(decoding: address.utf8[...colon], as: UTF8.self)
                    hasAddress = URLComponents(string: prefix)?.scheme != nil
                }
                guard !skipGroup, let url = ArcSidebarImport.webURL(address) else {
                    skipped += 1; continue
                }
                let index = spaces.count - 1
                var tab = AvenTab(
                    url: url, title: url.host ?? url.absoluteString,
                    pinned: section == "Favorites" || folderID != nil)
                tab.essential =
                    section == "Favorites"
                    && spaces[index].space.tabs.filter(\.isEssential).count < AvenSpace.essentialsLimit
                tab.folderID = folderID
                spaces[index].space.tabs.append(tab)
            } else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            guard items <= 20_000 else { throw WorkspaceMigrationError.oversizedFile }
        }
        guard !spaces.isEmpty, !hasList || hasAddress else { throw WorkspaceMigrationError.invalidBookmarks }
        layout = .init(spaces: spaces, skipped: skipped)
    }
}
