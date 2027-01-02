import Foundation

/// Value snapshot for an already accessible, validated Space. Native controls supply their own action labels.
package struct SidebarSnapshot: Equatable, Sendable {
    package struct Tab: Equatable, Identifiable, Sendable {
        package let id: UUID
        package let title: String
        package let isActive: Bool
        package let isSelectedForOrganization: Bool
    }

    package struct Folder: Equatable, Identifiable, Sendable {
        package let id: UUID
        package let parentID: UUID?
        package let name: String
        package let path: String
        package let isCollapsed: Bool
        package let isLive: Bool
    }

    package struct Row: Equatable, Identifiable, Sendable {
        package enum Content: Equatable, Sendable {
            case tab(Tab, TabPlacement)
            case split(id: UUID, layout: SplitLayout, panes: [Tab])
            case folder(Folder)
            case divider
            case newTab
        }

        package struct ID: Hashable, Sendable {
            package enum Item: Hashable, Sendable {
                case tab(UUID), split(UUID), folder(UUID), divider, newTab
            }

            package let spaceID: UUID
            package let item: Item
        }

        package let spaceID: UUID
        package let content: Content
        package let depth: Int

        package var id: ID {
            let item: ID.Item =
                switch content {
                case .tab(let tab, _): .tab(tab.id)
                case .split(let id, _, _): .split(id)
                case .folder(let folder): .folder(folder.id)
                case .divider: .divider
                case .newTab: .newTab
                }
            return ID(spaceID: spaceID, item: item)
        }
    }

    package let spaceID: UUID
    package let pinsCollapsed: Bool
    package let rows: [Row]

    package init(space: AvenSpace, openTabIDs: Set<UUID> = [], selection: TabSelection = TabSelection()) {
        spaceID = space.id
        pinsCollapsed = space.pinsCollapsed
        let projection = SidebarRows(space: space, manager: false, openTabIDs: openTabIDs)
        let paths = FolderTree(pathsIn: space)
        let tabs = Dictionary(uniqueKeysWithValues: space.tabs.map { ($0.id, $0) })
        var organization = selection
        organization.retain(Set(tabs.keys), in: space.id)

        func tab(_ source: AvenTab) -> Tab {
            Tab(
                id: source.id, title: source.displayTitle, isActive: source.id == space.selectedTabID,
                isSelectedForOrganization: organization.ids.contains(source.id))
        }

        func row(_ content: Row.Content, depth: Int = 0) -> Row {
            Row(spaceID: space.id, content: content, depth: depth)
        }

        let essentials = space.standaloneTabs.filter(\.isEssential).map { row(.tab(tab($0), .essentials)) }
        rows =
            essentials
            + projection.items.compactMap { item in
                switch item {
                case .tab(let id):
                    guard let source = tabs[id] else { return nil }
                    if let split = space.split(containing: id) {
                        let panes = split.tabIDs.compactMap { tabs[$0].map(tab) }
                        return row(.split(id: split.id, layout: split.layout, panes: panes))
                    }
                    // SidebarRows records explicit depths only for nested branches.
                    let depth = projection.depths[item] ?? (source.folderID == nil ? 0 : 1)
                    return row(.tab(tab(source), space.dropPlacement(for: source)), depth: depth)
                case .folder(let id):
                    guard let source = paths.folders[id] else { return nil }
                    let folder = Folder(
                        id: id, parentID: source.parentID, name: source.name, path: paths.label(id),
                        isCollapsed: source.collapsed || projection.partialFolders.contains(id),
                        isLive: source.live != nil)
                    return row(.folder(folder), depth: projection.depths[item] ?? 0)
                case .divider: return row(.divider)
                case .newTab: return row(.newTab)
                case .pinsEnd: return nil
                }
            }
    }
}
