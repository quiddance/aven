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
    guard let handle, let source = quickViewUUID(sourceTab), let profile = quickViewUUID(contextProfile)
    else { return DesktopLinkPresentation.none.rawValue }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    return linkPresentation(desktop, address: address, source: source, profile: profile, flags: flags).rawValue
}

@c(aven_core_workspace_begin_quick_view)
public func beginWorkspaceQuickView(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ sourceTab: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ flags: UInt32, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let source = quickViewUUID(sourceTab), let page = quickViewUUID(pageInstance),
        let profile = quickViewUUID(contextProfile)
    else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard
        linkPresentation(desktop, address: address, source: source, profile: profile, flags: flags) == .quickView
    else { return nil }
    return desktop.beginQuickView(source: source, page: page, profile: profile).map { copyString($0.uuidString) }
}

@c(aven_core_workspace_request_quick_view_close)
public func requestWorkspaceQuickViewClose(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let id = quickViewUUID(preview), let page = quickViewUUID(pageInstance) else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    return desktop.requestQuickViewClose(id: id, page: page).map { copyString($0.uuidString) }
}

@c(aven_core_workspace_finish_quick_view_close)
public func finishWorkspaceQuickViewClose(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ token: UnsafePointer<CChar>?, _ closed: Int32
) -> Int32 {
    guard let handle, let id = quickViewUUID(preview), let page = quickViewUUID(pageInstance),
        let request = quickViewUUID(token), closed == 0 || closed == 1
    else { return 0 }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    return desktop.finishQuickViewClose(id: id, page: page, request: request, closed: closed == 1) ? 1 : 0
}

@c(aven_core_workspace_discard_quick_view)
public func discardWorkspaceQuickView(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let id = quickViewUUID(preview), let page = quickViewUUID(pageInstance) else { return 0 }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    return desktop.discardQuickView(id: id, page: page) ? 1 : 0
}

@c(aven_core_workspace_promote_quick_view)
public func promoteWorkspaceQuickView(
    _ handle: UnsafeMutableRawPointer?, _ preview: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ committedURL: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let id = quickViewUUID(preview), let page = quickViewUUID(pageInstance),
        let profile = quickViewUUID(contextProfile), let committedURL,
        let address = String(validatingCString: committedURL),
        let title, let title = String(validatingCString: title)
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let tab = try desktop.promoteQuickView(id: id, page: page, profile: profile, address: address, title: title)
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

private func linkPresentation(
    _ desktop: DesktopWorkspace, address: UnsafePointer<CChar>?, source: UUID, profile: UUID, flags: UInt32
) -> DesktopLinkPresentation {
    let link = LinkFlags(rawValue: flags)
    guard let address, let value = String(validatingCString: address),
        let url = URL(string: value), isDesktopPage(url),
        link.isSubset(of: .known), link.intersection(.modifiers).rawValue.nonzeroBitCount <= 1,
        let workspace = desktop.snapshot, let index = workspace.spaceIndex(workspace.selectedSpaceID)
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
