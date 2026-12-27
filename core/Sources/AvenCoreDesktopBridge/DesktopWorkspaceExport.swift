import AvenCore
import Foundation

// Capture a value on the workspace thread. Only the detached snapshot crosses
// to the file worker, which uses the same portable export policy as macOS.
final class DesktopWorkspaceExport {
    let snapshot: Workspace

    // Restore uses the original workspace's lock, never a selected profile
    // path. Ordinary exports can still outlive the workspace.
    weak var file: WorkspaceFile?

    init(_ snapshot: Workspace, file: WorkspaceFile) {
        self.file = file
        self.snapshot = snapshot
    }
}

@c(aven_core_workspace_export_capture)
public func desktopWorkspaceExportCapture(_ workspace: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    guard let workspace else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    guard !owner.visiting, let snapshot = owner.rawSnapshot else { return nil }
    return Unmanaged.passRetained(DesktopWorkspaceExport(snapshot, file: owner.file)).toOpaque()
}

public typealias DesktopWorkspaceExportBytes =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>, Int32) -> Int32

@c(aven_core_workspace_export_write)
public func desktopWorkspaceExportWrite(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ write: DesktopWorkspaceExportBytes?
) -> Int32 {
    guard let handle, let write else { return 0 }
    let snapshot = Unmanaged<DesktopWorkspaceExport>.fromOpaque(handle).takeUnretainedValue().snapshot
    guard let data = try? WorkspaceSnapshot.export(snapshot), !data.isEmpty,
        data.count <= WorkspaceRestorePolicy.maximumBackupSize, let count = Int32(exactly: data.count)
    else { return 0 }
    return data.withUnsafeBytes { bytes in
        guard let start = bytes.bindMemory(to: UInt8.self).baseAddress else { return 0 }
        return write(context, start, count)
    }
}

@c(aven_core_workspace_export_close)
public func desktopWorkspaceExportClose(_ handle: UnsafeMutableRawPointer?) {
    guard let handle else { return }
    Unmanaged<DesktopWorkspaceExport>.fromOpaque(handle).release()
}
