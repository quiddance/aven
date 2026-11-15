import AvenCore
import Foundation

package struct WorkspacePlacement: Equatable {
    package let space: UUID
    package let placement: TabPlacement?
    package let before: UUID?
    let groupWith: UUID?

    package init(space: UUID, placement: TabPlacement? = nil, before: UUID? = nil) {
        self.space = space
        self.placement = placement
        self.before = before
        groupWith = nil
    }

    init(space: UUID, groupWith: UUID) {
        self.space = space
        placement = nil
        before = nil
        self.groupWith = groupWith
    }

    package func isAvailable(for tab: UUID, in workspace: Workspace) -> Bool {
        guard groupWith == nil, let source = workspace.tabLocation(tab), let destination = workspace.spaceIndex(space)
        else {
            return false
        }
        let target = workspace.spaces[destination]
        if let split = workspace.spaces[source.space].split(containing: tab) {
            guard split.anchor == tab, source.space == destination, placement == .tabs else { return false }
        }
        if let before {
            guard let placement, target.dropMembers(in: placement, excluding: tab).contains(where: { $0.id == before })
            else { return false }
        }
        return true
    }

    package static func source(of tab: UUID, in workspace: Workspace) -> Self? {
        guard let location = workspace.tabLocation(tab) else { return nil }
        let space = workspace.spaces[location.space]
        return Self(space: space.id, placement: section(for: space.tabs[location.tab], in: space))
    }

    static func section(for tab: AvenTab, in space: AvenSpace) -> TabPlacement {
        tab.isEssential ? .essentials : space.dropPlacement(for: tab)
    }

    package static func reorder(_ tab: AvenTab, by step: Int, in space: AvenSpace) -> WorkspacePlacement? {
        let placement = section(for: tab, in: space)
        let memberIDs = space.dropMembers(in: placement, excluding: nil).map(\.id)
        guard let index = memberIDs.firstIndex(of: tab.id), memberIDs.indices.contains(index + step) else { return nil }
        return WorkspacePlacement(
            space: space.id, placement: placement,
            before: memberIDs.dropFirst(step < 0 ? index - 1 : index + 2).first)
    }
}
