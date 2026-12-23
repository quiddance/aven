import Foundation

/// Window-local organization selection; it never becomes saved workspace state.
public struct TabSelection: Equatable, Sendable {
    public private(set) var spaceID: UUID?
    public private(set) var ids = Set<UUID>()

    public init() {}

    package init(spaceID: UUID, ids: Set<UUID>) {
        self.spaceID = spaceID
        self.ids = ids
    }

    public mutating func click(
        _ id: UUID, in space: UUID, order: [UUID], active: UUID?, range: Bool, individual: Bool
    ) {
        if spaceID != space { self = Self() }
        spaceID = space
        if range, let active, let start = order.firstIndex(of: active), let end = order.firstIndex(of: id) {
            let interval = Set(order[min(start, end)...max(start, end)])
            ids = individual ? ids.union(interval) : interval
        } else if individual {
            if ids.isEmpty, let active, order.contains(active) { ids.insert(active) }
            if !ids.insert(id).inserted { ids.remove(id) }
        } else {
            ids = [id]
        }
    }

    public mutating func retain(_ available: Set<UUID>, in space: UUID) {
        guard spaceID == space else { self = Self(); return }
        ids.formIntersection(available)
        if ids.isEmpty { self = Self() }
    }
}

extension AvenSpace {
    package func selectionOrder(
        manager: Bool = false, includingHidden: Bool = false, openTabIDs: Set<UUID> = []
    ) -> [UUID] {
        let standalone = standaloneTabs
        var result = standalone.filter(\.isEssential).map(\.id)
        if manager || includingHidden || !pinsCollapsed {
            for item in pinnedItems {
                switch item {
                case .tab(let id): result.append(id)
                case .folder(let id):
                    if let folder = folders.first(where: { $0.id == id }) {
                        result += sidebarFolderTabs(
                            folder, openTabIDs: openTabIDs, collapsed: includingHidden ? false : nil
                        ).map(\.id)
                    }
                }
            }
        }
        result += sidebarTabRows.flatMap { tab in split(containing: tab.id)?.tabIDs ?? [tab.id] }
        return result
    }
}

/// Remember which Spaces need a new selection before closing any pane.
/// Closing a live pin resets it, so a surviving row can still be in the batch.
package struct TabBatchClose {
    private let closing: Set<UUID>
    package let affectedSpaces: Set<UUID>

    package init(ids: [UUID], in spaces: [AvenSpace]) {
        let members = Set(ids)
        closing = members
        affectedSpaces = Set(
            spaces.compactMap { space in
                space.selectedTabID.map(members.contains) == true ? space.id : nil
            })
    }

    package func tabForClose(_ tab: AvenTab, unloadedPin: Bool) -> AvenTab {
        tab.liveItem != nil || unloadedPin ? tab.removedPin() : tab
    }

    package func selectSurvivor(in space: inout AvenSpace) {
        guard affectedSpaces.contains(space.id) else { return }
        space.selectedTabID = space.tabs.last { !closing.contains($0.id) }?.id
    }
}

package struct TabBatchTransfer {
    package enum Decision {
        case rejected(TabTransfer.Rejection), ready(Plan)
    }

    package struct Plan {
        package let workspace: Workspace
        package let replacements: [UUID: UUID]
        package let moved: [UUID]
    }

    package let ids: [UUID]
    package let destination: UUID
    package let placement: TabPlacement
    package var before: UUID?
    package let beforeFolder: UUID?

    package init(ids: [UUID], destination: UUID, placement: TabPlacement, before: UUID?, beforeFolder: UUID? = nil) {
        self.ids = ids
        self.destination = destination
        self.placement = placement
        self.before = before
        self.beforeFolder = beforeFolder
    }

    package func rejection(in workspace: Workspace, isPrivate: Bool) -> TabTransfer.Rejection? {
        guard !ids.isEmpty, Set(ids).count == ids.count,
            let target = workspace.spaces.first(where: { $0.id == destination }),
            before == nil || target.tabs.contains(where: { $0.id == before })
        else { return .unavailable }
        if placement == .essentials {
            let existing = Set(target.tabs.filter(\.isEssential).map(\.id))
            if existing.union(ids).count > AvenSpace.essentialsLimit { return .essentialsFull }
        }
        for id in ids {
            let request = TabTransfer(
                tabID: id, destinationID: destination, placement: placement, before: before, activate: false,
                beforeFolder: beforeFolder)
            switch request.decide(in: workspace, isPrivate: isPrivate, hasLivePage: false) {
            case .rejected(let reason): return reason
            case .needsUnload: return .unavailable
            case .ready, .unchanged: break
            }
        }
        return nil
    }

    package func decide(in workspace: Workspace, isPrivate: Bool) -> Decision {
        if let reason = rejection(in: workspace, isPrivate: isPrivate) { return .rejected(reason) }
        if let before, ids.contains(before) { return .ready(Plan(workspace: workspace, replacements: [:], moved: [])) }
        var updated = workspace
        var replacements = [UUID: UUID]()
        let members = Set(ids)
        for id in ids {
            guard let source = updated.tabLocation(id) else { return .rejected(.unavailable) }
            // Reordering a split row must never carry unselected panes along with its anchor.
            let split = updated.spaces[source.space].split(containing: id)
            let partial = split?.tabIDs.contains { !members.contains($0) } == true
            if partial || placement != .tabs || updated.spaces[source.space].id != destination {
                _ = updated.spaces[source.space].removeSplitTab(id)
            }
            let request = TabTransfer(
                tabID: id, destinationID: destination, placement: placement, before: before, activate: false,
                beforeFolder: beforeFolder)
            switch request.decide(in: updated, isPrivate: isPrivate, hasLivePage: false) {
            case .ready(let plan):
                let replacement = plan.replacesIdentity ? UUID() : id
                guard let next = plan.applying(to: updated, replacementID: replacement, hasLivePage: false) else {
                    return .rejected(.unavailable)
                }
                if replacement != id { replacements[id] = replacement }
                updated = next
            case .unchanged: break
            case .rejected(let reason): return .rejected(reason)
            case .needsUnload: return .rejected(.unavailable)
            }
        }
        return .ready(Plan(workspace: updated, replacements: replacements, moved: ids))
    }
}
