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

@c(aven_core_links_assign_website)
public func assignDesktopLinksWebsite(
    _ handle: UnsafeMutableRawPointer?, _ input: UnsafePointer<CChar>?,
    _ expected: UnsafePointer<CChar>?, _ requested: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        let id = { (value: UnsafePointer<CChar>?) in
            value.flatMap { String(validatingCString: $0) }.flatMap(UUID.init(uuidString:))
        }
        guard let handle else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        guard let input = input.flatMap({ String(validatingCString: $0) }),
            input.utf8.count <= 16_384, let host = WebsiteProfile.host(from: input),
            expected == nil || id(expected) != nil, requested == nil || id(requested) != nil,
            id(requested).map({ owner.profileIsAccessible($0) }) ?? true
        else { throw WorkspaceStatus.invalid }
        let prior = id(expected), target = id(requested)
        try owner.mutate { workspace in
            guard workspace.websiteProfiles?[host] == prior,
                workspace.setWebsiteProfile(target, for: host, isPrivate: false)
            else { throw WorkspaceStatus.invalid }
        }
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

@c(aven_core_workspace_external_page)
public func desktopExternalPage(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ address: UnsafePointer<CChar>?,
    _ space: UnsafePointer<CChar>?, _ ownerProfile: UnsafePointer<CChar>?, _ readyProfile: UnsafePointer<CChar>?,
    _ commit: Int32, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let address, let value = String(validatingCString: address), let url = URL(string: value),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
            let space, let target = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
            let ownerProfile, let expected = String(validatingCString: ownerProfile).flatMap(UUID.init(uuidString:)),
            commit == 0 || commit == 1
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let window = child.flatMap { owner.regularWindow(for: $0)?.id }
        guard child == nil || window != nil, !owner.visiting else { throw WorkspaceStatus.invalid }
        func profile(in workspace: Workspace) throws -> (Int, UUID) {
            guard workspace.selectedSpaceID == target, let index = workspace.spaceIndex(target),
                workspace.spaces[index].profileID == expected, owner.spaceIsAccessible(target)
            else { throw WorkspaceStatus.invalid }
            let navigation =
                workspace.spaces[index].protection == nil
                ? workspace.websiteProfile(for: url, isPrivate: false) ?? expected : expected
            guard workspace.canUseProfile(navigation, inSpace: target), owner.profileIsAccessible(navigation)
            else { throw WorkspaceStatus.unsupported }
            return (index, navigation)
        }
        let result: UUID
        if commit == 0 {
            guard let workspace = owner.commandSnapshot(in: window) else { throw WorkspaceStatus.invalid }
            result = try profile(in: workspace).1
        } else {
            guard let readyProfile,
                let ready = String(validatingCString: readyProfile).flatMap(UUID.init(uuidString:))
            else { throw WorkspaceStatus.invalid }
            result = try owner.mutate(in: window ?? owner.primaryWindowID) { workspace in
                let (index, navigation) = try profile(in: workspace)
                guard navigation == ready else { throw WorkspaceStatus.invalid }
                let tab = workspace.appendNavigationTab(url, profileID: navigation, inSpace: index)
                guard workspace.selectTab(tab, visitedAt: Date()) else { throw WorkspaceStatus.invalid }
                return tab
            }
        }
        outcome(.ok, status: status, error: error)
        return copyString(result.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

// Host-only page-creation transaction: the caller must have no live page for
// this tab, load the returned profile, then commit immediately before adoption.
extension DesktopWorkspace {
    func restoredPageProfile(
        in child: UUID?, tab: UUID, space: UUID, expectedProfile: UUID,
        expectedURL: String, readyProfile: UUID?
    ) throws -> UUID {
        guard !visiting, let snapshot = commandSnapshot(in: child) else { throw WorkspaceStatus.invalid }
        func page(in workspace: Workspace) throws -> CreatedPage {
            guard let index = workspace.spaceIndex(space),
                workspace.spaces[index].tabs.contains(where: { $0.id == tab && $0.url.absoluteString == expectedURL }),
                workspace.profile(forTab: tab) == expectedProfile,
                canManageTab(tab, in: space, workspace: workspace), spaceIsAccessible(space),
                let page = workspace.createdPage(for: tab, isPrivate: false), isDesktopPage(page.tab.url),
                workspace.canUseProfile(page.profile, inSpace: space), profileIsAccessible(page.profile)
            else { throw WorkspaceStatus.invalid }
            return page
        }
        let wanted = try page(in: snapshot)
        guard let readyProfile else { return wanted.profile }
        guard wanted.profile == readyProfile else { throw WorkspaceStatus.invalid }
        if !wanted.changesBinding { return wanted.profile }
        return try mutate(in: child ?? primaryWindowID) { workspace in
            let current = try page(in: workspace)
            guard current.profile == readyProfile else { throw WorkspaceStatus.invalid }
            workspace.acceptPageBinding(current)
            guard workspace.profile(forTab: tab) == readyProfile else { throw WorkspaceStatus.unsupported }
            return readyProfile
        }
    }
}

@c(aven_core_workspace_restore_page_profile)
public func restoreDesktopPageProfile(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?,
    _ tab: UnsafePointer<CChar>?, _ space: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?,
    _ readyProfile: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let tab, let tabID = String(validatingCString: tab).flatMap(UUID.init(uuidString:)),
            let space, let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
            let profile, let profileID = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
            let address, let url = String(validatingCString: address), url.utf8.count <= 16_384
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let window = child.flatMap(owner.regularWindow(for:))
        guard child == nil || window != nil else { throw WorkspaceStatus.invalid }
        let ready = readyProfile.flatMap { String(validatingCString: $0).flatMap(UUID.init(uuidString:)) }
        guard readyProfile == nil || ready != nil else { throw WorkspaceStatus.invalid }
        let result = try owner.restoredPageProfile(
            in: window?.id, tab: tabID, space: spaceID, expectedProfile: profileID, expectedURL: url,
            readyProfile: ready)
        outcome(.ok, status: status, error: error)
        return copyString(result.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}
