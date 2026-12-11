import AvenCore
import Foundation

final class DesktopGlanceReload {
    weak var owner: DesktopWorkspace?
    let source: UUID, page: UUID, profile: UUID, revision: UInt64
    let url: URL, title: String, space: UUID, target: UUID, spaceTitle: String
    struct Saved {
        let window: UUID?, tab: AvenTab, selectedSpace: UUID, selectedTab: UUID?
    }
    let pendingTabID = UUID()
    var saved: Saved?
    var published = false
    init?(owner: DesktopWorkspace, source: UUID, page: UUID, profile: UUID, space: UUID) {
        guard !owner.visiting, owner.profileIsAccessible(profile), let workspace = owner.snapshot,
            let session = owner.glances.openContext(for: source, page: page), session.profile == profile,
            let navigation = session.navigation, let index = workspace.spaceIndex(space),
            let target = Self.target(in: workspace, space: space, url: navigation.url),
            owner.profileIsAccessible(target),
            case .reload = AuxiliaryBrowsing.promotion(
                sourceProfile: profile, destinationProfile: target, isQuickView: session.kind.isQuickView,
                isMaximized: true)
        else { return nil }
        self.owner = owner; self.source = source; self.page = page; self.profile = profile
        revision = session.navigationRevision; url = navigation.url; title = navigation.title
        self.space = space; self.target = target; spaceTitle = workspace.spaces[index].name
    }
    static func target(in workspace: Workspace, space: UUID, url: URL) -> UUID? {
        guard let index = workspace.spaceIndex(space) else { return nil }
        let item = workspace.spaces[index]
        let target =
            item.protection == nil
            ? workspace.websiteProfile(for: url, isPrivate: false) ?? item.profileID : item.profileID
        return workspace.canUseProfile(target, inSpace: space) ? target : nil
    }
    func targetValid() -> Bool {
        guard let owner, !owner.visiting, let workspace = owner.snapshot, owner.profileIsAccessible(target),
            Self.target(in: workspace, space: space, url: url) == target
        else { return false }
        return true
    }
    func sourceValid() -> Bool {
        guard targetValid(), let owner, owner.profileIsAccessible(profile),
            let session = owner.glances.openContext(for: source, page: page), session.profile == profile,
            session.navigationRevision == revision, session.navigation?.url == url, session.navigation?.title == title
        else { return false }
        return true
    }
    func save(in child: OpaquePointer?) throws -> UUID {
        guard !published, saved == nil, sourceValid(), let owner else { throw WorkspaceStatus.invalid }
        let destination = child.flatMap(owner.regularWindow(for:))
        guard child == nil || destination != nil,
            let before = owner.commandSnapshot(in: destination?.id), let index = before.spaceIndex(space)
        else { throw WorkspaceStatus.invalid }
        let priorSpace = before.selectedSpaceID, priorTab = before.spaces[index].selectedTabID
        var created: AvenTab?
        try owner.mutate(in: destination?.id ?? owner.primaryWindowID) { workspace in
            guard Self.target(in: workspace, space: space, url: url) == target,
                let index = workspace.spaceIndex(space)
            else { throw WorkspaceStatus.invalid }
            guard workspace.tabLocation(pendingTabID) == nil else { throw WorkspaceStatus.invalid }
            _ = workspace.appendNavigationTab(url, profileID: target, inSpace: index)
            let tab = workspace.spaces[index].tabs.count - 1
            workspace.spaces[index].tabs[tab].id = pendingTabID
            workspace.spaces[index].tabs[tab].pendingWebNavigation = true
            created = workspace.spaces[index].tabs[tab]
        }
        guard let created else { throw WorkspaceStatus.invalid }
        saved = Saved(window: destination?.id, tab: created, selectedSpace: priorSpace, selectedTab: priorTab)
        return created.id
    }
    func rollback() throws {
        guard !published, let saved, let owner, !owner.visiting else { throw WorkspaceStatus.invalid }
        try owner.mutate(in: saved.window ?? owner.primaryWindowID) { workspace in
            guard let index = workspace.spaceIndex(space), workspace.selectedSpaceID == saved.selectedSpace,
                workspace.spaces[index].selectedTabID == saved.selectedTab,
                let tab = workspace.spaces[index].tabs.firstIndex(where: { $0.id == saved.tab.id }),
                workspace.spaces[index].tabs[tab] == saved.tab,
                workspace.tabNavigation?[saved.tab.id] == nil,
                workspace.spaceIndex(saved.selectedSpace) != nil,
                saved.selectedTab.map({ expected in workspace.spaces[index].tabs.contains(where: { $0.id == expected })
                }) ?? true
            else { throw WorkspaceStatus.invalid }
            workspace.spaces[index].tabs.remove(at: tab)
        }
        self.saved = nil
    }
    func ready() -> Bool {
        guard !published, targetValid(), let saved, let owner,
            let workspace = owner.commandSnapshot(in: saved.window), let location = workspace.tabLocation(saved.tab.id),
            workspace.selectedSpaceID == saved.selectedSpace,
            workspace.spaces[location.space].id == space,
            workspace.spaces[location.space].selectedTabID == saved.selectedTab,
            workspace.spaces[location.space].tabs[location.tab] == saved.tab
        else { return false }
        return true
    }
}
private func reloadUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap { String(validatingCString: $0) }.flatMap(UUID.init(uuidString:))
}
@c(aven_core_links_reload_plan)
public func createDesktopGlanceReload(
    _ handle: UnsafeMutableRawPointer?, _ source: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ space: UnsafePointer<CChar>?
) -> UnsafeMutableRawPointer? {
    guard let handle, let source = reloadUUID(source), let page = reloadUUID(page), let profile = reloadUUID(profile),
        let space = reloadUUID(space),
        let plan = DesktopGlanceReload(
            owner: Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue(), source: source, page: page,
            profile: profile, space: space)
    else { return nil }
    return Unmanaged.passRetained(plan).toOpaque()
}
public typealias DesktopGlanceReloadVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>
    ) -> Void
@c(aven_core_links_reload_visit)
public func visitDesktopGlanceReload(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visit: DesktopGlanceReloadVisitor?
) -> Int32 {
    guard let handle, let visit else { return 0 }
    let plan = Unmanaged<DesktopGlanceReload>.fromOpaque(handle).takeUnretainedValue()
    guard plan.saved == nil ? plan.sourceValid() : plan.ready() else { return 0 }
    plan.space.uuidString.withCString { space in
        plan.target.uuidString.withCString { profile in
            plan.spaceTitle.withCString { title in
                plan.url.absoluteString.withCString { url in
                    plan.pendingTabID.uuidString.withCString {
                        visit(context, space, profile, title, url, $0)
                    }
                }
            }
        }
    }
    return 1
}
@c(aven_core_links_reload_save)
public func saveDesktopGlanceReload(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle else { return nil }
    do {
        return copyString(
            try Unmanaged<DesktopGlanceReload>.fromOpaque(handle).takeUnretainedValue().save(in: child).uuidString)
    } catch let failure { outcome(failure as? WorkspaceStatus ?? .ioError, status: nil, error: error); return nil }
}
@c(aven_core_links_reload_rollback)
public func rollbackDesktopGlanceReload(_ handle: UnsafeMutableRawPointer?) -> Int32 {
    guard let handle else { return 0 }
    do { try Unmanaged<DesktopGlanceReload>.fromOpaque(handle).takeUnretainedValue().rollback(); return 1 } catch {
        return 0
    }
}
@c(aven_core_links_reload_ready)
public func publishDesktopGlanceReload(_ handle: UnsafeMutableRawPointer?) -> Int32 {
    guard let handle else { return 0 }
    let plan = Unmanaged<DesktopGlanceReload>.fromOpaque(handle).takeUnretainedValue()
    guard plan.ready() else { return 0 }; plan.published = true; return 1
}
@c(aven_core_links_reload_destroy)
public func destroyDesktopGlanceReload(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopGlanceReload>.fromOpaque(handle).release() }
}
