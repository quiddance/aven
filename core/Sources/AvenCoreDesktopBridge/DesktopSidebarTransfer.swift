import AvenCore
import Foundation

/// Version 1 carries visible row values and optional plain-folder eligibility.
private struct SidebarTransfer: Encodable {
    struct Tab: Encodable {
        let id: UUID
        let title: String
        let active: Bool
        let selected: Bool

        init(_ tab: SidebarSnapshot.Tab) {
            id = tab.id
            title = tab.title
            active = tab.isActive
            selected = tab.isSelectedForOrganization
        }
    }

    enum Row: Encodable {
        case essential(tab: Tab)
        case pin(tab: Tab)
        case folderPin(tab: Tab, folder: UUID, depth: Int)
        case regular(tab: Tab)
        case folder(
            id: UUID, parent: UUID?, name: String, path: String, depth: Int, collapsed: Bool, live: Bool, plain: Bool?)
        case split(id: UUID, layout: SplitLayout, panes: [Tab])
        case divider
        case newTab

        init(_ row: SidebarSnapshot.Row, plainFolders: Set<UUID>) {
            switch row.content {
            case .tab(let tab, .essentials): self = .essential(tab: Tab(tab))
            case .tab(let tab, .pins): self = .pin(tab: Tab(tab))
            case .tab(let tab, .folder(let id)): self = .folderPin(tab: Tab(tab), folder: id, depth: row.depth)
            case .tab(let tab, .tabs): self = .regular(tab: Tab(tab))
            case .folder(let folder):
                self = .folder(
                    id: folder.id, parent: folder.parentID, name: folder.name, path: folder.path,
                    depth: row.depth, collapsed: folder.isCollapsed, live: folder.isLive,
                    plain: !folder.isLive && plainFolders.contains(folder.id) ? true : nil)
            case .split(let id, let layout, let panes):
                self = .split(id: id, layout: layout, panes: panes.map(Tab.init))
            case .divider: self = .divider
            case .newTab: self = .newTab
            }
        }
    }

    let version = 1
    let window: UUID
    let space: UUID
    let pinsCollapsed: Bool
    let rows: [Row]
}

extension DesktopWorkspace {
    /// Deliver synchronously. A nil result clears the receiver, including on lock or window retirement.
    func sidebarTransfer(in windowID: UUID, state: DesktopSidebarState) -> Data? {
        guard
            let transfer = withSidebarSnapshot(
                in: windowID, state: state,
                project: { snapshot, space in
                    // FolderIcon and SidebarIcons omit marks for these three stored values.
                    // Marked and service folders keep the existing fallback. No icons cross the wire.
                    let plain = Set(
                        space.folders.lazy.filter {
                            $0.live == nil && ["folder", "📁", "📂"].contains($0.icon)
                        }.map(\.id))
                    return SidebarTransfer(
                        window: windowID, space: snapshot.spaceID, pinsCollapsed: snapshot.pinsCollapsed,
                        rows: snapshot.rows.map { SidebarTransfer.Row($0, plainFolders: plain) })
                })
        else { return nil }
        return try? JSONEncoder().encode(transfer)
    }
}
