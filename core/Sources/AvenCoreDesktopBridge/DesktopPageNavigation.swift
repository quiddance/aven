import AvenCore
import Foundation

/// Inactive, synchronous binding. Keep all page and document identities on the browser executor.
final class DesktopPageNavigation {
    struct Identity: Equatable {
        let window: UUID
        let tab: UUID
        let profile: UUID
        let page: UUID
        let document: UUID
        /// Rotate on selection, history entry, admission or load changes, including away and back.
        let epoch: UUID
    }

    enum Reload: Equatable {
        case unavailable, reload, retryInitial(UUID), stop
    }

    struct Page: Equatable {
        var identity: Identity
        var back: Bool
        var forward: Bool
        /// Native reload classification after engine-specific entry, crash and retry checks.
        var reload: Reload
        /// A live host-approved candidate. BrowserSession still has to authorize it.
        var opener: UUID?
        var admitted: Bool
    }

    struct Presentation: Encodable {
        let version = 1
        let window: UUID
        let token: UUID
        let back: Bool
        let forward: Bool
        let loading: Bool
        let enabled: Bool
    }

    enum Action: String, CaseIterable { case back, forward, reload, stop }

    enum Destination: Equatable {
        case historyBack, historyForward, requestReturn(UUID), reload, retryInitial(UUID), stop
    }

    struct Target: Equatable {
        let identity: Identity
        let destination: Destination
    }

    private struct State: Equatable {
        let page: Page
        let space: UUID?
        let pinned: Bool
        let routes: [Action: Destination]
    }

    private let window: UUID
    private let read: () -> State?
    private var reading = false
    private var current: (token: UUID, state: State)?

    /// Return nil for missing, closing, locked, inaccessible or non-owned pages.
    /// The host supplies a fresh selection on every read, never the original presentation.
    init<ID>(window: UUID, session: BrowserSession<ID>, privateWindow: Bool, page: @escaping () -> Page?) {
        self.window = window
        read = { [weak session] in
            guard let page = page(), page.identity.window == window,
                let session, let workspace = session.snapshot(in: window),
                let index = workspace.spaceIndex(workspace.selectedSpaceID)
            else { return nil }
            let space = workspace.spaces[index]
            let id = page.identity.tab
            guard space.selectedTabID == id, let tab = space.tabs.first(where: { $0.id == id }),
                workspace.profile(forTab: id) == page.identity.profile
            else { return nil }
            let opener = session.opener(forTab: id, in: window)
            let routes = Self.routes(page, isPrivate: privateWindow, opener: opener == page.opener ? opener : nil)
            let context = BrowserCommandContext(selectedTab: id, hasLivePage: true)
            return State(
                page: page, space: space.id, pinned: tab.pinned,
                routes: routes.filter { action, _ in
                    let command = action.command
                    return workspace.commandIntent(command, context: context, isPrivate: privateWindow)
                        == .pageAction(command)
                })
        }
    }

    /// Windows private tabs have a native selection owner and no workspace opener capability.
    init(privateWindowsOwner window: UUID, selectedPage: @escaping () -> Page?) {
        self.window = window
        read = {
            guard let page = selectedPage(), page.identity.window == window else { return nil }
            return State(page: page, space: nil, pinned: false, routes: Self.routes(page, isPrivate: true, opener: nil))
        }
    }

    private static func routes(_ page: Page, isPrivate: Bool, opener: UUID?) -> [Action: Destination] {
        var menu = BrowserMenuState()
        menu.browserIsKey = page.admitted
        menu.isPrivate = isPrivate
        menu.page.exists = true
        menu.page.canGoBack = page.back || opener != nil
        menu.page.canGoForward = page.forward
        menu.page.loading = page.reload == .stop
        var result: [Action: Destination] = [:]
        if menu.status(for: .back).enabled {
            if page.back { result[.back] = .historyBack } else if let opener { result[.back] = .requestReturn(opener) }
        }
        if menu.status(for: .forward).enabled { result[.forward] = .historyForward }
        if menu.status(for: menu.page.reloadCommand).enabled {
            switch page.reload {
            case .unavailable: break
            case .stop: result[.stop] = .stop
            case .reload: result[.reload] = .reload
            case .retryInitial(let entry): result[.reload] = .retryInitial(entry)
            }
        }
        return result
    }

    func isCurrent() -> Bool {
        guard let current else { return false }
        return freshState() == current.state
    }

    func retire() {
        current = nil
        reading = false
    }

    /// A host read can synchronously retire or replace this binding.
    private func freshState() -> State? {
        reading = true
        defer { reading = false }
        let state = read()
        return reading ? state : nil
    }

    func present() -> Presentation? {
        retire()
        guard let state = freshState() else { return nil }
        let token = UUID()
        current = (token, state)
        return Presentation(
            window: window, token: token, back: state.routes[.back] != nil,
            forward: state.routes[.forward] != nil, loading: state.page.reload == .stop,
            enabled: state.routes[.stop] != nil || state.routes[.reload] != nil)
    }

    /// Resolve once immediately before dispatch. Unload confirmation remains a separate live decision.
    func resolve(_ bytes: Data) -> Target? {
        guard let current, bytes.count <= 84,
            let action = Action.allCases.first(where: {
                bytes.elementsEqual("1|\(window.uuidString)|\(current.token.uuidString)|\($0.rawValue)".utf8)
            }), let destination = current.state.routes[action]
        else { return nil }
        retire()
        guard freshState() == current.state else { return nil }
        return Target(identity: current.state.page.identity, destination: destination)
    }
}

private extension DesktopPageNavigation.Action {
    var command: BrowserCommand {
        switch self {
        case .back: .back
        case .forward: .forward
        case .reload: .reload
        case .stop: .stop
        }
    }
}
