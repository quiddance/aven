import AppKit
import AvenCore

extension AvenStore {
    public var selectedSidebarTabIDs: [UUID] {
        guard let id = tabSelection.spaceID, !isSpaceLocked(id),
            let space = presentationWorkspace.spaces.first(where: { $0.id == id })
        else { return [] }
        return space.selectionOrder(includingHidden: true).filter { tabSelection.ids.contains($0) }
    }

    public func sidebarActionIDs(for id: UUID) -> [UUID] {
        tabSelection.ids.contains(id) ? selectedSidebarTabIDs : [id]
    }

    public func clearTabSelection() {
        if tabSelection != TabSelection() { tabSelection = TabSelection() }
    }

    func reconcileTabSelection(previous: Workspace) {
        guard let id = tabSelection.spaceID else { return }
        guard previous.selectedSpaceID == workspace.selectedSpaceID,
            let old = previous.spaces.first(where: { $0.id == id }),
            let current = workspace.spaces.first(where: { $0.id == id }),
            old.profileID == current.profileID, old.protection == current.protection, !isSpaceLocked(id)
        else { clearTabSelection(); return }
        var next = tabSelection
        next.retain(Set(current.tabs.map(\.id)), in: id)
        if next != tabSelection { tabSelection = next }
    }

    public func selectSidebarTab(_ id: UUID, range: Bool = false, individual: Bool = false) {
        guard let source = space(containingTab: id), !isSpaceLocked(source.id) else { return }
        if !range && !individual { selectTab(id); return }
        tabSelection.click(
            id, in: source.id,
            order: source.selectionOrder(
                manager: librarySection == .spaces, openTabIDs: openSidebarTabIDs(in: source)),
            active: source.selectedTabID, range: range, individual: individual)
    }

    public func canPlaceSidebarTabs(
        _ ids: [UUID], in placement: TabPlacement, before: UUID? = nil, beforeFolder: UUID? = nil,
        inSpace destination: UUID
    ) -> Bool {
        guard !isSpaceLocked(destination), ids.allSatisfy({ tab($0) != nil }) else { return false }
        return TabBatchTransfer(
            ids: ids, destination: destination, placement: placement, before: before, beforeFolder: beforeFolder
        )
        .rejection(in: workspace, isPrivate: isPrivate) == nil
    }

    public func placeSidebarTabs(
        _ ids: [UUID], in placement: TabPlacement, before: UUID? = nil, beforeFolder: UUID? = nil,
        inSpace destination: UUID
    ) {
        let request = TabBatchTransfer(
            ids: ids, destination: destination, placement: placement, before: before, beforeFolder: beforeFolder)
        guard !isSpaceLocked(destination), ids.allSatisfy({ tab($0) != nil }) else { return }
        guard case .ready(let plan) = request.decide(in: workspace, isPrivate: isPrivate) else {
            if placement == .essentials { showToast("Not enough room in Essentials", symbol: "square.grid.3x3") }
            return
        }
        let owners = ids.compactMap { space(containingTab: $0) }
        let retiring = Set(plan.replacements.keys)
        let target = plan.workspace.spaces.first(where: { $0.id == destination })
        let commit: () -> Void = { [weak self] in
            guard let self, self.session.snapshot(in: self.sessionWindowID) != nil,
                !self.isSpaceLocked(destination),
                self.workspace.spaces.first(where: { $0.id == destination })?.profileID == target?.profileID,
                self.workspace.spaces.first(where: { $0.id == destination })?.protection == target?.protection,
                zip(ids, owners).allSatisfy({ id, original in
                    guard let current = self.space(containingTab: id) else { return false }
                    return current.id == original.id && current.profileID == original.profileID
                        && current.protection == original.protection && !self.isSpaceLocked(current.id)
                }),
                case .ready(let current) = request.decide(in: self.workspace, isPrivate: self.isPrivate),
                Set(current.replacements.keys).isSubset(of: retiring)
            else { return }
            self.session.transferTabs(current, in: self.sessionWindowID)
            for id in current.replacements.keys {
                self.pages[id]?.setVisible(false)
                if self.engineOwner.pages.removeValue(forKey: id) != nil { self.engine?.closePage(id.uuidString) }
            }
            self.clearTabSelection()
            self.refreshWindowPages()
            self.persist()
        }
        if retiring.isEmpty {
            commit()
        } else {
            confirmClose(currentPages: { store in ids.filter { retiring.contains($0) }.compactMap { store.pages[$0] } })
            { allowed in
                if allowed { commit() }
            }
        }
    }

    public func closeSidebarTabs(_ ids: [UUID]) {
        guard !ids.isEmpty, Set(ids).count == ids.count, ids.allSatisfy({ tab($0) != nil }) else { return }
        let owners = ids.compactMap { space(containingTab: $0) }
        let deselect = Set(owners.filter { $0.selectedTabID.map(ids.contains) == true }.map(\.id))
        confirmClose(currentPages: { store in ids.compactMap { store.pages[$0] } }) { [weak self] allowed in
            guard let self, allowed,
                zip(ids, owners).allSatisfy({ id, owner in
                    self.space(containingTab: id)?.id == owner.id && self.tab(id) != nil
                })
            else { return }
            for id in ids {
                if let tab = self.tab(id) {
                    self.finishClosing(
                        tab.liveItem != nil || self.canRemoveUnloadedPin(id) ? tab.removedPin() : tab,
                        selectNext: false, refresh: false)
                }
            }
            for index in self.workspace.spaces.indices where deselect.contains(self.workspace.spaces[index].id) {
                self.workspace.spaces[index].selectedTabID =
                    self.workspace.spaces[index].tabs.last(where: { !ids.contains($0.id) })?.id
            }
            self.clearTabSelection()
            self.refreshWindowPages()
            self.persist()
        }
    }
}
