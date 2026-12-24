import AvenCore
import Foundation

// In a projection '-' marks hidden rows. In a close request the native owner
// uses it for pins verified as unloaded. Neither marker is a persisted state.
private struct SidebarIDs {
    var ordered: [UUID] = []
    var members: Set<UUID> = []
    var marked: Set<UUID> = []

    init?(_ text: String) {
        if text.isEmpty { return }
        for token in text.split(separator: ",", omittingEmptySubsequences: false) {
            let hasMarker = token.first == "-"
            guard let id = UUID(uuidString: String(token.dropFirst(hasMarker ? 1 : 0))),
                members.insert(id).inserted
            else { return nil }
            if hasMarker { marked.insert(id) }
            ordered.append(id)
        }
    }
}

@c(aven_core_sidebar_selection)
public func desktopSidebarSelection(
    _ space: UnsafePointer<CChar>?, _ active: UnsafePointer<CChar>?, _ clicked: UnsafePointer<CChar>?,
    _ ordered: UnsafePointer<CChar>?, _ selected: UnsafePointer<CChar>?, _ modifiers: Int32
) -> UnsafeMutablePointer<CChar>? {
    guard let space, let active, let clicked, let ordered, let selected, (0...3).contains(modifiers),
        let spaceID = argumentText(space).flatMap(UUID.init(uuidString:)),
        let rawActive = argumentText(active), rawActive.isEmpty || UUID(uuidString: rawActive) != nil,
        let rawClicked = argumentText(clicked), rawClicked.isEmpty == (modifiers == 0),
        let order = argumentText(ordered), let rows = SidebarIDs(order),
        let previous = argumentText(selected).flatMap(SidebarIDs.init), previous.marked.isEmpty
    else { return nil }
    var selection = TabSelection(spaceID: spaceID, ids: previous.members)
    selection.retain(rows.members, in: spaceID)
    if modifiers != 0 {
        guard let id = UUID(uuidString: rawClicked), rows.members.contains(id), !rows.marked.contains(id)
        else { return nil }
        selection.click(
            id, in: spaceID, order: rows.ordered.filter { !rows.marked.contains($0) },
            active: UUID(uuidString: rawActive), range: modifiers & 2 != 0, individual: modifiers & 1 != 0)
    }
    let result = zip(rows.ordered, order.split(separator: ",")).compactMap { id, token -> String? in
        guard selection.ids.contains(id) else { return nil }
        return String(token.dropFirst(rows.marked.contains(id) ? 1 : 0))
    }
    return copyString(result.joined(separator: ","))
}

struct DesktopSidebarBatch {
    let source: UUID
    let ids: [UUID]
    let unloaded: Set<UUID>

    init(resettingPinsIn space: AvenSpace) throws {
        source = space.id
        ids = space.pinResetIDs
        guard !ids.isEmpty else { throw WorkspaceStatus.unsupported }
        unloaded = []
    }

    init(_ text: String, in space: AvenSpace) throws {
        guard let rows = SidebarIDs(text), !rows.members.isEmpty else { throw WorkspaceStatus.invalid }
        source = space.id
        ids = space.selectionOrder(includingHidden: true).filter(rows.members.contains)
        guard ids.count == rows.members.count, Set(ids) == rows.members else { throw WorkspaceStatus.invalid }
        unloaded = rows.marked
    }

    func validate(in workspace: Workspace, destination: UUID, owner: DesktopWorkspace) throws {
        guard let from = workspace.spaces.first(where: { $0.id == source }),
            let to = workspace.spaces.first(where: { $0.id == destination }),
            owner.protectedAccess.isAccessible(from), owner.protectedAccess.isAccessible(to)
        else { throw WorkspaceStatus.invalid }
        for id in ids {
            guard let tab = from.tabs.first(where: { $0.id == id }), tab.pendingWebNavigation != true,
                !unloaded.contains(id) || tab.pinned, owner.canManageTab(id, in: source, workspace: workspace)
            else { throw WorkspaceStatus.invalid }
        }
    }

    func close(in updated: inout Workspace, index: Int) throws {
        let batch = TabBatchClose(ids: ids, in: [updated.spaces[index]])
        for id in ids {
            guard let tab = updated.spaces[index].tabs.first(where: { $0.id == id }),
                updated.finishClosing(batch.tabForClose(tab, unloadedPin: unloaded.contains(id)), selectNext: false)
                    != nil
            else { throw WorkspaceStatus.invalid }
        }
        batch.selectSurvivor(in: &updated.spaces[index])
    }

    func move(
        in workspace: Workspace, to destination: AvenSpace, placement: TabPlacement, before: UUID?
    ) throws -> TabBatchTransfer.Plan {
        guard unloaded.isEmpty, source == workspace.selectedSpaceID,
            source == destination.id || placement == .tabs, before.map({ !ids.contains($0) }) ?? true
        else { throw WorkspaceStatus.invalid }
        // Folder-first uses the folder UUID as a semantic anchor. A collapsed
        // projection can omit the first saved member or show only moving IDs.
        var before = before
        if let folder = before, placement == .folder(folder) {
            let moving = Set(ids)
            before = destination.dropMembers(in: placement, excluding: nil).first { !moving.contains($0.id) }?.id
        }
        let folderEdge = placement == .pins && destination.folders.contains { $0.id == before }
        if let before, !folderEdge {
            guard let anchor = destination.tabs.first(where: { $0.id == before }), anchor.pendingWebNavigation != true,
                (anchor.isEssential ? TabPlacement.essentials : destination.dropPlacement(for: anchor)) == placement
            else { throw WorkspaceStatus.invalid }
        }
        let transfer = TabBatchTransfer(
            ids: ids, destination: destination.id, placement: placement, before: folderEdge ? nil : before,
            beforeFolder: folderEdge ? before : nil)
        guard case .ready(let plan) = transfer.decide(in: workspace, isPrivate: false)
        else { throw WorkspaceStatus.unsupported }
        // Picked files and browser settings can reopen only as ordinary tabs
        // under the original identity. Reject the entire move before consent.
        guard let origin = workspace.spaces.first(where: { $0.id == source }) else { throw WorkspaceStatus.invalid }
        let moving = Set(ids)
        for tab in origin.tabs where moving.contains(tab.id) && !isDesktopPage(tab.url) {
            guard placement == .tabs, plan.replacements[tab.id] == nil else { throw WorkspaceStatus.unsupported }
        }
        return plan
    }
}
