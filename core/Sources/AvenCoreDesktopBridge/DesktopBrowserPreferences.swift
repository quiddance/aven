import AvenCore

private enum DesktopBrowserPreference: Int32 {
    case showFullURL, quickViewShiftClick

    var property: WritableKeyPath<BrowserPreferences, Bool> {
        switch self {
        case .showFullURL: \.showFullURL
        case .quickViewShiftClick: \.quickViewShiftClick
        }
    }
}

@c(aven_core_workspace_get_browser_preference)
public func getDesktopBrowserPreference(
    _ handle: UnsafeMutableRawPointer?, _ key: Int32, _ value: UnsafeMutablePointer<Int32>?
) -> Int32 {
    guard let handle, let value, let preference = DesktopBrowserPreference(rawValue: key),
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot
    else { return WorkspaceStatus.invalid.rawValue }
    value.pointee = (workspace.preferences ?? BrowserPreferences())[keyPath: preference.property] ? 1 : 0
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_workspace_set_browser_preference)
public func setDesktopBrowserPreference(
    _ handle: UnsafeMutableRawPointer?, _ key: Int32, _ value: Int32,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    if let handle, let preference = DesktopBrowserPreference(rawValue: key), value == 0 || value == 1 {
        let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        do {
            try desktop.mutate { workspace in
                var options = workspace.preferences ?? BrowserPreferences()
                let enabled = value == 1
                guard options[keyPath: preference.property] != enabled else { return }
                options[keyPath: preference.property] = enabled
                workspace.preferences = options
            }
            result = .ok
        } catch let failure {
            result = failure as? WorkspaceStatus ?? .ioError
        }
    } else {
        result = .invalid
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}
