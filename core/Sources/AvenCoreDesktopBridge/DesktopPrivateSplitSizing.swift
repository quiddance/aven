import AvenCore
import Foundation

@c(aven_core_private_window_split_sizing)
public func desktopPrivateSplitSizing(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ split: UnsafePointer<CChar>?,
    _ primary: UnsafeMutablePointer<Double>?, _ secondary: UnsafeMutablePointer<Double>?,
    _ tertiary: UnsafeMutablePointer<Double>?, _ axis: UnsafeMutablePointer<Int32>?
) -> Int32 {
    do {
        guard let handle, let generation,
            let expected = String(validatingCString: generation).flatMap(UUID.init(uuidString:)),
            let split, let id = String(validatingCString: split).flatMap(UUID.init(uuidString:)),
            let primary, let secondary, let tertiary, let axis
        else { throw WorkspaceStatus.invalid }
        let window = DesktopPrivateWindow.fromHandle(handle)
        guard window.generation == expected else { throw WorkspaceStatus.invalid }
        let sizing = try window.splitSizing(id)
        primary.pointee = sizing.primary
        secondary.pointee = sizing.secondary
        tertiary.pointee = sizing.tertiary
        axis.pointee = sizing.gridAxis == .rows ? 1 : sizing.gridAxis == .columns ? 2 : 0
        return WorkspaceStatus.ok.rawValue
    } catch {
        return (error as? WorkspaceStatus ?? .ioError).rawValue
    }
}

@c(aven_core_private_window_resize_split)
public func resizeDesktopPrivateSplit(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ phase: Int32,
    _ selected: UnsafePointer<CChar>?, _ split: UnsafePointer<CChar>?,
    _ primary: Double, _ secondary: Double, _ tertiary: Double, _ axis: Int32,
    _ revision: UnsafeMutablePointer<UInt64>?
) -> Int32 {
    do {
        guard let handle, let generation,
            let expected = String(validatingCString: generation).flatMap(UUID.init(uuidString:)),
            phase == 0 || phase == 1, (0...2).contains(axis),
            let selected, let selection = String(validatingCString: selected).flatMap(UUID.init(uuidString:)),
            let split, let id = String(validatingCString: split).flatMap(UUID.init(uuidString:)), let revision
        else { throw WorkspaceStatus.invalid }
        let window = DesktopPrivateWindow.fromHandle(handle)
        guard window.generation == expected else { throw WorkspaceStatus.invalid }
        try window.resizeSplit(
            selected: selection, split: id,
            sizing: SplitSizing(
                primary: primary, secondary: secondary, tertiary: tertiary,
                gridAxis: axis == 1 ? .rows : axis == 2 ? .columns : nil),
            expectedRevision: &revision.pointee, commit: phase == 1)
        return WorkspaceStatus.ok.rawValue
    } catch {
        return (error as? WorkspaceStatus ?? .ioError).rawValue
    }
}
