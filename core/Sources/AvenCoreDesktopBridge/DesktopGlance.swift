import AvenCore
import Foundation

final class DesktopGlances {
    struct Page {
        let url: URL
        let title: String
    }

    struct Session {
        let window: UUID
        let profile: UUID
        let page: UUID
        let independent: Bool
        let kind: AuxiliarySessionKind
        var record: GlanceRecord
        var navigation: Page?
        var navigationRevision: UInt64 = 0

        mutating func update(_ next: Page?) -> Bool {
            guard navigationRevision < UInt64.max else { return false }
            navigation = next
            if let next {
                record.pageChanged(
                    url: next.url, title: next.title, committedURL: next.url, loading: false, failed: false)
            }
            navigationRevision += 1
            return true
        }
    }

    private let lifecycle = AuxiliarySessions<UUID>()
    var linkPlans: [UUID: WeakGlanceLinkPlan] = [:]
    private var sessions: [UUID: Session] = [:]

    func preview(for source: UUID) -> UUID? {
        guard let id = lifecycle.quickViewID, lifecycle.owner(of: id) == source else { return nil }
        return id
    }
    func owner(of source: UUID) -> UUID? { lifecycle.owner(of: source) }
    func hasPreview(_ id: UUID) -> Bool { lifecycle.quickViewID == id }
    func containsProfile(_ profile: UUID) -> Bool { sessions.values.contains { $0.profile == profile } }

    func register(
        _ id: UUID, in window: UUID, profile: UUID, page: UUID, independent: Bool = false, record: GlanceRecord? = nil,
        kind: AuxiliarySessionKind = .glance(source: nil)
    ) -> Bool {
        guard independent || !sessions.values.contains(where: { $0.window == window }),
            lifecycle.register(id, kind: kind)
        else { return false }
        var current = record ?? GlanceRecord(url: URL(string: "about:blank")!, title: "Glance", profileID: profile)
        current.id = id
        guard current.profileID == profile else { lifecycle.remove(id); return false }
        sessions[id] = Session(
            window: window, profile: profile, page: page, independent: independent, kind: kind, record: current)
        return true
    }

    func openContextByID(_ id: UUID) -> Session? {
        guard let session = sessions[id] else { return nil }
        return openContext(for: id, page: session.page)
    }
    func openContext(for id: UUID, page: UUID) -> Session? {
        guard let session = sessions[id], session.page == page, !lifecycle.isClosing(id) else { return nil }
        return session
    }

    func touch(_ id: UUID, page: UUID, profile: UUID, at time: Date) -> Bool {
        guard var session = openContext(for: id, page: page), session.profile == profile else { return false }
        session.record.updatedAt = time; sessions[id] = session
        return true
    }
    func closingContext(for id: UUID, page: UUID, token: UUID) -> Session? {
        guard lifecycle.matchesClose(token, session: id, page: page), let session = sessions[id], session.page == page
        else { return nil }
        return session
    }

    func requestClose(_ id: UUID, page: UUID) -> UUID? {
        guard var session = openContext(for: id, page: page) else { return nil }
        let replacements = Array(linkPlans.values).compactMap(\.value).filter {
            $0.sourceWasPreview && $0.sourceID == id && $0.sourcePage == page && $0.valid()
        }
        guard case .approve(let token) = lifecycle.requestClose(id, page: page) else { return nil }
        for plan in replacements { plan.replacementCloseToken = token }
        if session.navigationRevision < UInt64.max {
            session.navigationRevision += 1
        } else {
            session.navigation = nil
        }
        sessions[id] = session
        return token
    }

    func update(_ id: UUID, page: UUID, navigation: Page?) -> Bool {
        guard var session = openContext(for: id, page: page), session.update(navigation) else { return false }
        sessions[id] = session
        return true
    }

    func finishClose(_ id: UUID, page: UUID, token: UUID, closed: Bool) -> Bool {
        guard lifecycle.matchesClose(token, session: id, page: page) else { return false }
        let approved = lifecycle.approveClose(token, session: id, allowed: closed, page: page)
        if !closed { return !lifecycle.isClosing(id) }
        guard approved, lifecycle.commitClose(token, session: id, page: page) else { return false }
        for weak in Array(linkPlans.values) {
            guard let plan = weak.value, plan.sourceID == id, plan.sourcePage == page,
                plan.sourceWasPreview, plan.replacementCloseToken == token
            else { continue }
            plan.sourceClosedWithConsent = true
        }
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

// Independent sessions use canonical workspace/profile authority after their
// originating regular window retires. The six legacy pilot entry points retain
// their existing session behavior.
@c(aven_core_workspace_begin_glance_session)
public func beginWorkspaceGlanceSession(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?,
    _ contextProfile: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let profile = glanceUUID(contextProfile), let page = glanceUUID(pageInstance) else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let child = source.flatMap(desktop.regularWindow(for:))
    guard source == nil || child != nil else { return nil }
    return desktop.beginGlance(from: child, profile: profile, page: page, independent: true)
        .map { copyString($0.uuidString) }
}

@c(aven_core_workspace_begin_glance_from_glance)
public func beginWorkspaceGlanceFromGlance(
    _ handle: UnsafeMutableRawPointer?, _ sourceGlance: UnsafePointer<CChar>?, _ sourcePage: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ newPage: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let id = glanceUUID(sourceGlance), let page = glanceUUID(sourcePage),
        let profile = glanceUUID(contextProfile), let next = glanceUUID(newPage)
    else { return nil }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    return desktop.beginGlanceFromGlance(id, page: page, profile: profile, newPage: next)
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

@c(aven_core_workspace_update_glance_page)
public func updateWorkspaceGlancePage(
    _ handle: UnsafeMutableRawPointer?, _ glance: UnsafePointer<CChar>?, _ pageInstance: UnsafePointer<CChar>?,
    _ contextProfile: UnsafePointer<CChar>?, _ committedURL: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?,
    _ ready: Int32
) -> Int32 {
    guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance),
        let actual = glanceUUID(contextProfile), ready == 0 || ready == 1
    else { return WorkspaceStatus.invalid.rawValue }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard desktop.canChangeAuxiliarySession,
        let (workspace, profile) = desktop.glanceNavigationContext(id, page: page), profile.id == actual
    else { return WorkspaceStatus.invalid.rawValue }
    let navigation: DesktopGlances.Page?
    if ready == 1 {
        guard let committedURL, let address = String(validatingCString: committedURL),
            let url = try? browserURL(address), let title, let title = String(validatingCString: title)
        else { return WorkspaceStatus.invalid.rawValue }
        guard allowsGlanceURL(url, in: workspace, profile: actual) else { return WorkspaceStatus.unsupported.rawValue }
        navigation = DesktopGlances.Page(url: url, title: title)
    } else {
        guard committedURL == nil, title == nil else { return WorkspaceStatus.invalid.rawValue }
        navigation = nil
    }
    return desktop.glances.update(id, page: page, navigation: navigation)
        ? WorkspaceStatus.ok.rawValue : WorkspaceStatus.invalid.rawValue
}

@c(aven_core_workspace_prepare_glance_promotion)
public func prepareWorkspaceGlancePromotion(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ glance: UnsafePointer<CChar>?,
    _ pageInstance: UnsafePointer<CChar>?, _ contextProfile: UnsafePointer<CChar>?,
    _ destinationSpace: UnsafePointer<CChar>?, _ workspaceRevision: UnsafeMutablePointer<UInt64>?,
    _ rowsRevision: UnsafeMutablePointer<UInt64>?, _ navigationRevision: UnsafeMutablePointer<UInt64>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    workspaceRevision?.pointee = 0
    rowsRevision?.pointee = 0
    navigationRevision?.pointee = 0
    do {
        guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance),
            let profile = glanceUUID(contextProfile), let space = glanceUUID(destinationSpace),
            let workspaceRevision, let rowsRevision, let navigationRevision
        else { throw WorkspaceStatus.invalid }
        let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        var global: UInt64 = 0
        var local: UInt64 = 0
        var navigation: UInt64 = 0
        let address = try desktop.promoteGlance(
            id, page: page, profile: profile, from: source, to: space, preparedURL: nil,
            workspaceRevision: &global, rowsRevision: &local, navigationRevision: &navigation)
        workspaceRevision.pointee = global
        rowsRevision.pointee = local
        navigationRevision.pointee = navigation
        outcome(.ok, status: status, error: error)
        return copyString(address)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_commit_glance_promotion)
public func commitWorkspaceGlancePromotion(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ glance: UnsafePointer<CChar>?,
    _ pageInstance: UnsafePointer<CChar>?, _ contextProfile: UnsafePointer<CChar>?,
    _ destinationSpace: UnsafePointer<CChar>?, _ preparedURL: UnsafePointer<CChar>?, _ workspaceRevision: UInt64,
    _ rowsRevision: UInt64, _ navigationRevision: UInt64, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let id = glanceUUID(glance), let page = glanceUUID(pageInstance),
            let profile = glanceUUID(contextProfile), let space = glanceUUID(destinationSpace),
            let preparedURL, let address = String(validatingCString: preparedURL)
        else { throw WorkspaceStatus.invalid }
        let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        var global = workspaceRevision
        var local = rowsRevision
        var navigation = navigationRevision
        let tab = try desktop.promoteGlance(
            id, page: page, profile: profile, from: source, to: space, preparedURL: address,
            workspaceRevision: &global, rowsRevision: &local, navigationRevision: &navigation)
        outcome(.ok, status: status, error: error)
        return copyString(tab)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

private func glanceUUID(_ value: UnsafePointer<CChar>?) -> UUID? {
    value.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:))
}

private func allowsGlanceURL(_ url: URL, in workspace: Workspace, profile: UUID) -> Bool {
    isDesktopPage(url) && workspace.redirectProfile(for: url, originatingProfile: profile, isPrivate: false) == nil
}

public typealias DesktopGlanceShortcutVisitor =
    @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UInt64) -> Void

@c(aven_core_workspace_visit_glance_shortcuts)
public func visitWorkspaceGlanceShortcuts(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopGlanceShortcutVisitor?
) {
    guard let handle, let visitor else { return }
    let desktop = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    desktop.visitSnapshot { workspace in
        let resolved = desktopWindowsShortcuts(workspace.shortcutOverrides(for: .windows), scope: .glance)
        for (command, action): (BrowserCommand, Int32) in [
            (.glance, 0), (.openLocation, 1), (.back, 2), (.forward, 3), (.reload, 4), (.forceReload, 5),
            (.stop, 6), (.closeTab, 7), (.dismissFeature, 8),
        ] {
            for binding in resolved[command] ?? [] {
                binding.key.withCString { visitor(context, action, $0, UInt64(binding.modifiers)) }
            }
        }
        let promote = ShortcutBinding("o", modifiers: 1 << 18)
        if !resolved.values.contains(where: { $0.contains(promote) }) {
            promote.key.withCString { visitor(context, 9, $0, UInt64(promote.modifiers)) }
        }
    }
}
