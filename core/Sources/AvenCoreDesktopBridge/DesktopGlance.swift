import AvenCore
import Foundation

final class DesktopGlances {
    struct Session {
        let window: UUID
        let profile: UUID
        let page: UUID
    }

    private let lifecycle = AuxiliarySessions<UUID>()
    private var sessions: [UUID: Session] = [:]

    func register(_ id: UUID, in window: UUID, profile: UUID, page: UUID) -> Bool {
        guard !sessions.values.contains(where: { $0.window == window }),
            lifecycle.register(id, kind: .glance(source: nil))
        else { return false }
        sessions[id] = Session(window: window, profile: profile, page: page)
        return true
    }

    func openContext(for id: UUID, page: UUID) -> Session? {
        guard let session = sessions[id], session.page == page, !lifecycle.isClosing(id) else { return nil }
        return session
    }

    func requestClose(_ id: UUID, page: UUID) -> UUID? {
        guard openContext(for: id, page: page) != nil,
            case .approve(let token) = lifecycle.requestClose(id, page: page)
        else { return nil }
        return token
    }

    func finishClose(_ id: UUID, page: UUID, token: UUID, closed: Bool) -> Bool {
        guard lifecycle.matchesClose(token, session: id, page: page) else { return false }
        let approved = lifecycle.approveClose(token, session: id, allowed: closed, page: page)
        if !closed { return !lifecycle.isClosing(id) }
        guard approved, lifecycle.commitClose(token, session: id, page: page) else { return false }
        sessions[id] = nil
        return true
    }

    func discard(_ id: UUID, page: UUID) -> Bool {
        guard openContext(for: id, page: page) != nil else { return false }
        lifecycle.remove(id)
        sessions[id] = nil
        return true
    }
}

@c(aven_core_workspace_begin_glance)
public func beginWorkspaceGlance(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?,
    _ contextProfile: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let profile = glanceUUID(contextProfile), let page = glanceUUID(pageInstance) else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    return desktop.beginGlance(from: source.map(DesktopRegularWindow.fromHandle), profile: profile, page: page)
        .map { copyString($0.uuidString) }
}

@c(aven_core_workspace_resolve_glance_input)
public func resolveWorkspaceGlanceInput(
    _ handle: UnsafeMutableRawPointer?, _ glance: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ input: UnsafePointer<CChar>?, _ kind: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    guard let kind else { return nil }
    kind.pointee = 0
    guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance),
        let actual = glanceUUID(contextProfile), let input, let text = String(validatingCString: input)
    else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard let (workspace, profile) = desktop.glanceNavigationContext(id, page: page), profile.id == actual,
        let destination = desktopNavigation(text, searchEngine: profile.preferences?.searchEngine ?? .duckDuckGo)
    else { return nil }
    let target: (URL, Int32)
    switch destination {
    case .page(let url): target = (url, 1)
    case .search(let url): target = (url, 2)
    case .application: return nil
    }
    guard allowsGlanceURL(target.0, in: workspace, profile: actual) else { return nil }
    kind.pointee = target.1
    return copyString(target.0.absoluteString)
}

@c(aven_core_workspace_check_glance_navigation)
public func checkWorkspaceGlanceNavigation(
    _ handle: UnsafeMutableRawPointer?, _ glance: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance),
        let actual = glanceUUID(contextProfile), let address, let value = String(validatingCString: address),
        let url = try? browserURL(value)
    else { return NavigationProfileDecision.invalid.rawValue }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard let (workspace, profile) = desktop.glanceNavigationContext(id, page: page)
    else { return NavigationProfileDecision.invalid.rawValue }
    guard profile.id == actual, allowsGlanceURL(url, in: workspace, profile: actual)
    else { return NavigationProfileDecision.profileMismatch.rawValue }
    return NavigationProfileDecision.allowed.rawValue
}

@c(aven_core_workspace_request_glance_close)
public func requestWorkspaceGlanceClose(
    _ handle: UnsafeMutableRawPointer?, _ glance: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance) else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard desktop.canChangeAuxiliarySession else { return nil }
    return desktop.glances.requestClose(id, page: page).map { copyString($0.uuidString) }
}

@c(aven_core_workspace_finish_glance_close)
public func finishWorkspaceGlanceClose(
    _ handle: UnsafeMutableRawPointer?, _ glance: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ closeToken: UnsafePointer<CChar>?, _ closed: Int32
) -> Int32 {
    guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance),
        let token = glanceUUID(closeToken), closed == 0 || closed == 1
    else { return 0 }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard desktop.canChangeAuxiliarySession else { return 0 }
    return desktop.glances.finishClose(id, page: page, token: token, closed: closed == 1) ? 1 : 0
}

@c(aven_core_workspace_discard_glance)
public func discardWorkspaceGlance(
    _ handle: UnsafeMutableRawPointer?, _ glance: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance) else { return 0 }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard desktop.canChangeAuxiliarySession else { return 0 }
    return desktop.glances.discard(id, page: page) ? 1 : 0
}

private func glanceUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:))
}

private func allowsGlanceURL(_ url: URL, in workspace: Workspace, profile: UUID) -> Bool {
    isDesktopPage(url) && workspace.redirectProfile(for: url, originatingProfile: profile, isPrivate: false) == nil
}
