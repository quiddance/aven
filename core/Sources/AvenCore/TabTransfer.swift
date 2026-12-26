import Foundation

public struct TabTransfer: Equatable, Sendable {
    public enum Rejection: Equatable, Sendable {
        case unavailable, essentialsFull
    }

    public enum Decision: Equatable, Sendable {
        case rejected(Rejection), unchanged, ready(Plan), needsUnload(sourceID: UUID)
    }

    public let tabID: UUID
    package let destinationID: UUID
    let placement: TabPlacement?
    let before: UUID?
    let beforeFolder: UUID?
    let activate: Bool

    public init(
        tabID: UUID, destinationID: UUID, placement: TabPlacement?, before: UUID?, activate: Bool,
        beforeFolder: UUID? = nil
    ) {
        self.tabID = tabID
        self.destinationID = destinationID
        self.placement = placement
        self.before = before
        self.activate = activate
        self.beforeFolder = beforeFolder
    }

    public func decide(
        in workspace: Workspace, isPrivate: Bool, hasLivePage: Bool, approvedSource: UUID? = nil
    ) -> Decision {
        guard !isPrivate || placement == .tabs, let source = workspace.tabLocation(tabID),
            let destination = workspace.spaces.firstIndex(where: { $0.id == destinationID })
        else { return .rejected(.unavailable) }
        let sourceSpace = workspace.spaces[source.space]
        let targetSpace = workspace.spaces[destination]
        let tab = sourceSpace.tabs[source.tab]
        if tab.folioID != nil && placement != nil && placement != .tabs {
            return .rejected(.unavailable)
        }
        if let beforeFolder {
            guard before == nil, let anchor = targetSpace.folders.first(where: { $0.id == beforeFolder }),
                placement == (anchor.parentID.map(TabPlacement.folder) ?? .pins)
            else { return .rejected(.unavailable) }
        }
        guard workspace.acceptsLiveFolderMove(tab: tabID, toSpace: destinationID, placement: placement) else {
            return .rejected(.unavailable)
        }
        guard approvedSource == nil || approvedSource == sourceSpace.id else { return .rejected(.unavailable) }
        if case .folder(let id) = placement, !targetSpace.folders.contains(where: { $0.id == id }) {
            return .rejected(.unavailable)
        }
        let essential = placement.map { $0 == .essentials } ?? tab.isEssential
        if source.space != destination && tab.isSharedEssential { return .rejected(.unavailable) }
        if essential, workspace.sharesEssentials, targetSpace.protection == nil,
            !AvenTab.canShareEssential(tab.pinnedURL ?? tab.url)
        {
            return .rejected(.unavailable)
        }
        if essential, !(source.space == destination && tab.isEssential),
            targetSpace.tabs.filter(\.isEssential).count >= AvenSpace.essentialsLimit
        {
            return .rejected(.essentialsFull)
        }
        if before == tabID { return source.space == destination ? .unchanged : .rejected(.unavailable) }
        if source.space == destination && placement == nil { return .unchanged }
        let rekey = Self.replacesIdentity(tab, from: sourceSpace, to: targetSpace)
        if rekey && hasLivePage && approvedSource == nil { return .needsUnload(sourceID: sourceSpace.id) }
        return .ready(
            Plan(
                request: self, sourceIndex: source.space, tabIndex: source.tab, destinationIndex: destination,
                sourceID: sourceSpace.id, isPrivate: isPrivate, approvedSource: approvedSource, replacesIdentity: rekey)
        )
    }

    static func replacesIdentity(_ tab: AvenTab, from source: AvenSpace, to destination: AvenSpace) -> Bool {
        if source.id != destination.id, source.protection != nil || destination.protection != nil { return true }
        return tab.profileID == nil && source.profileID != destination.profileID
    }

    public struct Plan: Equatable, Sendable {
        let request: TabTransfer
        let sourceIndex: Int
        let tabIndex: Int
        let destinationIndex: Int
        let sourceID: UUID
        let isPrivate: Bool
        let approvedSource: UUID?
        public let replacesIdentity: Bool
        public var movesBetweenSpaces: Bool { sourceIndex != destinationIndex }

        /// Apply on the same executor as the current workspace and renderer registry.
        public func applying(to workspace: Workspace, replacementID: UUID, hasLivePage: Bool) -> Workspace? {
            guard
                case .ready(let current) = request.decide(
                    in: workspace, isPrivate: isPrivate, hasLivePage: hasLivePage, approvedSource: approvedSource),
                current == self, !replacesIdentity || workspace.tabLocation(replacementID) == nil
            else { return nil }
            var updated = workspace
            let moving = removeTab(from: &updated)
            insertTab(moving, replacementID: replacementID, in: &updated)
            return updated
        }

        package func removeTab(from workspace: inout Workspace) -> AvenTab {
            workspace.spaces[sourceIndex].tabs.remove(at: tabIndex)
        }

        package func insertTab(_ tab: AvenTab, replacementID: UUID, in workspace: inout Workspace) {
            var moving = tab
            if replacesIdentity {
                moving.id = replacementID
                if workspace.tabNavigation?.removeValue(forKey: tab.id) != nil,
                    workspace.tabNavigation?.isEmpty == true
                {
                    workspace.tabNavigation = nil
                }
            }
            if movesBetweenSpaces {
                moving.connectionID = nil
                moving.localEssentialSlot = nil
                moving.essentialLink = nil
                if workspace.spaces[sourceIndex].protection != nil
                    || workspace.spaces[destinationIndex].protection != nil
                {
                    moving.profileID = nil
                }
                moving.folderID = nil
                let remainingSplit = workspace.spaces[sourceIndex].removeSplitTab(request.tabID)
                if workspace.spaces[sourceIndex].selectedTabID == request.tabID {
                    workspace.spaces[sourceIndex].selectedTabID =
                        remainingSplit ?? workspace.spaces[sourceIndex].tabs.last?.id
                }
            }
            if let placement = request.placement {
                if !moving.pinned && placement != .tabs {
                    moving.pinnedURL = moving.url; moving.pinnedTitle = moving.title
                    moving.customTitle = moving.activeCustomTitle
                    moving.customTitleURL = nil
                }
                moving.pinned = placement != .tabs
                moving.essential = placement == .essentials ? true : nil
                if !moving.isEssential {
                    moving.localEssentialSlot = nil
                    moving.essentialLink = nil
                }
                if case .folder(let folderID) = placement { moving.folderID = folderID } else { moving.folderID = nil }
                if !moving.pinned { moving.pinnedURL = nil; moving.pinnedTitle = nil }
            }
            let insertion =
                request.before.flatMap { anchor in
                    workspace.spaces[destinationIndex].tabs.firstIndex { $0.id == anchor }
                } ?? workspace.spaces[destinationIndex].tabs.count
            workspace.spaces[destinationIndex].tabs.insert(moving, at: insertion)
            workspace.spaces[sourceIndex].prunePinnedOrder()
            if workspace.spaces[destinationIndex].defaultPinnedItems.contains(.tab(moving.id)) {
                workspace.spaces[destinationIndex].positionRootPin(
                    moving.id, before: request.before, beforeFolder: request.beforeFolder)
            }
            if let parent = moving.folderID, moving.liveItem == nil {
                let anchor =
                    request.beforeFolder.map(AvenSpace.PinnedItem.folder)
                    ?? request.before.map(AvenSpace.PinnedItem.tab)
                if workspace.spaces[destinationIndex].nestedOrder != nil
                    || workspace.spaces[destinationIndex].folders.contains(where: { $0.parentID == parent })
                {
                    workspace.spaces[destinationIndex].positionNested(.tab(moving.id), before: anchor)
                }
            }
            if request.activate {
                workspace.selectedSpaceID = request.destinationID
                workspace.spaces[destinationIndex].selectedTabID = moving.id
            }
        }
    }
}

public struct TabUnloadRequests: Sendable {
    private var active = [UUID: UUID]()
    package var pendingTabs: Dictionary<UUID, UUID>.Keys { active.keys }

    public init() {}

    public mutating func begin(for tabID: UUID) -> UUID? {
        guard active[tabID] == nil else { return nil }
        let request = UUID()
        active[tabID] = request
        return request
    }

    public mutating func cancel(for tabID: UUID) {
        active[tabID] = nil
    }

    public mutating func cancelAll() {
        active.removeAll()
    }

    public mutating func finish(_ request: UUID, for tabID: UUID, allowed: Bool, samePage: Bool) -> Bool {
        guard active[tabID] == request else { return false }
        cancel(for: tabID)
        return allowed && samePage
    }
}

package struct TabGrouping {
    package let sourceID: UUID
    package let destinationID: UUID
    package let replacesIdentity: Bool
    private let name: String
    private let destinationIndex: Int
    private let targetPin: UUID

    package init?(moving: UUID, beside pin: UUID, name: String, in workspace: Workspace) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard moving != pin, !name.isEmpty, let source = workspace.tabLocation(moving),
            let destination = workspace.tabLocation(pin)
        else { return nil }
        let sourceSpace = workspace.spaces[source.space]
        let targetSpace = workspace.spaces[destination.space]
        let target = targetSpace.tabs[destination.tab]
        guard target.pinned, !target.isEssential, target.folderID == nil,
            sourceSpace.tabs[source.tab].liveItem == nil,
            source.space == destination.space || !sourceSpace.tabs[source.tab].isSharedEssential
        else { return nil }
        self.name = name
        sourceID = sourceSpace.id
        destinationID = targetSpace.id
        destinationIndex = destination.space
        targetPin = pin
        replacesIdentity = TabTransfer.replacesIdentity(
            sourceSpace.tabs[source.tab], from: sourceSpace, to: targetSpace)
    }

    package func addFolder(to workspace: inout Workspace) -> UUID {
        let folder = AvenFolder(name: name)
        let order = workspace.spaces[destinationIndex].orderedRootItems
        workspace.spaces[destinationIndex].folders.append(folder)
        workspace.spaces[destinationIndex].pinnedOrder = order.map { $0 == .tab(targetPin) ? .folder(folder.id) : $0 }
        return folder.id
    }
}

extension Workspace {
    package func tabLocation(_ id: UUID) -> (space: Int, tab: Int)? {
        for space in spaces.indices {
            if let tab = spaces[space].tabs.firstIndex(where: { $0.id == id }) { return (space, tab) }
        }
        return nil
    }
}
