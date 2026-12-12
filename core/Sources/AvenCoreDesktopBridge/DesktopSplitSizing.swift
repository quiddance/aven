import AvenCore
import Foundation

extension DesktopWorkspace {
    func resizeWindowSplit(
        in child: UUID?, space: UUID, selected: UUID, split: UUID, sizing: SplitSizing,
        workspaceRevision: inout UInt64, rowsRevision: inout UInt64, commit: Bool
    ) throws {
        guard !visiting, let revisions = commandRevisions(in: child),
            !commit || (workspaceRevision == revision && rowsRevision == revisions.rows),
            !hasPresentedQuickView(in: child), var snapshot = commandSnapshot(in: child)
        else { throw WorkspaceStatus.invalid }
        func apply(_ workspace: inout Workspace) throws {
            guard workspace.selectedSpaceID == space, let index = workspace.spaceIndex(space),
                workspace.spaces[index].selectedTabID == selected,
                let group = workspace.spaces[index].activeSplit, group.id == split,
                sizing.isValid(for: group.layout)
            else { throw WorkspaceStatus.invalid }
            try validateSplitMembers(group.tabIDs, in: workspace, space: index)
            guard workspace.spaces[index].resizeSplit(split, sizing: sizing) else { throw WorkspaceStatus.invalid }
        }
        if commit {
            try mutate(in: child ?? primaryWindowID, apply)
        } else {
            try apply(&snapshot)
            workspaceRevision = revision
            rowsRevision = revisions.rows
        }
    }
}

@c(aven_core_workspace_split_sizing_in_window)
public func desktopSplitSizing(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ space: UnsafePointer<CChar>?,
    _ split: UnsafePointer<CChar>?, _ primary: UnsafeMutablePointer<Double>?,
    _ secondary: UnsafeMutablePointer<Double>?, _ tertiary: UnsafeMutablePointer<Double>?,
    _ axis: UnsafeMutablePointer<Int32>?
) -> Int32 {
    guard let workspace, let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
        let split, let splitID = String(validatingCString: split).flatMap(UUID.init(uuidString:)),
        let primary, let secondary, let tertiary, let axis
    else { return WorkspaceStatus.invalid.rawValue }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    let window = child.flatMap { owner.regularWindow(for: $0) }
    guard child == nil || window != nil, let snapshot = owner.commandSnapshot(in: window?.id),
        snapshot.selectedSpaceID == spaceID, let index = snapshot.spaceIndex(spaceID),
        let group = snapshot.spaces[index].splits.first(where: { $0.id == splitID })
    else { return WorkspaceStatus.invalid.rawValue }
    let sizing = group.sizing ?? .defaults(for: group.layout)
    primary.pointee = sizing.primary
    secondary.pointee = sizing.secondary
    tertiary.pointee = sizing.tertiary
    axis.pointee = sizing.gridAxis == .rows ? 1 : sizing.gridAxis == .columns ? 2 : 0
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_workspace_resize_split_in_window)
public func resizeDesktopSplit(
    _ workspace: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ phase: Int32,
    _ space: UnsafePointer<CChar>?, _ selected: UnsafePointer<CChar>?, _ split: UnsafePointer<CChar>?,
    _ primary: Double, _ secondary: Double, _ tertiary: Double, _ axis: Int32,
    _ workspaceRevision: UnsafeMutablePointer<UInt64>?, _ rowsRevision: UnsafeMutablePointer<UInt64>?
) -> Int32 {
    do {
        guard let workspace, phase == 0 || phase == 1, (0...2).contains(axis),
            let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
            let selected, let selectedID = String(validatingCString: selected).flatMap(UUID.init(uuidString:)),
            let split, let splitID = String(validatingCString: split).flatMap(UUID.init(uuidString:)),
            let workspaceRevision, let rowsRevision
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
        let window = child.flatMap { owner.regularWindow(for: $0) }
        guard child == nil || window != nil else { throw WorkspaceStatus.invalid }
        try owner.resizeWindowSplit(
            in: window?.id, space: spaceID, selected: selectedID, split: splitID,
            sizing: SplitSizing(
                primary: primary, secondary: secondary, tertiary: tertiary,
                gridAxis: axis == 1 ? .rows : axis == 2 ? .columns : nil),
            workspaceRevision: &workspaceRevision.pointee, rowsRevision: &rowsRevision.pointee, commit: phase == 1)
        return WorkspaceStatus.ok.rawValue
    } catch {
        return (error as? WorkspaceStatus ?? .ioError).rawValue
    }
}
