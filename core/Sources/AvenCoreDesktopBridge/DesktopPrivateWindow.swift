import AvenCore
import Foundation

final class DesktopPrivateWindow {
    private weak var owner: DesktopWorkspace?
    private let session: BrowserSession<UUID>
    let generation = UUID()
    let parentProfileID: UUID
    private var visiting = false
    private var revision: UInt64 = 0

    init(owner: DesktopWorkspace, source: Workspace) throws {
        guard let index = source.spaceIndex(source.selectedSpaceID),
            let parent = source.profiles.first(where: { $0.id == source.spaces[index].profileID })
        else { throw WorkspaceStatus.invalid }
        self.owner = owner
        parentProfileID = parent.id
        var preferences = ProfilePreferences()
        if let source = parent.preferences {
            preferences.searchEngine = source.searchEngine
            preferences.searchProviders = source.searchProviders
        }
        preferences.suggestions = false
        var profile = AvenProfile(name: "Private")
        profile.preferences = preferences
        let space = AvenSpace(name: "Private Browsing", symbol: "eye.slash.fill", profileID: profile.id)
        var workspace = Workspace()
        workspace.profiles = [profile]
        workspace.spaces = [space]
        workspace.selectedSpaceID = space.id
        workspace.sidebarPosition = source.sidebarPosition
        session = BrowserSession(workspace: workspace, isPrivate: true)
    }

    static func fromHandle(_ handle: OpaquePointer) -> DesktopPrivateWindow {
        Unmanaged<DesktopPrivateWindow>.fromOpaque(UnsafeRawPointer(handle)).takeUnretainedValue()
    }

    var snapshot: Workspace? {
        guard owner != nil else { return nil }
        return session.snapshot(in: session.primaryWindowID)
    }

    var commandRevisions: DesktopWorkspace.Revisions? {
        guard owner != nil else { return nil }
        return .init(rows: revision, context: revision)
    }

    func visit(_ visitor: WorkspaceVisitor, context: UnsafeMutableRawPointer?) {
        guard !visiting, let snapshot else { return }
        visiting = true
        defer { visiting = false }
        snapshot.visitDesktopRows(visitor, context: context)
    }

    func checkNavigation(address: String, tab: String) -> NavigationProfileDecision {
        guard let workspace = snapshot, let url = try? browserURL(address) else { return .invalid }
        if !tab.isEmpty {
            guard let id = UUID(uuidString: tab),
                case .load = workspace.navigationAction(tab: id, to: url, originatingProfile: nil, isPrivate: true)
            else { return .invalid }
        }
        return .allowed
    }

    func apply(_ action: Action, id: String, value: String, argument: String) throws -> UUID? {
        guard !visiting, let before = snapshot,
            let index = before.spaceIndex(before.selectedSpaceID)
        else { throw WorkspaceStatus.invalid }
        var workspace = before
        var newTab: UUID?
        switch action {
        case .addTab:
            guard UUID(uuidString: id) == workspace.selectedSpaceID else { throw WorkspaceStatus.invalid }
            newTab = try workspace.addDesktopTab(browserURL(value), title: argument, in: index, isPrivate: true)
        case .updateTab:
            guard let tab = UUID(uuidString: id) else { throw WorkspaceStatus.invalid }
            try workspace.updateDesktopTab(
                tab, url: value.isEmpty ? nil : browserURL(value), title: argument, isPrivate: true)
        case .selectTab:
            guard let tab = UUID(uuidString: id), value.isEmpty, argument.isEmpty,
                workspace.selectTab(tab, visitedAt: Date())
            else { throw WorkspaceStatus.invalid }
        case .setSidebarVisible:
            guard id.isEmpty, argument.isEmpty, value == "true" || value == "false"
            else { throw WorkspaceStatus.invalid }
            workspace.sidebarVisible = value == "true"
        case .setSidebarPosition:
            guard id.isEmpty, argument.isEmpty, let position = SidebarPosition(rawValue: value)
            else { throw WorkspaceStatus.invalid }
            workspace.sidebarPosition = position
        default:
            throw WorkspaceStatus.unsupported
        }
        if workspace != before {
            revision &+= 1
            session.updateWorkspace(workspace, in: session.primaryWindowID)
        }
        return newTab
    }
}

@c(aven_core_private_window_open)
public func openDesktopPrivateWindow(
    _ workspace: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> OpaquePointer? {
    guard let workspace else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    do {
        let window = try owner.openPrivateWindow(from: source.map(DesktopRegularWindow.fromHandle))
        outcome(.ok, status: status, error: error)
        return OpaquePointer(Unmanaged.passRetained(window).toOpaque())
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .invalid, status: status, error: error)
        return nil
    }
}

@c(aven_core_private_window_identity)
public func desktopPrivateWindowIdentity(
    _ handle: OpaquePointer?, _ generation: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    _ parent: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    generation?.pointee = nil
    parent?.pointee = nil
    guard let handle, let generation, let parent else { return WorkspaceStatus.invalid.rawValue }
    let window = DesktopPrivateWindow.fromHandle(handle)
    guard window.snapshot != nil else { return WorkspaceStatus.invalid.rawValue }
    generation.pointee = copyString(window.generation.uuidString)
    parent.pointee = copyString(window.parentProfileID.uuidString)
    return WorkspaceStatus.ok.rawValue
}

@c(aven_core_private_window_close)
public func closeDesktopPrivateWindow(_ handle: OpaquePointer?) {
    if let handle { Unmanaged<DesktopPrivateWindow>.fromOpaque(UnsafeRawPointer(handle)).release() }
}

@c(aven_core_private_window_visit)
public func visitDesktopPrivateWindow(
    _ handle: OpaquePointer?, _ context: UnsafeMutableRawPointer?, _ visitor: WorkspaceVisitor?
) {
    guard let handle, let visitor else { return }
    DesktopPrivateWindow.fromHandle(handle).visit(visitor, context: context)
}

private func privateWindow(_ handle: OpaquePointer?, generation: UnsafePointer<CChar>?) -> DesktopPrivateWindow? {
    guard let handle, let generation, let id = String(validatingCString: generation).flatMap(UUID.init(uuidString:))
    else { return nil }
    let window = DesktopPrivateWindow.fromHandle(handle)
    return window.generation == id ? window : nil
}

@c(aven_core_private_window_check_navigation)
public func checkDesktopPrivateWindowNavigation(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?,
    _ tab: UnsafePointer<CChar>?
) -> Int32 {
    guard let window = privateWindow(handle, generation: generation),
        let address, let url = String(validatingCString: address), let tab = argumentText(tab)
    else { return NavigationProfileDecision.invalid.rawValue }
    return window.checkNavigation(address: url, tab: tab).rawValue
}

@c(aven_core_private_window_apply)
public func applyDesktopPrivateWindow(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ action: Int32, _ id: UnsafePointer<CChar>?,
    _ value: UnsafePointer<CChar>?, _ argument: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let window = privateWindow(handle, generation: generation), let action = Action(rawValue: action),
        let id = argumentText(id), let value = argumentText(value), let argument = argumentText(argument)
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let result = try window.apply(action, id: id, value: value, argument: argument)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .invalid, status: status, error: error)
        return nil
    }
}
