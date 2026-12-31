import AvenCore
import Foundation

/// Synchronous, inactive address button. Only Presentation crosses into the view.
final class DesktopAddressBinding {
    struct Document: Equatable {
        var id: UUID
        var url: URL
        var security: PageSecurity
    }

    struct Page: Equatable {
        var tab: UUID
        var profile: UUID
        var workspaceURL: URL
        var visible: URL
        var document: UUID
        /// Nil while provisional or failed. Never attach a previous document's security.
        var committed: Document?
    }

    struct Selection: Equatable {
        var window: UUID
        var isPrivate: Bool
        /// Rotate on page replacement, selection, admission or setting changes, even away and back.
        var epoch: UUID
        var page: Page?
    }

    struct Presentation: Encodable {
        let version = 1
        let window: UUID
        let token: UUID
        let label: String
        let hint: String
    }

    private struct State: Equatable {
        let selection: Selection
        let selectedTab: UUID?
        let space: UUID
        let revision: UInt64
        let full: Bool
        let intent: BrowserCommandIntent
    }

    private let read: () -> State?
    private var current: (state: State, token: UUID)?
    private var reading = false

    /// The host returns nil when closing, unavailable, or unable to admit editing.
    init(owner: DesktopWorkspace, window: UUID, selection: @escaping () -> Selection?) {
        read = { [weak owner] in
            guard let live = selection(), live.window == window, !live.isPrivate,
                let owner, !owner.visiting
            else { return nil }
            let child = window == owner.primaryWindowID ? nil : window
            guard let workspace = owner.commandSnapshot(in: child),
                owner.spaceIsAccessible(workspace.selectedSpaceID),
                let revision = owner.commandRevisions(in: child)?.rows
            else { return nil }
            return Self.state(live, workspace, revision, workspace.preferences ?? BrowserPreferences())
        }
    }

    init(privateWindow: DesktopPrivateWindow, selection: @escaping () -> Selection?) {
        read = { [weak privateWindow] in
            guard let live = selection(), live.isPrivate, let privateWindow,
                live.window == privateWindow.generation, let workspace = privateWindow.snapshot,
                let revision = privateWindow.commandRevisions?.rows, let preferences = privateWindow.addressPreferences
            else { return nil }
            return Self.state(live, workspace, revision, preferences)
        }
    }

    private static func state(
        _ live: Selection, _ workspace: Workspace, _ revision: UInt64, _ preferences: BrowserPreferences
    ) -> State? {
        guard let index = workspace.spaceIndex(workspace.selectedSpaceID) else { return nil }
        let space = workspace.spaces[index]
        if let selected = space.selectedTabID {
            guard let tab = space.tabs.first(where: { $0.id == selected }) else { return nil }
            if tab.folioID != nil {
                guard live.page == nil else { return nil }
            } else {
                guard let page = live.page, page.tab == selected, page.workspaceURL == tab.url,
                    workspace.profile(forTab: selected) == page.profile,
                    page.visible == page.workspaceURL || (live.isPrivate && page.committed == nil)
                else { return nil }
            }
        } else if live.page != nil {
            return nil
        }
        let context = BrowserCommandContext(selectedTab: space.selectedTabID)
        let intent = workspace.commandIntent(.openLocation, context: context, isPrivate: live.isPrivate)
        guard intent == .openCommandBar(edit: true, split: false) else { return nil }
        return State(
            selection: live, selectedTab: space.selectedTabID, space: space.id, revision: revision,
            full: preferences.showFullURL, intent: intent)
    }

    private func fresh() -> State? {
        reading = true
        defer { reading = false }
        let state = read()
        return reading ? state : nil
    }

    var presentedTab: UUID? { current?.state.selectedTab }

    func isCurrent() -> Bool {
        guard let current else { return false }
        return fresh() == current.state
    }

    func retire() {
        reading = false
        current = nil
    }

    static func content(_ page: Page?, full: Bool) -> (label: String, hint: String)? {
        var label = "Search or Enter URL…"
        var hint = ""
        if let page {
            let url = page.visible
            guard NavigationInput.isAllowed(url), url.user == nil, url.password == nil,
                !url.isFileURL || (url.host ?? "").isEmpty
            else { return nil }
            if url.scheme?.lowercased() == "view-source" {
                guard let inner = URL(string: String(url.absoluteString.dropFirst("view-source:".count))),
                    inner.user == nil, inner.password == nil,
                    !inner.isFileURL || (inner.host ?? "").isEmpty
                else { return nil }
            }
            var display = PageActionPresentation()
            display.tabURL = url
            guard let text = display.displayAddress(showFullURL: full),
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
            label = text
            if let committed = page.committed, committed.id == page.document, committed.url == url {
                display.pageURL = committed.url
                display.security = committed.security
                if display.insecure { hint = "Connection is not secure" }
            }
        }
        return (label, hint)
    }

    func present() -> Presentation? {
        retire()
        guard let state = fresh() else { return nil }
        guard let content = Self.content(state.selection.page, full: state.full) else { return nil }
        let frame = Presentation(
            window: state.selection.window, token: UUID(), label: content.label, hint: content.hint)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 1 << 20 else { return nil }
        current = (state, frame.token)
        return frame
    }

    func resolve(_ bytes: Data) -> BrowserCommandIntent? {
        guard let current,
            bytes.elementsEqual(
                "1|\(current.state.selection.window.uuidString)|\(current.token.uuidString)|edit-current".utf8)
        else { return nil }
        retire()
        guard fresh() == current.state else { return nil }
        return current.state.intent
    }
}
