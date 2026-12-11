import AvenCore

private enum DesktopBrowserPreference: Int32 {
    case showFullURL = 0, quickViewShiftClick = 1, restoreSession = 2, warnBeforeQuitting = 3, automaticAppUpdates = 4,
        transparentWebContent = 5, automaticSiteStyleUpdates = 6, blockAds = 7, blockTrackers = 8,
        quickViewPinnedLinks = 9, externalLinksInGlance = 10

    var property: WritableKeyPath<BrowserPreferences, Bool> {
        switch self {
        case .showFullURL: \.showFullURL
        case .quickViewShiftClick: \.quickViewShiftClick
        case .restoreSession: \.restoreSession
        case .warnBeforeQuitting: \.warnBeforeQuitting
        case .automaticAppUpdates: \.automaticAppUpdates
        case .transparentWebContent: \.transparentWebContent
        case .automaticSiteStyleUpdates: \.automaticSiteStyleUpdates
        case .blockAds: \.contentBlocking.blockAds
        case .blockTrackers: \.contentBlocking.blockTrackers
        case .quickViewPinnedLinks: \.quickViewPinnedLinks
        case .externalLinksInGlance: \.externalLinksInGlance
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
                if preference == .restoreSession || preference == .transparentWebContent
                    || preference == .automaticSiteStyleUpdates || preference == .blockAds
                    || preference == .blockTrackers || preference == .externalLinksInGlance
                {
                    guard
                        workspace.updateBrowserPreferences({ preferences in
                            preferences[keyPath: preference.property] = enabled
                            if preference == .externalLinksInGlance { preferences.defaultLinkSpaceID = nil }
                        }) != nil
                    else {
                        throw WorkspaceStatus.invalid
                    }
                    return
                }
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
