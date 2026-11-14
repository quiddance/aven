import AvenCore
import Foundation

public typealias WebsiteProfileVisitor =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void

@c(aven_core_workspace_visit_website_profiles)
public func visitWebsiteProfiles(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: WebsiteProfileVisitor?
) {
    guard let handle, let visitor else { return }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    owner.visitSnapshot { workspace in
        let rules = workspace.websiteProfiles ?? [:]
        for (host, profile) in rules.sorted(by: { $0.key < $1.key }) {
            host.withCString { host in
                profile.uuidString.withCString { visitor(context, host, $0) }
            }
        }
    }
}

@c(aven_core_workspace_can_assign_website_profile)
public func canAssignWebsiteProfile(
    _ handle: UnsafeMutableRawPointer?, _ input: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let input, let host = String(validatingCString: input),
        let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot
    else { return 0 }
    return workspace.canAddWebsiteRule(host, profile: id) ? 1 : 0
}

@c(aven_core_workspace_set_website_profile)
public func setWebsiteProfile(
    _ handle: UnsafeMutableRawPointer?, _ input: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        let id = profile.flatMap { String(validatingCString: $0).flatMap(UUID.init(uuidString:)) }
        guard let handle, let input, let host = String(validatingCString: input), profile == nil || id != nil
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try owner.mutate { workspace in
            guard workspace.setWebsiteProfile(id, for: host, isPrivate: false) else {
                throw WorkspaceStatus.invalid
            }
        }
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}
