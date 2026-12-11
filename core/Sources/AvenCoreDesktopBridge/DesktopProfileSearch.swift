import AvenCore
import Foundation

@c(aven_core_workspace_mirror_search_preferences)
public func mirrorDesktopSearchPreferences(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ keyword: UnsafePointer<CChar>?,
    _ suggestions: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        guard let handle, let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
            let keyword, let value = String(validatingCString: keyword), suggestions == 0 || suggestions == 1
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let canonical = CanonicalProfilePreferences(["searchKeyword": value, "searchSuggestions": suggestions != 0])
        try owner.mutate { workspace in
            guard workspace.updateProfilePreferences(id, canonical.apply(to:)) else { throw WorkspaceStatus.invalid }
        }
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}

@c(aven_core_workspace_open_profile_search_settings)
public func openDesktopProfileSearchSettings(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ expectedSpace: UnsafePointer<CChar>?,
    _ expectedTab: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let expectedSpace,
            let space = String(validatingCString: expectedSpace).flatMap(UUID.init(uuidString:)),
            let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:))
        else { throw WorkspaceStatus.invalid }
        var tab: UUID?
        if let expectedTab {
            guard let expected = String(validatingCString: expectedTab).flatMap(UUID.init(uuidString:))
            else { throw WorkspaceStatus.invalid }
            tab = expected
        }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let source = child.map(DesktopRegularWindow.fromHandle)
        let created = try owner.openProfileSearchSettings(
            from: source, expectedSpace: space, expectedTab: tab, profile: id)
        outcome(.ok, status: status, error: error)
        return copyString(created.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}
