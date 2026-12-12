import AvenCore
import Foundation

private enum DesktopLinkPresentation: Int32 {
    case none, quickView, glance, profileMismatch
}

private struct LinkFlags: OptionSet {
    let rawValue: UInt32

    static let shiftOnly = Self(rawValue: 1 << 0)
    static let noModifiers = Self(rawValue: 1 << 1)
    static let opensNewPage = Self(rawValue: 1 << 2)
    static let fromContextMenu = Self(rawValue: 1 << 3)
    static let glanceChord = Self(rawValue: 1 << 4)
    static let modifiers: Self = [.shiftOnly, .noModifiers, .glanceChord]
    static let known: Self = [.modifiers, .opensNewPage, .fromContextMenu]
}

@c(aven_core_workspace_resolve_link_presentation)
public func resolveWorkspaceLinkPresentation(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ sourceTab: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ flags: UInt32
) -> Int32 {
    resolveWorkspaceLinkPresentationInWindow(handle, nil, address, sourceTab, contextProfile, flags)
}

@c(aven_core_workspace_begin_quick_view)
public func beginWorkspaceQuickView(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ sourceTab: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ flags: UInt32, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    beginWorkspaceQuickViewInWindow(handle, nil, address, sourceTab, contextProfile, flags, pageInstance)
}

@c(aven_core_workspace_request_quick_view_close)
public func requestWorkspaceQuickViewClose(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    requestWorkspaceQuickViewCloseInWindow(handle, nil, preview, pageInstance)
}

@c(aven_core_workspace_finish_quick_view_close)
public func finishWorkspaceQuickViewClose(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ token: UnsafePointer<CChar>?, _ closed: Int32
) -> Int32 {
    finishWorkspaceQuickViewCloseInWindow(handle, nil, preview, pageInstance, token, closed)
}

@c(aven_core_workspace_discard_quick_view)
public func discardWorkspaceQuickView(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> Int32 {
    discardWorkspaceQuickViewInWindow(handle, nil, preview, pageInstance)
}

@c(aven_core_workspace_promote_quick_view)
public func promoteWorkspaceQuickView(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ committedURL: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    promoteWorkspaceQuickViewInWindow(
        handle, nil, preview, pageInstance, contextProfile, committedURL, title, status, error)
}

@c(aven_core_workspace_resolve_link_presentation_in_window)
public func resolveWorkspaceLinkPresentationInWindow(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ address: UnsafePointer<CChar>?,
    _ sourceTab: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ flags: UInt32
) -> Int32 {
    guard let (desktop, window) = quickViewContext(handle, child), let source = quickViewUUID(sourceTab),
        let profile = quickViewUUID(contextProfile)
    else { return DesktopLinkPresentation.none.rawValue }
    return linkPresentation(desktop, in: window, address: address, source: source, profile: profile, flags: flags)
        .rawValue
}

@c(aven_core_workspace_begin_quick_view_in_window)
public func beginWorkspaceQuickViewInWindow(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ address: UnsafePointer<CChar>?,
    _ sourceTab: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ flags: UInt32, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let (desktop, window) = quickViewContext(handle, child), let source = quickViewUUID(sourceTab),
        let page = quickViewUUID(pageInstance),
        let profile = quickViewUUID(contextProfile)
    else { return nil }
    guard
        linkPresentation(desktop, in: window, address: address, source: source, profile: profile, flags: flags)
            == .quickView
    else { return nil }
    return desktop.beginQuickView(source: source, page: page, profile: profile, in: window).map {
        copyString($0.uuidString)
    }
}

@c(aven_core_workspace_request_quick_view_close_in_window)
public func requestWorkspaceQuickViewCloseInWindow(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ preview: UnsafePointer<CChar>?,
    _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let (desktop, window) = quickViewContext(handle, child), let id = quickViewUUID(preview),
        let page = quickViewUUID(pageInstance)
    else { return nil }
    return desktop.requestQuickViewClose(id: id, page: page, in: window).map { copyString($0.uuidString) }
}

@c(aven_core_workspace_finish_quick_view_close_in_window)
public func finishWorkspaceQuickViewCloseInWindow(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ preview: UnsafePointer<CChar>?,
    _ pageInstance: UnsafePointer<CChar>?,
    _ token: UnsafePointer<CChar>?, _ closed: Int32
) -> Int32 {
    guard let (desktop, window) = quickViewContext(handle, child), let id = quickViewUUID(preview),
        let page = quickViewUUID(pageInstance),
        let request = quickViewUUID(token), closed == 0 || closed == 1
    else { return 0 }
    return desktop.finishQuickViewClose(id: id, page: page, request: request, closed: closed == 1, in: window) ? 1 : 0
}

@c(aven_core_workspace_discard_quick_view_in_window)
public func discardWorkspaceQuickViewInWindow(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ preview: UnsafePointer<CChar>?,
    _ pageInstance: UnsafePointer<CChar>?
) -> Int32 {
    guard let (desktop, window) = quickViewContext(handle, child), let id = quickViewUUID(preview),
        let page = quickViewUUID(pageInstance)
    else { return 0 }
    return desktop.discardQuickView(id: id, page: page, in: window) ? 1 : 0
}

@c(aven_core_workspace_promote_quick_view_in_window)
public func promoteWorkspaceQuickViewInWindow(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ preview: UnsafePointer<CChar>?,
    _ pageInstance: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ committedURL: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let (desktop, window) = quickViewContext(handle, child), let id = quickViewUUID(preview),
        let page = quickViewUUID(pageInstance),
        let profile = quickViewUUID(contextProfile), let committedURL,
        let address = String(validatingCString: committedURL),
        let title, let title = String(validatingCString: title)
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let tab = try desktop.promoteQuickView(
            id: id, page: page, profile: profile, address: address, title: title, in: window)
        outcome(.ok, status: status, error: error)
        return copyString(tab.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

private func quickViewUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:))
}

private func quickViewContext(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?
) -> (DesktopWorkspace, UUID?)? {
    guard let handle else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.map(DesktopRegularWindow.fromHandle)
    guard window == nil || window?.owner === desktop,
        desktop.commandSnapshot(in: window?.id) != nil
    else { return nil }
    return (desktop, window?.id)
}

private func linkPresentation(
    _ desktop: DesktopWorkspace, in window: UUID?, address: UnsafePointer<CChar>?, source: UUID, profile: UUID,
    flags: UInt32
) -> DesktopLinkPresentation {
    let link = LinkFlags(rawValue: flags)
    guard let address, let value = String(validatingCString: address),
        let url = URL(string: value), isDesktopPage(url),
        link.isSubset(of: .known), link.intersection(.modifiers).rawValue.nonzeroBitCount <= 1,
        let workspace = desktop.commandSnapshot(in: window), let index = workspace.spaceIndex(workspace.selectedSpaceID)
    else { return .none }
    let space = workspace.spaces[index]
    guard space.visibleTabIDs.contains(source), let tab = space.tabs.first(where: { $0.id == source }),
        let presentation = (workspace.preferences ?? BrowserPreferences()).linkPresentation(
            url, openerPinned: tab.pinned, glanceChord: link.contains(.glanceChord),
            shiftOnly: link.contains(.shiftOnly), noModifiers: link.contains(.noModifiers),
            fromContextMenu: link.contains(.fromContextMenu), opensNewPage: link.contains(.opensNewPage))
    else { return .none }
    guard workspace.profile(forTab: source) == profile,
        case .load = workspace.navigationAction(tab: source, to: url, originatingProfile: profile, isPrivate: false)
    else { return .profileMismatch }
    return presentation == .quickView ? .quickView : .glance
}
