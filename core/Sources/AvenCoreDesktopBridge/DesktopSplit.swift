import AvenCore
import Foundation

extension Workspace {
    mutating func openDesktopSplit(_ id: UUID, in index: Int) throws -> UUID {
        let space = spaces[index]
        guard let selected = space.selectedTabID,
            let tab = space.tabs.first(where: { $0.id == id })
        else { throw WorkspaceStatus.invalid }
        if space.activeSplit == nil, selected == id {
            let binding = websiteProfile(for: tab.url, isPrivate: false) ?? tab.profileID
            let copy = appendNavigationTab(tab.url, profileID: binding, inSpace: index)
            spaces[index].tabs[spaces[index].tabs.count - 1].title = tab.title
            try addDesktopSplitPane(copy, beside: id, layout: SplitLayout.sideBySide.rawValue, in: index, focus: id)
            return copy
        }
        if space.visibleTabIDs.contains(id) {
            guard permitsDesktopSplitPane(tab, in: space) else { throw WorkspaceStatus.unsupported }
            if selected != id { _ = selectTab(id, visitedAt: Date()) }
            return id
        }
        try addDesktopSplitPane(id, beside: selected, layout: "", in: index)
        return id
    }

    mutating func appendDesktopSplitPage(_ url: URL, beside anchor: UUID, in index: Int) throws -> UUID {
        let profile = spaces[index].profileID
        guard isDesktopPage(url), redirectProfile(for: url, originatingProfile: profile, isPrivate: false) == nil
        else { throw WorkspaceStatus.unsupported }
        let tab = appendNavigationTab(url, profileID: websiteProfile(for: url, isPrivate: false), inSpace: index)
        try addDesktopSplitPane(tab, beside: anchor, layout: "", in: index)
        return tab
    }

    func permitsDesktopSplitPane(_ tab: AvenTab, in space: AvenSpace) -> Bool {
        let profile = tab.profileID ?? space.profileID
        guard isDesktopPage(tab.url),
            case .load = navigationAction(tab: tab.id, to: tab.url, originatingProfile: profile, isPrivate: false)
        else { return false }
        return true
    }

    mutating func addDesktopSplitPane(
        _ candidate: UUID, beside anchor: UUID, layout choice: String, in index: Int, focus: UUID? = nil
    ) throws {
        let space = spaces[index]
        guard let moving = space.tabs.first(where: { $0.id == candidate }),
            space.tabs.contains(where: { $0.id == anchor })
        else { throw WorkspaceStatus.invalid }
        let members = space.split(containing: anchor)?.tabIDs ?? [anchor]
        guard !members.contains(candidate), space.split(containing: candidate) == nil else {
            throw WorkspaceStatus.invalid
        }
        let panes = members + [candidate]
        guard panes.count <= SplitLayout.limit else { throw WorkspaceStatus.unsupported }
        let layout = choice.isEmpty ? .automatic(tileCount: panes.count) : SplitLayout(rawValue: choice)
        guard let layout, layout.tileCount == panes.count else { throw WorkspaceStatus.invalid }
        let tabs = members.compactMap { id in space.tabs.first(where: { $0.id == id }) } + [moving]
        guard tabs.allSatisfy({ permitsDesktopSplitPane($0, in: space) })
        else { throw WorkspaceStatus.unsupported }
        let selected = focus ?? candidate
        guard spaces[index].applySplit(panes, layout: layout, focus: selected, beside: anchor),
            selectTab(selected, visitedAt: Date())
        else { throw WorkspaceStatus.invalid }
    }
}

public typealias DesktopSplitVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32,
        UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void

@c(aven_core_workspace_visit_splits)
public func visitWorkspaceSplits(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSplitVisitor?
) {
    guard let handle, let visitor else { return }
    Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().visitSplits(visitor, context: context)
}

extension DesktopWorkspace {
    func visitSplits(_ visitor: DesktopSplitVisitor, context: UnsafeMutableRawPointer?, in child: UUID? = nil) {
        visitSnapshot(in: child) { workspace in
            guard let index = workspace.spaceIndex(workspace.selectedSpaceID) else { return }
            visitSplitRows(in: workspace.spaces[index], context: context, visitor: visitor)
        }
    }
}

private func visitSplitRows(in space: AvenSpace, context: UnsafeMutableRawPointer?, visitor: DesktopSplitVisitor) {
    for group in space.splits {
        let selected = space.selectedTabID.flatMap { group.tabIDs.contains($0) ? $0.uuidString : nil } ?? ""
        group.id.uuidString.withCString { id in
            group.anchor.uuidString.withCString { anchor in
                selected.withCString { selected in
                    for (index, pane) in group.tabIDs.enumerated() {
                        pane.uuidString.withCString { pane in
                            visitor(context, id, anchor, desktopSplitLayout(group.layout), selected, pane, Int32(index))
                        }
                    }
                }
            }
        }
    }
}

private func desktopSplitLayout(_ layout: SplitLayout) -> Int32 {
    switch layout {
    case .sideBySide: 0
    case .stacked: 1
    case .columns: 2
    case .leadingColumn: 3
    case .trailingColumn: 4
    case .topRow: 5
    case .bottomRow: 6
    case .grid: 7
    }
}
