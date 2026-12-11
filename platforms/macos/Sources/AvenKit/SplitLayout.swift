import AvenCore
import Foundation

public typealias SplitLayout = AvenCore.SplitLayout
public typealias AvenSplit = AvenCore.AvenSplit
public typealias SplitSizing = AvenCore.SplitSizing
public typealias TabPlacement = AvenCore.TabPlacement

extension AvenStore {
    @discardableResult
    public func resizeSplit(_ id: UUID, sizing: SplitSizing?) -> Bool {
        guard !isSpaceLocked(workspace.selectedSpaceID), let split = space.activeSplit, split.id == id,
            Set(visibleTabIDs) == Set(split.tabIDs)
        else { return false }
        let index = spaceIndex
        guard applyWorkspace({ $0.spaces[index].resizeSplit(id, sizing: sizing) }) else { return false }
        persist()
        return true
    }
}
