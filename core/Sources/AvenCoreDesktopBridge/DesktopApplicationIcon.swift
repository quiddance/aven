import AvenCore
import Foundation

private let desktopApplicationIcons = ["ivory", "cobalt", "midnight", "ember"]

@c(aven_core_workspace_get_application_icon)
public func getDesktopApplicationIcon(_ handle: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>? {
    guard let handle,
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot
    else { return nil }
    return copyString((workspace.preferences ?? BrowserPreferences()).icon)
}

@c(aven_core_workspace_set_application_icon)
public func setDesktopApplicationIcon(
    _ handle: UnsafeMutableRawPointer?, _ expected: UnsafePointer<CChar>?, _ choice: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let handle, let expected = expected.flatMap({ String(validatingCString: $0) }),
            let choice = choice.flatMap({ String(validatingCString: $0) }),
            desktopApplicationIcons.contains(expected), desktopApplicationIcons.contains(choice)
        else { throw WorkspaceStatus.invalid }
        let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try desktop.mutate { workspace in
            guard (workspace.preferences ?? BrowserPreferences()).icon == expected else {
                throw WorkspaceStatus.invalid
            }
            if expected != choice {
                guard workspace.updateBrowserPreferences({ $0.icon = choice }) != nil else {
                    throw WorkspaceStatus.invalid
                }
            }
        }
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}
