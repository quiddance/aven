import AvenCore
import Foundation

private enum LinksPreference: Int32 {
    case globalGlance, modifierGlance, externalGlance, pinnedQuickView
    var property: WritableKeyPath<BrowserPreferences, Bool> {
        switch self {
        case .globalGlance: \.glanceGlobalShortcut
        case .modifierGlance: \.glanceModifierClick
        case .externalGlance: \.externalLinksInGlance
        case .pinnedQuickView: \.quickViewPinnedLinks
        }
    }
}
private func linksOwner(_ handle: UnsafeMutableRawPointer?) -> DesktopWorkspace? {
    handle.map { Unmanaged<DesktopWorkspace>.fromOpaque($0).takeUnretainedValue() }
}
private func linksUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap { String(validatingCString: $0) }.flatMap(UUID.init(uuidString:))
}
private func linksFailure(_ failure: Error, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    let status = failure as? WorkspaceStatus ?? .ioError
    outcome(status, status: nil, error: error)
    return status.rawValue
}
public typealias DesktopLinksSettingsVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, Int32, Int32, Int32, Int32
    ) -> Void
@c(aven_core_links_settings_visit)
public func visitDesktopLinksSettings(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopLinksSettingsVisitor?
) -> Int32 {
    guard let owner = linksOwner(handle), let visitor else { return 0 }
    var visited = false
    owner.visitSnapshot { workspace in
        let p = workspace.preferences ?? BrowserPreferences()
        visitor(
            context, p.glanceGlobalShortcut ? 1 : 0, p.glanceModifierClick ? 1 : 0,
            p.externalLinksInGlance ? 1 : 0, p.quickViewPinnedLinks ? 1 : 0, Int32(p.glanceArchiveHours))
        visited = true
    }
    return visited ? 1 : 0
}
@c(aven_core_links_settings_set)
public func setDesktopLinksPreference(
    _ handle: UnsafeMutableRawPointer?, _ key: Int32,
    _ expected: Int32, _ value: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let owner = linksOwner(handle), let key = LinksPreference(rawValue: key),
            [0, 1].contains(expected), [0, 1].contains(value)
        else { throw WorkspaceStatus.invalid }
        try owner.mutate { workspace in
            guard (workspace.preferences ?? BrowserPreferences())[keyPath: key.property] == (expected == 1),
                workspace.updateBrowserPreferences({ preferences in
                    preferences[keyPath: key.property] = value == 1
                    if key == .externalGlance { preferences.defaultLinkSpaceID = nil }
                }) != nil
            else { throw WorkspaceStatus.invalid }
        }
        return WorkspaceStatus.ok.rawValue
    } catch let failure { return linksFailure(failure, error) }
}

@c(aven_core_links_settings_set_archive)
public func setDesktopGlanceArchiveHours(
    _ handle: UnsafeMutableRawPointer?, _ expected: Int32,
    _ value: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let owner = linksOwner(handle), BrowserPreferences.isValidGlanceArchiveHours(Int(value)) else {
            throw WorkspaceStatus.invalid
        }
        try owner.mutate { workspace in
            guard (workspace.preferences ?? BrowserPreferences()).glanceArchiveHours == expected,
                workspace.updateBrowserPreferences({ $0.glanceArchiveHours = Int(value) }) != nil
            else { throw WorkspaceStatus.invalid }
        }
        return WorkspaceStatus.ok.rawValue
    } catch let failure { return linksFailure(failure, error) }
}
@c(aven_core_links_glance_touch)
public func touchDesktopLinksGlance(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ now: Double
) -> Int32 {
    guard let owner = linksOwner(handle), owner.canChangeAuxiliarySession, let id = linksUUID(id),
        let page = linksUUID(page), let profile = linksUUID(profile), owner.profileIsAccessible(profile),
        now.isFinite, now >= 0
    else { return 0 }
    return owner.glances.touch(id, page: page, profile: profile, at: Date(timeIntervalSince1970: now)) ? 1 : 0
}
@c(aven_core_links_glance_can_archive)
public func canArchiveDesktopLinksGlance(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ now: Double
) -> Int32 {
    guard let owner = linksOwner(handle), owner.canChangeAuxiliarySession, let workspace = owner.snapshot,
        let id = linksUUID(id), let page = linksUUID(page), let profile = linksUUID(profile),
        owner.profileIsAccessible(profile), now.isFinite, now >= 0,
        let session = owner.glances.openContext(for: id, page: page), !session.kind.isQuickView,
        session.profile == profile,
        let navigation = session.navigation, navigation.url == session.record.url,
        navigation.title == session.record.title,
        session.record.shouldArchive(
            now: Date(timeIntervalSince1970: now),
            hours: (workspace.preferences ?? BrowserPreferences()).glanceArchiveHours,
            quickView: false, keyWindow: false, audible: false, meeting: false,
            pictureInPicture: false, requiresConfirmation: false)
    else { return 0 }
    return 1
}
@c(aven_core_links_glance_archive)
public func archiveDesktopLinksGlance(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?,
    _ page: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ token: UnsafePointer<CChar>?,
    _ address: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?, _ now: Double,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let owner = linksOwner(handle), owner.canChangeAuxiliarySession,
            let id = linksUUID(id), let page = linksUUID(page), let profile = linksUUID(profile),
            let token = linksUUID(token), owner.profileIsAccessible(profile), now.isFinite, now >= 0,
            let session = owner.glances.closingContext(for: id, page: page, token: token), !session.kind.isQuickView,
            session.profile == profile,
            let address = address.flatMap({ String(validatingCString: $0) }),
            let title = title.flatMap({ String(validatingCString: $0) }), let navigation = session.navigation,
            navigation.url.absoluteString == address, navigation.title == title,
            session.record.url == navigation.url, session.record.title == title,
            ["http", "https"].contains(navigation.url.scheme?.lowercased() ?? ""), navigation.url.host != nil
        else { throw WorkspaceStatus.invalid }
        try owner.mutate { workspace in
            let count = workspace.archivedTabs?.count ?? 0
            guard
                session.record.shouldArchive(
                    now: Date(timeIntervalSince1970: now),
                    hours: (workspace.preferences ?? BrowserPreferences()).glanceArchiveHours,
                    quickView: false, keyWindow: false, audible: false, meeting: false,
                    pictureInPicture: false, requiresConfirmation: false),
                !(workspace.archivedTabs ?? []).contains(where: { $0.tab.id == id }),
                workspace.saveGlance(session.record), workspace.removeGlance(id, archive: true),
                workspace.archivedTabs?.count == count + 1
            else { throw WorkspaceStatus.invalid }
            // Shared removal constructs a fresh archive row; retain this session's
            // tab identity so later duplicate attempts can be rejected explicitly.
            workspace.archivedTabs?[count].tab.id = id
        }
        return WorkspaceStatus.ok.rawValue
    } catch let failure { return linksFailure(failure, error) }
}

// One internal-link intent: read target with both final arguments nil, or begin
// after that actual profile is ready. It never consults Traffic/external rules.
@c(aven_core_links_glance_request)
public func requestDesktopLinkGlance(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?,
    _ source: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?,
    _ flags: UInt32, _ expectedTarget: UnsafePointer<CChar>?, _ instance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let owner = linksOwner(handle), !owner.visiting, let source = linksUUID(source),
        let profile = linksUUID(profile),
        owner.profileIsAccessible(profile), let address = address.flatMap({ String(validatingCString: $0) }),
        let url = URL(string: address), isDesktopPage(url), flags & ~UInt32(31) == 0,
        (flags & 19).nonzeroBitCount <= 1
    else { return nil }
    let requester = child.flatMap(owner.regularWindow(for:))
    guard child == nil || requester != nil, let workspace = owner.commandSnapshot(in: requester?.id),
        let index = workspace.spaceIndex(workspace.selectedSpaceID),
        workspace.spaces[index].visibleTabIDs.contains(source),
        let tab = workspace.spaces[index].tabs.first(where: { $0.id == source }),
        workspace.profile(forTab: source) == profile,
        case .glance = (workspace.preferences ?? BrowserPreferences()).linkPresentation(
            url,
            openerPinned: tab.pinned, glanceChord: flags & 16 != 0, shiftOnly: flags & 1 != 0,
            noModifiers: flags & 2 != 0, fromContextMenu: flags & 8 != 0, opensNewPage: flags & 4 != 0),
        case .create(let record) = workspace.auxiliaryOpen(
            url, profileID: profile, quickView: false,
            isPrivate: false, onboarding: false, webLink: true, existingGlances: []),
        workspace.profiles.contains(where: { $0.id == record.profileID }), owner.profileIsAccessible(record.profileID)
    else { return nil }
    if expectedTarget == nil && instance == nil { return copyString(record.profileID.uuidString) }
    guard linksUUID(expectedTarget) == record.profileID, let page = linksUUID(instance),
        let id = owner.beginGlance(
            from: requester, profile: record.profileID, page: page, independent: true, externalURL: url)
    else { return nil }
    return copyString(id.uuidString)
}
