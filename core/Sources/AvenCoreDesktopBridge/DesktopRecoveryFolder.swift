import AvenCore
import Foundation

public typealias DesktopRecoveryDirectorySink = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>) -> Void

// Derive this from the workspace file, never the selected Space's browsing
// profile. The platform checks existence and opens the directory on demand.
@c(aven_core_workspace_recovery_directory)
public func desktopWorkspaceRecoveryDirectory(
    _ workspace: UnsafeMutableRawPointer?, _ sink: UnsafeMutableRawPointer?, _ receive: DesktopRecoveryDirectorySink?
) -> Int32 {
    guard let workspace, let receive else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    guard !owner.visiting else { return 0 }
    let directory = owner.file.recoveryDirectory
    return directory.withUnsafeFileSystemRepresentation { path in
        guard let path else { return 0 }
        receive(sink, path)
        return 1
    }
}
