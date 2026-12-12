import Foundation

struct DesktopProfileReplacement {
    let tab: UUID
    let space: UUID
    let profile: UUID
    let sourceAddress: String
    let destination: URL

    init(
        tab: UnsafePointer<CChar>?, space: UnsafePointer<CChar>?, profile: UnsafePointer<CChar>?,
        source: UnsafePointer<CChar>?, destination: UnsafePointer<CChar>?
    ) throws {
        guard let tab = profileReplacementUUID(tab), let space = profileReplacementUUID(space),
            let profile = profileReplacementUUID(profile),
            let source = source.flatMap(String.init(validatingCString:)),
            let destination = destination.flatMap(String.init(validatingCString:))
        else { throw WorkspaceStatus.invalid }
        _ = try browserURL(source)
        self.tab = tab
        self.space = space
        self.profile = profile
        sourceAddress = source
        self.destination = try browserURL(destination)
    }
}

@c(aven_core_workspace_prepare_profile_replacement)
public func prepareWorkspaceProfileReplacement(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ space: UnsafePointer<CChar>?, _ sourceProfile: UnsafePointer<CChar>?,
    _ sourceAddress: UnsafePointer<CChar>?, _ destination: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle else { throw WorkspaceStatus.invalid }
        let request = try DesktopProfileReplacement(
            tab: tab, space: space, profile: sourceProfile, source: sourceAddress, destination: destination)
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let target = try workspace.prepareProfileReplacement(request, from: source.map(DesktopRegularWindow.fromHandle))
        outcome(.ok, status: status, error: nil)
        return copyString(target.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: nil)
        return nil
    }
}

@c(aven_core_workspace_commit_profile_replacement)
public func commitWorkspaceProfileReplacement(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ space: UnsafePointer<CChar>?, _ sourceProfile: UnsafePointer<CChar>?,
    _ sourceAddress: UnsafePointer<CChar>?, _ destination: UnsafePointer<CChar>?,
    _ verifiedTarget: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let target = profileReplacementUUID(verifiedTarget) else { throw WorkspaceStatus.invalid }
        let request = try DesktopProfileReplacement(
            tab: tab, space: space, profile: sourceProfile, source: sourceAddress, destination: destination)
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let replacement = try workspace.commitProfileReplacement(
            request, from: source.map(DesktopRegularWindow.fromHandle), verifiedTarget: target)
        outcome(.ok, status: status, error: error)
        return copyString(replacement.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_acknowledge_profile_replacement)
public func acknowledgeWorkspaceProfileReplacement(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ space: UnsafePointer<CChar>?, _ actualProfile: UnsafePointer<CChar>?,
    _ pendingAddress: UnsafePointer<CChar>?, _ committedAddress: UnsafePointer<CChar>?,
    _ title: UnsafePointer<CChar>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        let pageTitle = title.flatMap(String.init(validatingCString:))
        guard let handle, title == nil || pageTitle != nil else { throw WorkspaceStatus.invalid }
        let request = try DesktopProfileReplacement(
            tab: tab, space: space, profile: actualProfile, source: pendingAddress, destination: committedAddress)
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try workspace.acknowledgeProfileReplacement(
            request, from: source.map(DesktopRegularWindow.fromHandle), title: pageTitle ?? "")
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}

private func profileReplacementUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:))
}
