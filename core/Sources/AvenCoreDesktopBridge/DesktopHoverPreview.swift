import AvenCore
import Foundation

// These are the existing stored enum values, not a Windows-only preference.
private let hoverModifiers: [QuickViewHoverModifier] = [.shift, .option, .control, .command, .off]

@c(aven_core_workspace_hover_modifier)
public func desktopHoverModifier(_ handle: UnsafeMutableRawPointer?) -> Int32 {
    guard let handle,
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot
    else { return -1 }
    return Int32(
        hoverModifiers.firstIndex(of: (workspace.preferences ?? BrowserPreferences()).quickViewHoverModifier) ?? 0)
}

@c(aven_core_workspace_set_hover_modifier)
public func setDesktopHoverModifier(
    _ handle: UnsafeMutableRawPointer?, _ value: Int32,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    guard let handle, hoverModifiers.indices.contains(Int(value)) else {
        outcome(.invalid, status: nil, error: error)
        return WorkspaceStatus.invalid.rawValue
    }
    do {
        try Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().mutate { workspace in
            var preferences = workspace.preferences ?? BrowserPreferences()
            preferences.quickViewHoverModifier = hoverModifiers[Int(value)]
            workspace.preferences = preferences
        }
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

func desktopHoverProfile(
    _ desktop: DesktopWorkspace, child: OpaquePointer?, source: UUID, profile: UUID, url: URL,
    previewProfile: UUID? = nil, canReopen: Bool = true
) -> UUID? {
    let window = child.flatMap { desktop.regularWindow(for: $0) }
    guard child == nil || window != nil,
        let workspace = desktop.commandSnapshot(in: window?.id),
        let index = workspace.spaces.firstIndex(where: { $0.tabs.contains(where: { $0.id == source }) }),
        (workspace.selectedSpaceID == workspace.spaces[index].id
            && workspace.spaces[index].visibleTabIDs.contains(source))
            || previewProfile.map { desktop.retainsQuickView(source: source, profile: $0, in: window?.id) } == true,
        workspace.profile(forTab: source) == profile,
        desktop.profileIsAccessible(profile), url.user == nil, url.password == nil,
        HoverPreviewTarget(tab: source, url: url, overSource: true) != nil
    else { return nil }
    let assigned =
        workspace.spaces[index].protection == nil
        ? workspace.websiteProfile(for: url, isPrivate: false) : nil
    if let previewProfile, let assigned, assigned != previewProfile {
        guard
            HoverPreviewTarget.canFollowRedirect(
                assignedProfile: assigned, requestedProfile: assigned, canReopen: canReopen)
        else { return nil }
    }
    let destination = assigned ?? previewProfile ?? profile
    guard workspace.spaces[index].protection == nil || destination == profile,
        destination == profile || workspace.protectedSpace(forProfile: destination) == nil,
        desktop.profileIsAccessible(destination)
    else { return nil }
    return destination
}

@c(aven_core_workspace_hover_profile)
public func resolveDesktopHoverProfile(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ source: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?,
    _ preview: UnsafePointer<CChar>?, _ canReopen: Int32
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let source = hoverUUID(source), let profile = hoverUUID(profile),
        preview == nil || hoverUUID(preview) != nil, canReopen == 0 || canReopen == 1,
        let value = address.flatMap(String.init(validatingCString:)), let url = URL(string: value),
        let destination = desktopHoverProfile(
            Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue(), child: child,
            source: source, profile: profile, url: url,
            previewProfile: hoverUUID(preview), canReopen: canReopen == 1)
    else { return nil }
    return copyString(destination.uuidString)
}

@c(aven_core_workspace_begin_hover_quick_view)
public func beginDesktopHoverQuickView(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ source: UnsafePointer<CChar>?,
    _ sourceProfile: UnsafePointer<CChar>?, _ previewProfile: UnsafePointer<CChar>?,
    _ address: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let source = hoverUUID(source), let profile = hoverUUID(sourceProfile),
        let previewProfile = hoverUUID(previewProfile), let page = hoverUUID(page),
        let value = address.flatMap(String.init(validatingCString:)), let url = URL(string: value)
    else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard desktop.snapshot?.preferences?.quickViewShiftClick ?? true,
        desktopHoverProfile(
            desktop, child: child, source: source, profile: profile, url: url,
            previewProfile: previewProfile, canReopen: false) == previewProfile
    else { return nil }
    let window = child.flatMap { desktop.regularWindow(for: $0) }
    return desktop.beginQuickView(source: source, page: page, profile: previewProfile, in: window?.id)
        .map { copyString($0.uuidString) }
}

private func hoverUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:))
}

@c(aven_core_private_window_hover_action)
public func desktopPrivateHoverAction(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ action: Int32,
    _ source: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?, _ token: UnsafePointer<CChar>?,
    _ address: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let generation = hoverUUID(generation), let source = hoverUUID(source),
        let page = hoverUUID(page), token == nil || hoverUUID(token) != nil,
        let address = address.flatMap(String.init(validatingCString:)),
        let title = title.flatMap(String.init(validatingCString:))
    else { return nil }
    return DesktopPrivateWindow.fromHandle(handle).hoverAction(
        generation: generation, action: action, source: source, page: page,
        token: hoverUUID(token), address: address, title: title
    ).map { copyString($0.uuidString) }
}
