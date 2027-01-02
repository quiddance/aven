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
    convenience init(owner: DesktopWorkspace, window: UUID, selection: @escaping () -> Selection?) {
        self.init(scope: DesktopPageScope(owner: owner, window: window), selection: selection)
    }

    convenience init(privateWindow: DesktopPrivateWindow, selection: @escaping () -> Selection?) {
        self.init(scope: DesktopPageScope(privateWindow: privateWindow), selection: selection)
    }

    private init(scope: DesktopPageScope, selection: @escaping () -> Selection?) {
        read = {
            guard let live = selection(), let match = scope.read(live) else { return nil }
            let context = BrowserCommandContext(selectedTab: match.selected)
            let intent = match.workspace.commandIntent(.openLocation, context: context, isPrivate: live.isPrivate)
            guard intent == .openCommandBar(edit: true, split: false) else { return nil }
            return State(
                selection: live, selectedTab: match.selected, space: match.workspace.selectedSpaceID,
                revision: match.revision,
                full: match.preferences.showFullURL, intent: intent)
        }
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

    static func matchesEdit(_ bytes: Data, window: UUID, token: UUID) -> Bool {
        bytes.elementsEqual("1|\(window.uuidString)|\(token.uuidString)|edit-current".utf8)
    }

    func resolve(_ bytes: Data) -> BrowserCommandIntent? {
        guard let current,
            Self.matchesEdit(bytes, window: current.state.selection.window, token: current.token)
        else { return nil }
        retire()
        guard fresh() == current.state else { return nil }
        return current.state.intent
    }
}
