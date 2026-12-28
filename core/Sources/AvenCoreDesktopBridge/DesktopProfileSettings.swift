import AvenCore
import Foundation

private func settingsUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap { String(validatingCString: $0) }.flatMap(UUID.init(uuidString:))
}
private func settingsOwner(_ handle: UnsafeMutableRawPointer?) -> DesktopWorkspace? {
    handle.map { Unmanaged<DesktopWorkspace>.fromOpaque($0).takeUnretainedValue() }
}
private func settingsString(_ value: UnsafePointer<CChar>?, limit: Int = 16_384) -> String? {
    guard let value = value.flatMap({ String(validatingCString: $0) }), value.utf8.count <= limit else { return nil }
    return value
}
private func settingsStatus(_ error: Error, _ output: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    let result = error as? WorkspaceStatus ?? .ioError
    outcome(result, status: nil, error: output)
    return result.rawValue
}

public typealias DesktopSettingsProfileVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, Int64, Int32
    ) -> Void
public typealias DesktopProfileSettingsVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, Int64, Int32
    ) -> Void

@c(aven_core_profile_settings_visit)
public func visitDesktopProfileSettings(
    _ handle: UnsafeMutableRawPointer?, _ requested: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ row: DesktopSettingsProfileVisitor?, _ state: DesktopProfileSettingsVisitor?
) -> Int32 {
    guard let owner = settingsOwner(handle), let selected = settingsUUID(requested), let row, let state else {
        return 0
    }
    var visited = false
    owner.visitSnapshot { workspace in
        guard let selectedProfile = workspace.profiles.first(where: { $0.id == selected }) else { return }
        for profile in workspace.profiles {
            profile.id.uuidString.withCString { id in
                profile.name.withCString { name in
                    (profile.icon ?? "").withCString { icon in
                        row(
                            context, id, name, icon,
                            Int64(workspace.spaces.filter { $0.profileID == profile.id }.count),
                            owner.profileIsAccessible(profile.id) ? 1 : 0)
                    }
                }
            }
        }
        let preferences = selectedProfile.preferences ?? ProfilePreferences()
        selected.uuidString.withCString { id in
            preferences.newDocument.withCString { document in
                state(
                    context, id, Int32(preferences.archiveHours), document,
                    Int64((workspace.archivedTabs ?? []).filter { $0.profileID == selected }.count),
                    workspace.profiles.count > 1 && owner.profileIsAccessible(selected) ? 1 : 0)
            }
        }
        visited = true
    }
    return visited ? 1 : 0
}

@c(aven_core_profile_settings_set_archive_hours)
public func setDesktopProfileArchiveHours(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?,
    _ expected: Int32, _ value: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let owner = settingsOwner(handle), let id = settingsUUID(profile), owner.profileIsAccessible(id),
            [0, 12, 24, 168, 720].contains(value)
        else { throw WorkspaceStatus.invalid }
        try owner.mutate { workspace in
            guard let profile = workspace.profiles.first(where: { $0.id == id }),
                (profile.preferences ?? ProfilePreferences()).archiveHours == expected,
                workspace.updateProfilePreferences(id, { $0.archiveHours = Int(value) })
            else { throw WorkspaceStatus.invalid }
        }
        return WorkspaceStatus.ok.rawValue
    } catch let failure { return settingsStatus(failure, error) }
}

@c(aven_core_profile_settings_set_document)
public func setDesktopProfileNewDocument(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?,
    _ expected: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let owner = settingsOwner(handle), let id = settingsUUID(profile), owner.profileIsAccessible(id),
            let expected = settingsString(expected), let value = settingsString(value),
            ["https://docs.new", "https://notion.new", "https://sheets.new", "https://slides.new"].contains(value)
        else { throw WorkspaceStatus.invalid }
        try owner.mutate { workspace in
            guard let profile = workspace.profiles.first(where: { $0.id == id }),
                (profile.preferences ?? ProfilePreferences()).newDocument == expected,
                workspace.updateProfilePreferences(id, { $0.newDocument = value })
            else { throw WorkspaceStatus.invalid }
        }
        return WorkspaceStatus.ok.rawValue
    } catch let failure { return settingsStatus(failure, error) }
}

private enum ProfileSettingsEdit: Int32 { case create, edit, remove, clearArchive }
private final class DesktopProfileSettingsDraft {
    weak var owner: DesktopWorkspace?
    let kind: ProfileSettingsEdit
    let original: AvenProfile?
    let archive: Set<UUID>
    var name: String, icon: String
    var visiting = false
    init(owner: DesktopWorkspace, kind: ProfileSettingsEdit, original: AvenProfile?, archive: Set<UUID>) {
        self.owner = owner; self.kind = kind; self.original = original; self.archive = archive
        name = original?.name ?? ""; icon = original?.icon ?? ""
    }
    var valid: Bool {
        switch kind {
        case .create, .edit: !BrowserEditorInput.name(name).isEmpty && (icon.isEmpty || SpaceSymbols.accepts(icon))
        case .remove, .clearArchive: original != nil
        }
    }
}

@c(aven_core_profile_settings_draft_open)
public func openDesktopProfileSettingsDraft(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?,
    _ kind: Int32
) -> UnsafeMutableRawPointer? {
    guard let owner = settingsOwner(handle), !owner.visiting, let kind = ProfileSettingsEdit(rawValue: kind),
        let workspace = owner.snapshot
    else { return nil }
    let original: AvenProfile?
    if kind == .create {
        guard profile == nil else { return nil }
        original = nil
    } else {
        guard let id = settingsUUID(profile), owner.profileIsAccessible(id),
            let current = workspace.profiles.first(where: { $0.id == id })
        else { return nil }
        original = current
    }
    let archive = Set((workspace.archivedTabs ?? []).filter { $0.profileID == original?.id }.map(\.id))
    return Unmanaged.passRetained(
        DesktopProfileSettingsDraft(
            owner: owner, kind: kind,
            original: original, archive: archive)
    ).toOpaque()
}
public typealias DesktopProfileEditVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void
@c(aven_core_profile_settings_draft_visit)
public func visitDesktopProfileSettingsDraft(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopProfileEditVisitor?
) -> Int32 {
    guard let handle, let visitor else { return 0 }
    let draft = Unmanaged<DesktopProfileSettingsDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, let owner = draft.owner, !owner.visiting, owner.snapshot != nil else { return 0 }
    draft.visiting = true; defer { draft.visiting = false }
    draft.name.withCString { name in draft.icon.withCString { visitor(context, name, $0, draft.valid ? 1 : 0) } }
    return 1
}
@c(aven_core_profile_settings_draft_edit)
public func editDesktopProfileSettingsDraft(
    _ handle: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?,
    _ icon: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let name = settingsString(name), let icon = settingsString(icon, limit: 128) else { return 0 }
    let draft = Unmanaged<DesktopProfileSettingsDraft>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.visiting, draft.kind == .create || draft.kind == .edit,
        let owner = draft.owner, !owner.visiting, owner.snapshot != nil
    else { return 0 }
    draft.name = name; draft.icon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
    return 1
}
@c(aven_core_profile_settings_draft_save)
public func saveDesktopProfileSettingsDraft(
    _ handle: UnsafeMutableRawPointer?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle else { throw WorkspaceStatus.invalid }
        let draft = Unmanaged<DesktopProfileSettingsDraft>.fromOpaque(handle).takeUnretainedValue()
        guard !draft.visiting, draft.valid, let owner = draft.owner,
            draft.original.map({ owner.profileIsAccessible($0.id) }) ?? true
        else { throw WorkspaceStatus.invalid }
        var selected: UUID?
        let removed = draft.kind == .remove ? draft.original?.id : nil
        try owner.mutate(in: owner.primaryWindowID, removingProfile: removed) { workspace in
            if let original = draft.original {
                guard let current = workspace.profiles.first(where: { $0.id == original.id }),
                    current.name == original.name, current.icon == original.icon
                else { throw WorkspaceStatus.invalid }
            }
            switch draft.kind {
            case .create:
                guard
                    let added = workspace.addProfile(
                        name: draft.name, icon: draft.icon.isEmpty ? nil : draft.icon,
                        isPrivate: false)
                else { throw WorkspaceStatus.invalid }
                selected = added.id
            case .edit:
                guard let profile = draft.original?.id,
                    workspace.editProfile(profile, name: draft.name, icon: draft.icon.isEmpty ? nil : draft.icon)
                else { throw WorkspaceStatus.invalid }
                selected = profile
            case .remove:
                guard let profile = draft.original?.id, !owner.settingsProfileHasLiveReferences(profile),
                    workspace.removeProfile(profile, isImporting: false)
                else { throw WorkspaceStatus.invalid }
                selected = profile
            case .clearArchive:
                guard let profile = draft.original?.id,
                    Set((workspace.archivedTabs ?? []).filter { $0.profileID == profile }.map(\.id)) == draft.archive
                else { throw WorkspaceStatus.invalid }
                workspace.clearArchivedTabs(profile: profile)
                selected = profile
            }
        }
        guard let selected else { throw WorkspaceStatus.invalid }
        outcome(.ok, status: status, error: error)
        return copyString(selected.uuidString)
    } catch WorkspaceFile.ProfileRemovalError.workspaceRollbackFailed {
        status?.pointee = WorkspaceStatus.ioError.rawValue
        error?.pointee = copyString(
            "Couldn’t remove site scripts or restore the workspace. The profile may be missing after restart.")
        return nil
    } catch let failure {
        let result = failure as? WorkspaceStatus ?? .ioError
        outcome(result, status: status, error: error)
        return nil
    }
}
@c(aven_core_profile_settings_draft_close)
public func closeDesktopProfileSettingsDraft(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopProfileSettingsDraft>.fromOpaque(handle).release() }
}

package enum DesktopProfileSettingsPage: Int32 {
    case search, privacy, cookies, passwords, payments, notifications, clearData, addresses, newDocument, settings
    case extensions
    func url(in workspace: Workspace, profile: UUID) -> URL? {
        switch self {
        case .settings: return URL(string: "chrome://settings/")
        case .extensions: return URL(string: "chrome://extensions/")
        case .search: return URL(string: "chrome://settings/searchEngines")
        case .privacy: return URL(string: "chrome://settings/privacy")
        case .cookies: return URL(string: "chrome://settings/cookies")
        case .passwords: return URL(string: "chrome://password-manager/passwords")
        case .payments: return URL(string: "chrome://settings/payments")
        case .notifications: return URL(string: "chrome://settings/content/notifications")
        case .clearData: return URL(string: "chrome://settings/clearBrowserData")
        case .addresses: return URL(string: "chrome://settings/contactInfo")
        case .newDocument:
            guard let space = workspace.spaces.first(where: { $0.profileID == profile }) else { return nil }
            var source = workspace; source.selectedSpaceID = space.id
            guard
                case .openProfileURL(let url, let target) = source.commandIntent(
                    .newDocument,
                    context: BrowserCommandContext(selectedTab: space.selectedTabID), isPrivate: false),
                target == profile,
                url.scheme == "https", url.host != nil
            else { return nil }
            return url
        }
    }
}
@c(aven_core_private_window_new_document)
public func desktopPrivateNewDocumentURL(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?,
    _ selected: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let generation = settingsUUID(generation),
        selected == nil || settingsUUID(selected) != nil
    else { return nil }
    return DesktopPrivateWindow.fromHandle(handle)
        .newDocumentURL(generation: generation, selected: settingsUUID(selected)).map { copyString($0.absoluteString) }
}

@c(aven_core_profile_settings_page_url)
public func desktopProfileSettingsPageURL(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?,
    _ page: Int32
) -> UnsafeMutablePointer<CChar>? {
    guard let owner = settingsOwner(handle), !owner.visiting, let id = settingsUUID(profile),
        owner.profileIsAccessible(id), let workspace = owner.snapshot,
        workspace.profiles.contains(where: { $0.id == id }), let page = DesktopProfileSettingsPage(rawValue: page),
        let url = page.url(in: workspace, profile: id)
    else { return nil }
    return copyString(url.absoluteString)
}

@c(aven_core_profile_settings_locked_space)
public func desktopProfileSettingsLockedSpace(_ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?)
    -> UnsafeMutablePointer<CChar>?
{
    guard let owner = settingsOwner(handle), !owner.visiting, let id = settingsUUID(profile),
        !owner.profileIsAccessible(id), let space = owner.snapshot?.protectedSpace(forProfile: id)
    else { return nil }
    return copyString(space.id.uuidString)
}

extension DesktopWorkspace {
    func openProfileSettingsPage(
        from child: DesktopRegularWindow?, expectedSpace: UUID, expectedTab: UUID?,
        profile: UUID, page: DesktopProfileSettingsPage, commandURL: URL? = nil
    ) throws -> UUID {
        guard child == nil || child?.owner === self, profileIsAccessible(profile) else { throw WorkspaceStatus.invalid }
        return try mutate(in: child?.id ?? primaryWindowID) { workspace in
            guard workspace.selectedSpaceID == expectedSpace, let current = workspace.spaceIndex(expectedSpace),
                workspace.spaces[current].selectedTabID == expectedTab,
                let target = workspace.profiles.first(where: { $0.id == profile })
            else { throw WorkspaceStatus.invalid }
            let space: UUID
            if let commandURL {
                let source = workspace.spaces[current]
                guard page == .settings,
                    DesktopCommandCatalog.permitsSettings(commandURL)
                else { throw WorkspaceStatus.invalid }
                if commandURL.path == "/content/siteDetails" {
                    guard let expectedTab, workspace.profile(forTab: expectedTab) == profile,
                        let tab = source.tabs.first(where: { $0.id == expectedTab }),
                        PageActionPresentation.siteSettingsURL(for: tab.url) == commandURL
                    else { throw WorkspaceStatus.invalid }
                } else if source.profileID != profile {
                    throw WorkspaceStatus.invalid
                }
                space = expectedSpace
            } else if page == .extensions {
                let source = workspace.spaces[current]
                guard spaceIsAccessible(expectedSpace) else { throw WorkspaceStatus.invalid }
                if let expectedTab {
                    guard workspace.profile(forTab: expectedTab) == profile else { throw WorkspaceStatus.invalid }
                } else {
                    // Restore Session can leave saved tabs without a selection. None is the opener.
                    guard source.profileID == profile else { throw WorkspaceStatus.invalid }
                }
                space = expectedSpace
            } else if let existing = workspace.spaces.first(where: { $0.profileID == profile }) {
                space = existing.id
            } else if let created = workspace.addSpace(name: target.name, profileID: profile, isPrivate: false) {
                space = created
            } else {
                throw WorkspaceStatus.invalid
            }
            guard let index = workspace.spaceIndex(space),
                let url = commandURL ?? page.url(in: workspace, profile: profile),
                workspace.canUseProfile(profile, inSpace: space)
            else { throw WorkspaceStatus.invalid }
            let binding = workspace.spaces[index].profileID == profile ? nil : profile
            let tab = workspace.appendNavigationTab(url, profileID: binding, inSpace: index)
            guard workspace.selectTab(tab, visitedAt: Date()) else { throw WorkspaceStatus.invalid }
            return tab
        }
    }
}
@c(aven_core_profile_settings_open_page)
public func openDesktopProfileSettingsPage(
    _ handle: UnsafeMutableRawPointer?, _ child: UnsafeMutableRawPointer?,
    _ expectedSpace: UnsafePointer<CChar>?, _ expectedTab: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ page: Int32, _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    openSettingsDestination(handle, child, expectedSpace, expectedTab, profile, page, nil, status, error)
}

@c(aven_core_command_settings_allowed)
public func desktopCommandSettingsAllowed(_ address: UnsafePointer<CChar>?) -> Int32 {
    guard let text = settingsString(address), let url = URL(string: text, encodingInvalidCharacters: false),
        DesktopCommandCatalog.permitsSettings(url)
    else { return 0 }
    return 1
}

@c(aven_core_command_open_settings)
public func openDesktopCommandSettings(
    _ handle: UnsafeMutableRawPointer?, _ child: UnsafeMutableRawPointer?,
    _ expectedSpace: UnsafePointer<CChar>?, _ expectedTab: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ address: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let text = settingsString(address), let url = URL(string: text, encodingInvalidCharacters: false) else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    return openSettingsDestination(
        handle, child, expectedSpace, expectedTab, profile, DesktopProfileSettingsPage.settings.rawValue,
        url, status, error)
}

private func openSettingsDestination(
    _ handle: UnsafeMutableRawPointer?, _ child: UnsafeMutableRawPointer?,
    _ expectedSpace: UnsafePointer<CChar>?, _ expectedTab: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ page: Int32, _ commandURL: URL?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let owner = settingsOwner(handle), let space = settingsUUID(expectedSpace),
            let id = settingsUUID(profile),
            let page = DesktopProfileSettingsPage(rawValue: page),
            expectedTab == nil || settingsUUID(expectedTab) != nil
        else { throw WorkspaceStatus.invalid }
        let window = child.map { DesktopRegularWindow.fromHandle(OpaquePointer($0)) }
        let created = try owner.openProfileSettingsPage(
            from: window, expectedSpace: space,
            expectedTab: settingsUUID(expectedTab), profile: id, page: page, commandURL: commandURL)
        outcome(.ok, status: status, error: error)
        return copyString(created.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

public typealias DesktopArchiveCandidateVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, Double
    ) -> Void
@c(aven_core_profile_settings_visit_archive_candidates)
public func visitDesktopSettingsArchiveCandidates(
    _ handle: UnsafeMutableRawPointer?, _ now: Double,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopArchiveCandidateVisitor?
) -> Int32 {
    guard let owner = settingsOwner(handle), let visitor, now.isFinite, now >= 0 else { return 0 }
    let excluded = owner.settingsArchiveExclusions()
    var visited = false
    owner.visitSnapshot { workspace in
        for tab in workspace.archivableTabs(
            now: Date(timeIntervalSince1970: now), isSelected: excluded.contains,
            hasProtectedMedia: { _ in false })
        {
            guard let location = workspace.tabLocation(tab.id) else { continue }
            let space = workspace.spaces[location.space], profile = tab.profileID ?? space.profileID
            guard owner.profileIsAccessible(profile) else { continue }
            tab.id.uuidString.withCString { id in
                space.id.uuidString.withCString { space in
                    profile.uuidString.withCString { profile in
                        tab.url.absoluteString.withCString { url in
                            visitor(context, id, space, profile, url, tab.lastVisitedAt?.timeIntervalSince1970 ?? now)
                        }
                    }
                }
            }
        }
        visited = true
    }
    return visited ? 1 : 0
}
@c(aven_core_profile_settings_archive_candidate)
public func archiveDesktopSettingsCandidate(
    _ handle: UnsafeMutableRawPointer?, _ tab: UnsafePointer<CChar>?,
    _ space: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?, _ url: UnsafePointer<CChar>?,
    _ visited: Double, _ now: Double, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        guard let owner = settingsOwner(handle), let id = settingsUUID(tab), let space = settingsUUID(space),
            let profile = settingsUUID(profile), owner.profileIsAccessible(profile), let url = settingsString(url),
            now.isFinite, now >= 0, visited.isFinite
        else { throw WorkspaceStatus.invalid }
        let excluded = owner.settingsArchiveExclusions()
        try owner.mutate { workspace in
            guard let location = workspace.tabLocation(id), workspace.spaces[location.space].id == space,
                let candidate = workspace.archivableTabs(
                    now: Date(timeIntervalSince1970: now),
                    isSelected: excluded.contains, hasProtectedMedia: { _ in false }
                ).first(where: { $0.id == id }),
                (candidate.profileID ?? workspace.spaces[location.space].profileID) == profile,
                candidate.url.absoluteString == url, candidate.lastVisitedAt?.timeIntervalSince1970 == visited,
                workspace.finishClosing(candidate, selectNext: false) != nil
            else { throw WorkspaceStatus.invalid }
        }
        return WorkspaceStatus.ok.rawValue
    } catch let failure { return settingsStatus(failure, error) }
}

public typealias DesktopPinVisitor = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void

// The private window owns the entire pin list. Never read or mutate a workspace.
@c(aven_core_session_extension_pins)
public func desktopSessionExtensionPins(
    _ current: UnsafePointer<CChar>?, _ available: UnsafePointer<CChar>?, _ toggle: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopPinVisitor?
) -> Int32 {
    guard let saved = settingsString(current), let list = settingsString(available, limit: 131_072),
        let item = settingsString(toggle, limit: 32), let visitor
    else { return 0 }
    let pins = saved.split(separator: ",").map(String.init)
    let actions = Set(list.split(separator: ",").map(String.init))
    guard pins.count <= ProfilePreferences.extensionPinLimit, Set(pins).count == pins.count,
        pins.allSatisfy(ProfilePreferences.isExtensionID), actions.allSatisfy(ProfilePreferences.isExtensionID),
        let changed = ProfilePreferences.togglingExtensionPin(item, in: pins, availableIDs: actions)
    else { return 0 }
    for pin in changed {
        pin.withCString { visitor(context, $0) }
    }
    return 1
}

// Only enabled extension actions from this profile may be pinned to its Space.
@c(aven_core_space_extension_pins)
public func desktopSpaceExtensionPins(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ space: UnsafePointer<CChar>?,
    _ available: UnsafePointer<CChar>?, _ toggle: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopPinVisitor?
) -> Int32 {
    guard let owner = settingsOwner(handle), !owner.visiting,
        let id = settingsUUID(profile), let spaceID = settingsUUID(space),
        owner.profileIsAccessible(id), owner.spaceIsAccessible(spaceID),
        let list = settingsString(available, limit: 131_072)
    else { return 0 }
    let actions = Set(list.split(separator: ",").map(String.init))
    guard actions.allSatisfy(ProfilePreferences.isExtensionID) else { return 0 }
    func matches(_ workspace: Workspace) -> Bool {
        workspace.spaces.contains { $0.id == spaceID && $0.usesProfile(id) }
    }
    if let toggle {
        guard let item = settingsString(toggle, limit: 32), actions.contains(item) else { return 0 }
        do {
            try owner.mutate { workspace in
                guard matches(workspace) else { throw WorkspaceStatus.invalid }
                var changed = false
                let updated = workspace.updateProfilePreferences(id) { preferences in
                    let before = preferences.extensionPins(in: spaceID)
                    preferences.toggleExtensionPin(item, in: spaceID, availableIDs: actions)
                    changed = preferences.extensionPins(in: spaceID) != before
                }
                guard updated, changed else { throw WorkspaceStatus.invalid }
            }
        } catch { return 0 }
    }
    var found = false
    owner.visitSnapshot { workspace in
        guard matches(workspace), let profile = workspace.profiles.first(where: { $0.id == id }) else { return }
        found = true
        for pin in profile.preferences?.visibleExtensionPins(in: spaceID, availableIDs: actions) ?? [] {
            pin.withCString { visitor?(context, $0) }
        }
    }
    return found ? 1 : 0
}

// A new extension tab has no existing tab binding. An opener can be a
// Website Profile tab or a pinned page that keeps its own profile.
@c(aven_core_extension_destination_allowed)
public func desktopExtensionDestinationAllowed(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?
) -> Int32 {
    guard let owner = settingsOwner(handle), !owner.visiting, let id = settingsUUID(profile),
        owner.profileIsAccessible(id), let workspace = owner.snapshot,
        workspace.profiles.contains(where: { $0.id == id }),
        let text = settingsString(address), let url = try? browserURL(text), isDesktopPage(url),
        workspace.redirectProfile(for: url, originatingProfile: id, isPrivate: false) == nil
    else { return 0 }
    return 1
}
