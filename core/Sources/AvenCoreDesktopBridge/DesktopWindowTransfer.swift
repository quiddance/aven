import AvenCore
import Foundation

/// One synchronous owner per regular window and native root. No browser actions are executed here.
final class DesktopWindowTransfer {
    typealias FindOwner = DesktopFindIntents<UInt64>

    /// The host admits regular browsing and withdraws this prompt for overlays.
    struct EmptySearch: Encodable {
        let title: String
        let width: Int

        fileprivate func encoded() -> Data? {
            guard (33...65535).contains(width), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                !title.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
            return try? JSONEncoder().encode(self)
        }
    }

    struct Find {
        let document: UInt64
        let generation: UInt64
        var queryRevision: UInt64
        let count: String
        let spokenCount: String
        let previous: Bool
        let next: Bool
        let close: Bool
        var replacement: String?

        fileprivate func encoded() -> Data? {
            guard document > 0, generation > 0, queryRevision > 0,
                ![count, spokenCount, replacement ?? ""].contains(where: { $0.utf8.contains(0) })
            else { return nil }
            var state: [String: Any] = [
                "generation": generation, "query_revision": queryRevision, "shown": true,
                "count": count, "spoken_count": spokenCount, "previous": previous, "next": next, "close": close,
            ]
            state["replace_query"] = replacement
            return try? JSONSerialization.data(withJSONObject: ["document": document, "state": state])
        }
    }

    enum Result {
        case toolbar(DesktopToolbarBinding.Target)
        case sidebar(DesktopSidebarBinding.Target)
        case command(DesktopCommandRows.Target)
        case find(FindOwner.Delivery)
    }

    private struct Event: Codable {
        enum Kind: String, Codable {
            case sidebar, commands, find, toolbar, dismiss, empty, footer, archive, downloads, tabMenu, folderMenu,
                rename, tabIcon
        }
        let version: UInt8
        let window: UUID
        let space: UUID
        let revision: UInt64
        let kind: Kind
        let payload: String

        static func read(_ bytes: Data) -> Self? {
            guard bytes.count <= 1 << 20, let event = try? JSONDecoder().decode(Self.self, from: bytes),
                event.version == 1
            else { return nil }
            // Match the compact, key-sorted Rust envelope. Reject extra, duplicate or coerced fields.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(event)) == bytes ? event : nil
        }
    }

    private weak var owner: DesktopWorkspace?
    private let window: UUID
    private let toolbar: DesktopToolbarBinding?
    private let sidebar: DesktopSidebarBinding
    private var commands: (bar: DesktopCommandBar, transfer: DesktopCommandTransfer, opening: UInt64)?
    private struct RowOpening {
        let scope: DesktopTabMenu.Scope
        let tab: UUID
        let menu: DesktopTabMenu
        // Exact authorized content through the heading, before the menu and toolbar.
        let sidebar: Data
        var editor: DesktopTabRename?
        var icon: DesktopTabIcon?
        var iconSubmission: Data?
    }
    private(set) var artwork: Artwork?
    private var installing: Artwork?
    private var rowMenu: RowOpening?
    private var drawer: (any DesktopWindowDrawer)?
    private var footerGrant: FooterGrant?
    private var emptyToken: UUID?
    private var currentSpace: UUID?
    private var batch: FindBatch?
    private var currentFind: Find?
    private var findPage: UInt64?
    private var generation: UInt64 = 0
    private var sending = false
    private var submitting = false
    private(set) var revision: UInt64 = 0
    let root = FindOwner.Root()

    init(
        owner: DesktopWorkspace, window: UUID,
        toolbarSelection: (() -> DesktopToolbarBinding.Selection?)? = nil
    ) {
        self.owner = owner
        self.window = window
        toolbar = toolbarSelection.map { DesktopToolbarBinding(owner: owner, window: window, read: $0) }
        sidebar = DesktopSidebarBinding(owner: owner, window: window)
    }

    deinit { drawer?.retire() }

    /// Call synchronously on dismissal or any loss of row admission, including from
    /// the toolbar reader or send callback during present. Delivery checks this before
    /// and after send. This also retires nested menus and any tab editor.
    /// Call after a successful Windows save to discard its pending retry.
    func retireTabMenu() {
        rowMenu?.icon?.retire()
        rowMenu?.editor?.retire()
        rowMenu?.menu.retire()
        rowMenu = nil
    }

    /// Read the live host ticket for the supplied sidebar presentation. Do not
    /// cache the observation across toolbar reads or native menu dismissal.
    typealias FolderMenuReader = (UUID) -> DesktopFolderMenu.Source?

    /// Call synchronously on dismissal or loss of header ownership, including
    /// changes from toolbar, admission and delivery callbacks.
    func retireFolderMenu() {
        sidebar.retireFolderMenu()
    }

    private func invalidate() {
        batch?.seal()
        batch = nil
        if let artwork { retireArtwork(artwork) }
        retireTabMenu()
        drawer?.retire()
        drawer = nil
        footerGrant = nil
        emptyToken = nil
        currentSpace = nil
        currentFind = nil
        findPage = nil
        toolbar?.retire()
        sidebar.retire()
        commands?.transfer.retire()
        commands = nil
    }

    private func start() -> Bool {
        guard !sending else { return false }
        batch?.seal()
        batch = nil
        guard revision < UInt64.max else { invalidate(); return false }
        sending = true
        footerGrant = nil
        if let artwork { retireArtwork(artwork) }
        revision += 1
        return true
    }

    private var header: String {
        #"{"version":1,"window":"\#(window.uuidString)","revision":\#(revision),"content":"#
    }

    func clear(send: (Data) -> Bool) -> Bool {
        guard start() else { return false }
        defer { sending = false }
        invalidate()
        return send(Data((header + "null}").utf8))
    }

    /// An explicit handoff for the next snapshot of the retained native page.
    /// Only hosts mounted with a page slot may request one.
    struct PageFocus {
        fileprivate let root: FindOwner.Root
        fileprivate let revision: UInt64
        fileprivate let key: UInt64
    }

    func pageFocusTarget(_ state: DesktopSidebarState) -> PageFocus? {
        guard !sending, !submitting, drawer == nil, owner?.visiting == false, currentSpace == state.spaceID,
            sidebar.isCurrent(state), let key = toolbar?.displayedPage
        else { return nil }
        return PageFocus(root: root, revision: revision, key: key)
    }

    private func regularSpace(_ owner: DesktopWorkspace, spaceID: UUID) -> AvenSpace? {
        guard let workspace = owner.commandSnapshot(in: window == owner.primaryWindowID ? nil : window),
            workspace.selectedSpaceID == spaceID, let index = workspace.spaceIndex(spaceID),
            workspace.spaces[index].protection == nil, owner.spaceIsAccessible(spaceID)
        else { return nil }
        return workspace.spaces[index]
    }

    private static func catalogGlyph(_ icon: String) -> Bool {
        guard icon.unicodeScalars.count == 1, let glyph = icon.unicodeScalars.first else { return false }
        return (0xE000...0xF8FF).contains(glyph.value)
    }

    /// The host chooses a catalog glyph. The selected Space supplies the text and disclosure state.
    private func heading(_ icon: String, in owner: DesktopWorkspace, spaceID: UUID) -> Data? {
        guard Self.catalogGlyph(icon), let space = regularSpace(owner, spaceID: spaceID),
            !space.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !space.name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return nil }
        return try? JSONSerialization.data(withJSONObject: [
            "name": space.name, "icon": icon, "collapsed": space.pinsCollapsed,
        ])
    }

    /// Observations live only for this synchronous send. The host must withdraw admission
    /// on window, Space, layout or authorization changes, including during a toolbar read.
    struct SidebarDetails {
        let window, space: UUID
        let host: DesktopDynamicPreview.Host
        // Capture only the weak native artwork handle. No image or host
        // observation is kept alive by this opt-in.
        var revokeArtwork: ((UInt64, UUID) -> Void)?
        var counts = true
        var newTabHelp = true
        var macShortcut: ((UUID, UInt64) -> DesktopSidebarBinding.MacNewTabShortcut?)?
        let admitted: () -> Bool

        fileprivate func matches(_ state: DesktopSidebarState, menu: TabMenu?) -> Bool {
            guard window == state.windowID, space == state.spaceID else { return false }
            switch (host, menu?.host) {
            case (_, nil), (.mac, .macOS), (.windows, .windows): return true
            default: return false
            }
        }
    }

    /// Sample after the toolbar reader and outside the cached menu-to-editor prefix.
    /// Omission withdraws the prior display without invalidating the underlying rows.
    private func appendDetails(
        _ details: SidebarDetails, state: DesktopSidebarState, token: UUID, to bytes: inout Data
    ) -> Bool {
        guard details.admitted() else { return false }
        let shortcut = details.newTabHelp && details.host == .mac ? details.macShortcut?(token, revision) : nil
        guard details.admitted(), let owner, owner.spaceAuthentication == nil, !owner.visiting else { return false }
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: details.host)
        var included = false
        if details.newTabHelp,
            let help = sidebar.newTabHelp(source, presentation: token, revision: revision, mac: shortcut)
        {
            bytes.append(Data(#","new_tab_help":"#.utf8))
            bytes.append(help)
            included = true
        }
        if details.counts, let counts = sidebar.essentialCounts(source, presentation: token, revision: revision) {
            bytes.append(Data(#","counts":"#.utf8))
            bytes.append(counts)
            included = true
        }
        return included || details.revokeArtwork != nil
    }

    func present(
        _ state: DesktopSidebarState, find: Find?, bar: DesktopCommandBar?,
        focusPage: PageFocus? = nil, commandEditor: UUID? = nil,
        splitGuidance: DesktopCommandTransfer.SplitGuidance? = nil, headingIcon: String? = nil,
        emptySearch: EmptySearch? = nil, tabMenu: TabMenu? = nil, folderMenu: FolderMenuReader? = nil,
        sidebarDetails: SidebarDetails? = nil, footer: Footer? = nil, archive: DesktopWindowArchive? = nil,
        downloads: DesktopWindowDownloads? = nil, send: (Data) -> Bool
    ) -> Bool {
        // A refresh must not carry the old query across undrained input.
        let requested: (any DesktopWindowDrawer)?
        if let archive {
            guard downloads == nil else { return false }
            requested = archive
        } else {
            requested = downloads
        }
        guard requested == nil || requested === drawer,
            batch == nil || find?.generation != batch?.generation, start()
        else { return false }
        if requested == nil {
            drawer?.retire()
            drawer = nil
        }
        let editing = rowMenu?.editor != nil || rowMenu?.icon != nil
        retireTabMenu()
        var accepted = false
        defer {
            if !accepted { invalidate() }
            sending = false
        }
        if let focusPage {
            guard focusPage.root === root, focusPage.revision == revision - 1,
                currentSpace == state.spaceID, sidebar.isCurrent(state),
                toolbar?.displayedPage == focusPage.key, bar == nil, find == nil
            else { return false }
        }
        guard let owner, !owner.visiting, headingIcon == nil || toolbar != nil,
            let presentation = sidebar.present(state, headingActive: headingIcon != nil)
        else { return false }
        // Only UUIDs and positive integers are interpolated. Preserve each nested encoder's bytes.
        var bytes = Data(
            #"{"space":"\#(state.spaceID.uuidString)","sidebar_token":"\#(presentation.token.uuidString)","sidebar":"#
                .utf8)
        bytes.append(presentation.bytes)
        if let requested {
            guard let toolbar, headingIcon == nil, footer == nil, sidebarDetails == nil, folderMenu == nil,
                tabMenu == nil, focusPage == nil, bar == nil, emptySearch == nil, !editing, !submitting,
                requested.admitted(owner, state: state, page: toolbar.displayedPage),
                let body = requested.frame(revision: revision)
            else { return false }
            bytes.append(Data((archive == nil ? #","downloads":"# : #","archive":"#).utf8))
            bytes.append(body)
        }
        if let emptySearch {
            guard toolbar != nil, bar == nil, find == nil, focusPage == nil,
                let space = regularSpace(owner, spaceID: state.spaceID), space.selectedTabID == nil,
                let encoded = emptySearch.encoded()
            else { return false }
            bytes.append(Data(#","empty":"#.utf8))
            bytes.append(encoded)
        }
        if let headingIcon {
            guard let encoded = heading(headingIcon, in: owner, spaceID: state.spaceID) else { return false }
            bytes.append(Data(#","heading":"#.utf8))
            bytes.append(encoded)
        }
        if let footer {
            guard let headingIcon, tabMenu == nil, folderMenu == nil, bar == nil, emptySearch == nil,
                focusPage == nil, !editing, !submitting, sidebarDetails == nil || sidebarDetails?.host == footer.host,
                let grant = FooterGrant(
                    footer, presentation: presentation.token, state: state, owner: owner,
                    headingIcon: headingIcon)
            else { return false }
            footerGrant = grant
            bytes.append(Data(#","footer":"#.utf8))
            bytes.append(grant.encoded)
        }
        if let folderMenu {
            guard headingIcon != nil, tabMenu == nil, bar == nil, commandEditor == nil, focusPage == nil,
                emptySearch == nil, !submitting, !editing, let source = folderMenu(presentation.token),
                sidebarDetails == nil || sidebarDetails?.host == source.host,
                let encoded = sidebar.presentFolderMenu(state, current: source)
            else { return false }
            bytes.append(Data(#","folder_menu":"#.utf8))
            bytes.append(encoded)
        }
        if let tabMenu {
            guard headingIcon != nil, bar == nil, focusPage == nil, emptySearch == nil, !submitting else {
                return false
            }
            let scope = DesktopTabMenu.Scope(window: window, space: state.spaceID, generation: presentation.token)
            guard let source = tabMenu.source(scope, owner: owner, selection: state.selection) else { return false }
            let menu: DesktopTabMenu
            switch tabMenu.availability {
            case .macOS(let store, _, _, _, _):
                menu = DesktopTabMenu(scope: scope, macSource: store, tab: tabMenu.tab)
            case .windows:
                menu = DesktopTabMenu(scope: scope, owner: owner, tab: tabMenu.tab)
            }
            guard let encoded = menu.present(source, includeMove: true, includeWebsite: true) else { return false }
            rowMenu = RowOpening(scope: scope, tab: tabMenu.tab, menu: menu, sidebar: bytes)
            bytes.append(Data(#","tab_menu":"#.utf8))
            bytes.append(encoded)
        }
        if let find {
            if find.generation == generation {
                guard currentSpace == state.spaceID, let currentFind, currentFind.document == find.document,
                    find.replacement == nil
                        ? find.queryRevision == currentFind.queryRevision
                        : find.queryRevision > currentFind.queryRevision
                else { return false }
            } else {
                guard find.generation > generation, find.replacement != nil else { return false }
                generation = find.generation
            }
            guard let encoded = find.encoded() else { return false }
            bytes.append(Data(#","find":"#.utf8))
            bytes.append(encoded)
        }
        guard splitGuidance == nil || commandEditor != nil, commandEditor == nil || bar != nil else { return false }
        if commands?.bar !== bar || commands?.transfer.editorID != commandEditor {
            commands?.transfer.retire()
            commands = bar.map {
                ($0, DesktopCommandTransfer(bar: $0, includeFrequent: true, editorID: commandEditor), revision)
            }
        }
        if let commands {
            guard commands.bar.belongs(to: owner, window: window, space: state.spaceID),
                let rows = commands.transfer.refresh(splitGuidance: splitGuidance)
            else { return false }
            let session = commands.transfer.session.uuidString
            let edit = commandEditor == nil ? "" : #","generation":\#(commands.transfer.editGeneration)"#
            let prefix =
                #","commands":{"session":"\#(session)","revision":\#(commands.transfer.revision),"opening":\#(commands.opening)\#(edit),"state":"#
            bytes.append(Data(prefix.utf8))
            bytes.append(rows)
            bytes.append(Data("}".utf8))
        }
        // The selection reader can change the workspace. Validate the root on both sides
        // of the toolbar's synchronous send, including its post-delivery selection read.
        var includedDetails = false
        var provisional: Artwork?
        func stillCurrent() -> Bool {
            // The header reader can revoke details and the admission reader can
            // retire the header. Compare the retained ticket after both callbacks.
            let fresh = folderMenu?(presentation.token)
            guard !includedDetails || (sidebarDetails?.admitted() == true && owner.spaceAuthentication == nil)
            else { return false }
            if folderMenu != nil {
                guard let fresh, sidebar.folderMenuSource(state) == fresh else { return false }
            }
            if let provisional {
                guard artwork === provisional, sidebar.acceptsArtwork(state, presentation: presentation.token)
                else { return false }
            }
            if let requested {
                guard requested.admitted(owner, state: state, page: toolbar?.displayedPage),
                    requested.matchesFrame(revision)
                else { return false }
            }
            if footer != nil, footerGrant?.current(owner) != true { return false }
            return sidebar.isCurrent(state, presentation: presentation.token)
                && commands?.transfer.editorIsCurrent != false
                && (splitGuidance == nil || commands?.transfer.splitGuidanceIsCurrent == true)
                && (tabMenu == nil || rowMenu != nil)
        }
        func deliver() -> Bool {
            stillCurrent() && installingArtwork(provisional) { deliverContent(bytes, send: send) }
        }
        if let toolbar {
            guard
                toolbar.present(
                    retainingSelection: requested != nil,
                    send: { frame in
                        if emptySearch != nil, toolbar.displayedPage != nil { return false }
                        if let focusPage {
                            guard toolbar.displayedPage == focusPage.key else { return false }
                            bytes.append(Data(#","focus_page":\#(focusPage.key)"#.utf8))
                        }
                        if let find {
                            guard let page = toolbar.displayedPage,
                                currentFind?.generation != find.generation || findPage == page
                            else { return false }
                        }
                        bytes.append(Data(#","toolbar":"#.utf8))
                        bytes.append(frame)
                        if let sidebarDetails, sidebarDetails.matches(state, menu: tabMenu),
                            regularSpace(owner, spaceID: state.spaceID) != nil, owner.spaceAuthentication == nil
                        {
                            includedDetails = appendDetails(
                                sidebarDetails, state: state, token: presentation.token, to: &bytes)
                            if includedDetails, let revoke = sidebarDetails.revokeArtwork,
                                headingIcon != nil, bar == nil, focusPage == nil, emptySearch == nil
                            {
                                // Publish the style with the frame. No side delivery can
                                // enter until the toolbar and host have both accepted it.
                                provisional = Artwork(
                                    revision: revision, presentation: presentation.token,
                                    host: sidebarDetails.host, revoke: revoke)
                                artwork = provisional
                                bytes.append(Data(#","artwork_style":"\#(sidebarDetails.host.rawValue)""#.utf8))
                            }
                        }
                        return deliver()
                    })
            else { return false }
        } else if !deliver() {
            return false
        }
        guard stillCurrent() else { return false }
        emptyToken = emptySearch == nil ? nil : presentation.token
        currentSpace = state.spaceID
        currentFind = find
        findPage = find == nil ? nil : toolbar?.displayedPage
        accepted = true
        return true
    }

    private func deliverContent(_ content: Data, send: (Data) -> Bool) -> Bool {
        var frame = Data(header.utf8)
        frame.append(content)
        frame.append(Data("}}".utf8))
        return frame.count <= 1 << 20 && send(frame)
    }

    private func currentEvent(_ bytes: Data, state: DesktopSidebarState) -> Event? {
        guard !sending else { return nil }
        guard owner?.visiting == false, currentSpace == state.spaceID, sidebar.isCurrent(state) else {
            drawer?.retire()
            footerGrant = nil
            if let artwork { retireArtwork(artwork) }
            retireFolderMenu()
            retireTabMenu()
            return nil
        }
        guard let event = Event.read(bytes), event.window == window, event.space == state.spaceID,
            event.revision == revision, event.kind != .find || batch == nil,
            drawer == nil || event.kind == .find || event.kind == .toolbar
                || (event.kind == .archive && drawer is DesktopWindowArchive)
                || (event.kind == .downloads && drawer is DesktopWindowDownloads)
        else { return nil }
        if event.kind != .find && event.kind != .footer { footerGrant = nil }
        if event.kind != .find, let artwork { retireArtwork(artwork) }
        if event.kind != .folderMenu { retireFolderMenu() }
        if event.kind != .tabMenu && event.kind != .rename && event.kind != .tabIcon { retireTabMenu() }
        return event
    }

    /// On success the host closes the command presentation in its next frame.
    func consumeDismissal(_ bytes: Data, state: DesktopSidebarState, bar: DesktopCommandBar) -> Bool {
        guard !submitting, let event = currentEvent(bytes, state: state), event.kind == .dismiss,
            let commands, commands.bar === bar,
            commands.transfer.consumeDismissal(event.payload, opening: commands.opening)
        else { return false }
        self.commands = nil
        return true
    }

    /// Admission may synchronously replace the frame. Recheck both envelopes before changing the workflow.
    func submitCommand(
        _ bytes: Data, state: DesktopSidebarState, bar: DesktopCommandBar,
        admit: (DesktopCommandRows.Target) -> Bool,
        deliver: (DesktopCommandRows.Target, DesktopCommandSubmission, String) -> Void
    ) -> Bool {
        guard !submitting, let event = currentEvent(bytes, state: state), event.kind == .commands,
            let commands, commands.bar === bar
        else { return false }
        submitting = true
        defer { submitting = false }
        let payload = Data(event.payload.utf8)
        guard let target = commands.transfer.resolve(payload), bar.supportsSubmission(of: target), admit(target),
            currentEvent(bytes, state: state) != nil, self.commands?.transfer === commands.transfer,
            let (kind, value) = commands.transfer.consume(payload, expected: target)
        else { return false }
        deliver(target, kind, value)
        return true
    }

    /// Local event metadata only. Supply the original committed bytes synchronously.
    struct CommandEdit {
        let root: FindOwner.Root
        let window, space, session, editorID: UUID
        let rootRevision, revision, generation: UInt64
    }

    func commitEdit(
        _ event: CommandEdit, draft: String, state: DesktopSidebarState, bar: DesktopCommandBar,
        editor: () -> (UUID, DesktopCommandKeyboard.Editor)?
    ) -> Bool {
        func matches(_ transfer: DesktopCommandTransfer) -> Bool {
            !sending && owner?.visiting == false && event.root === root && event.window == window
                && event.space == state.spaceID && currentSpace == state.spaceID && event.rootRevision == revision
                && commands?.bar === bar && commands?.transfer === transfer && event.session == transfer.session
                && event.revision == transfer.revision && sidebar.isCurrent(state)
                && transfer.acceptsEdit(editor: event.editorID, generation: event.generation)
        }
        guard !submitting, let transfer = commands?.transfer, matches(transfer) else { return false }
        submitting = true
        defer { submitting = false }
        guard let (id, live) = editor(), id == event.editorID, live.generation == event.generation,
            live.focused, !live.composing, live.draft.utf8.elementsEqual(draft.utf8), matches(transfer)
        else { return false }
        return transfer.commitEdit(editor: id, generation: event.generation, draft: draft)
    }

    /// The host returns nil for an ineligible native event (including suppressed repeat).
    /// Sample the editor again after admission, before revalidating either projection.
    func submitKeyboard(
        _ event: DesktopCommandKeyboard, state: DesktopSidebarState, bar: DesktopCommandBar,
        editor: () -> DesktopCommandKeyboard.Editor?,
        admit: (DesktopCommandRows.Target) -> Bool,
        deliver: (DesktopCommandRows.Target, DesktopCommandSubmission, String) -> Void
    ) -> Bool {
        func matches() -> Bool {
            !sending && owner?.visiting == false && event.window == window && event.space == state.spaceID
                && currentSpace == state.spaceID && event.rootRevision == revision && commands?.bar === bar
                && sidebar.isCurrent(state)
        }
        guard !submitting, matches(), let transfer = commands?.transfer,
            event.session == transfer.session, event.revision == transfer.revision
        else { return false }
        submitting = true
        defer { submitting = false }
        guard let first = editor(), event.accepts(first), matches(),
            let target = transfer.keyboardTarget(event, draft: first.draft), admit(target), matches(),
            let last = editor(), event.accepts(last), matches(),
            let (kind, value) = transfer.consumeKeyboard(event, draft: last.draft, expected: target)
        else { return false }
        deliver(target, kind, value)
        return true
    }

    func resolve(_ bytes: Data, state: DesktopSidebarState, findOwner: FindOwner? = nil, document: UInt64? = nil)
        -> Result?
    {
        guard let event = currentEvent(bytes, state: state) else { return nil }
        let payload = Data(event.payload.utf8)
        switch event.kind {
        case .dismiss, .footer, .archive, .downloads, .tabMenu, .folderMenu, .rename, .tabIcon: return nil
        case .empty:
            guard let token = emptyToken, event.payload == token.uuidString, let toolbar, let owner else { return nil }
            sending = true
            defer {
                invalidate()
                sending = false
            }
            guard toolbar.matchesEmptySelection(), sidebar.isCurrent(state),
                let space = regularSpace(owner, spaceID: state.spaceID), space.selectedTabID == nil
            else { return nil }
            return .sidebar(.command(.newTab))
        case .toolbar:
            // Block nested root delivery while native selection evidence is being sampled.
            guard let toolbar else { return nil }
            sending = true
            defer { sending = false }
            guard let target = toolbar.resolve(payload), sidebar.isCurrent(state) else { return nil }
            return .toolbar(target)
        case .sidebar: return sidebar.resolve(payload, state: state).map(Result.sidebar)
        case .commands: return commands?.transfer.resolve(payload).map(Result.command)
        case .find:
            if currentFind != nil, let toolbar {
                sending = true
                defer { sending = false }
                guard let findPage, toolbar.displayedPage == findPage, toolbar.matchesDisplayedPage(),
                    sidebar.isCurrent(state)
                else { invalidate(); return nil }
            }
            return ingestFind(payload, findOwner: findOwner, document: document)
        }
    }

    private func ingestFind(_ payload: Data, findOwner: FindOwner?, document: UInt64?) -> Result? {
        guard let currentFind, let document, document == currentFind.document, let findOwner,
            findOwner.revision == currentFind.queryRevision,
            findOwner.owns(root, generation: currentFind.generation, on: document)
        else { return nil }
        let delivery = findOwner.ingest(
            payload, from: root, on: document,
            buttons: .init(previous: currentFind.previous, next: currentFind.next, close: currentFind.close))
        if case .ignored = delivery { return nil }
        if findOwner.session.presentation == nil {
            self.currentFind = nil
            findPage = nil
        } else {
            self.currentFind?.queryRevision = findOwner.revision
        }
        return .find(delivery)
    }
}

extension DesktopWindowTransfer {
    /// Supply fresh native availability for this exact row on delivery and after menu tracking.
    /// The window owner supplies the presentation token, never the application or event payload.
    struct TabMenu {
        var window, space, tab: UUID
        var admitted: Bool
        var availability: DesktopSpaceAccess.Availability
        var host: DesktopTabMenu.Host

        fileprivate func source(_ scope: DesktopTabMenu.Scope, owner: DesktopWorkspace, selection: TabSelection)
            -> DesktopTabMenu.Source?
        {
            guard admitted, window == scope.window, space == scope.space else { return nil }
            if case .macOS(_, _, let workspace, _, _) = availability {
                let child = window == owner.primaryWindowID ? nil : window
                guard owner.commandSnapshot(in: child) == workspace else { return nil }
                // TabSidebar replaces the ordinary Mac menu with batch actions for these rows.
                if selection.spaceID == space, selection.ids.contains(tab), selection.ids.count > 1,
                    let current = workspace.spaces.first(where: { $0.id == space }),
                    current.selectionOrder(includingHidden: true).filter(selection.ids.contains).count > 1
                {
                    return nil
                }
            }
            return .init(workspace: .init(scope: scope, admitted: admitted, availability: availability), host: host)
        }
    }

    // Called under the send guard, after the toolbar has sampled its selection.
    // Either reader can revoke the row while running.
    private func rowSource(_ opening: RowOpening, state: DesktopSidebarState, current: () -> TabMenu?) -> DesktopTabMenu
        .Source?
    {
        guard let owner, !owner.visiting, rowMenu?.menu === opening.menu,
            let sample = current(), sample.tab == opening.tab, rowMenu?.menu === opening.menu,
            !owner.visiting, sidebar.isCurrent(state, presentation: opening.scope.generation),
            let source = sample.source(opening.scope, owner: owner, selection: state.selection)
        else { return nil }
        return source
    }

    private func withRow<T>(
        _ opening: RowOpening, state: DesktopSidebarState, current: () -> TabMenu?,
        perform: (DesktopTabMenu.Source) -> T?
    ) -> T? {
        guard !sending, !submitting else { return nil }
        sending = true
        defer { sending = false }
        guard toolbar?.matchesDisplayedSelection() == true,
            let source = rowSource(opening, state: state, current: current)
        else { retireTabMenu(); return nil }
        return perform(source)
    }

    /// Folder actions never continue through the tab rename or icon editor.
    func resolveFolderMenu(_ bytes: Data, state: DesktopSidebarState, current: FolderMenuReader)
        -> DesktopFolderMenu.Proposal?
    {
        guard !submitting, let event = currentEvent(bytes, state: state), event.kind == .folderMenu else { return nil }
        sending = true
        defer { sending = false }
        guard let opening = sidebar.folderMenuSource(state), toolbar?.matchesDisplayedSelection() == true,
            current(opening.presentation) == opening, toolbar?.matchesDisplayedSelection() == true,
            sidebar.folderMenuSource(state) == opening
        else { retireFolderMenu(); return nil }
        return sidebar.resolveFolderMenu(Data(event.payload.utf8), state: state, current: opening)
    }

    /// Supply live expressions so revocation from the toolbar reader precedes host admission.
    func resolveTabMenu(_ bytes: Data, state: DesktopSidebarState, current: @autoclosure () -> TabMenu?)
        -> DesktopTabMenu.Effect?
    {
        guard !submitting, let event = currentEvent(bytes, state: state), event.kind == .tabMenu,
            let opening = rowMenu, opening.editor == nil, opening.icon == nil
        else { return nil }
        return withRow(opening, state: state, current: current) { source in
            let effect = opening.menu.resolve(Data(event.payload.utf8), current: source)
            if case .rename? = effect {
                guard let editor = opening.menu.takeRename(source) else { retireTabMenu(); return nil }
                rowMenu?.editor = editor
            } else if case .icon? = effect {
                guard let icon = opening.menu.takeIcon(source) else { retireTabMenu(); return nil }
                rowMenu?.icon = icon
            } else {
                retireTabMenu()
            }
            return effect
        }
    }

    /// Continue only the consumed menu's own field. Preserve the sidebar token and Find
    /// generation while giving the toolbar fresh one-use actions for the same selection.
    func presentRename(
        _ state: DesktopSidebarState, rootRevision: UInt64, failed: Bool = false,
        current: @autoclosure () -> TabMenu?, send: (Data) -> Bool
    ) -> Bool {
        guard !submitting, revision == rootRevision, let opening = rowMenu, let editor = opening.editor,
            failed ? editor.canRetry : editor.revision == 0
        else { return false }
        return presentRowEditor(
            opening, state: state, current: current, field: "rename",
            encode: { source in
                failed ? editor.failedSave(revision: editor.revision, current: source) : editor.present(source)
            }, isCurrent: editor.isCurrent, send: { bytes, _ in send(bytes) })
    }

    private func presentRowEditor(
        _ opening: RowOpening, state: DesktopSidebarState, current: () -> TabMenu?, field: String,
        encode: (DesktopTabMenu.Source) -> Data?, isCurrent: (DesktopTabMenu.Source) -> Bool,
        send: (Data, DesktopTabMenu.Source) -> Bool
    ) -> Bool {
        guard batch == nil, let toolbar, start()
        else { return false }
        var accepted = false
        defer {
            if !accepted { invalidate() }
            sending = false
        }
        var find = currentFind
        find?.replacement = nil
        guard
            toolbar.present(
                retainingSelection: true,
                send: { frame in
                    guard let source = rowSource(opening, state: state, current: current),
                        let editor = encode(source)
                    else { return false }
                    var bytes = opening.sidebar
                    bytes.append(Data(#","\#(field)":"#.utf8))
                    bytes.append(editor)
                    if let find {
                        guard let page = toolbar.displayedPage, page == findPage, let encoded = find.encoded() else {
                            return false
                        }
                        bytes.append(Data(#","find":"#.utf8))
                        bytes.append(encoded)
                    }
                    bytes.append(Data(#","toolbar":"#.utf8))
                    bytes.append(frame)
                    return deliverContent(bytes) { send($0, source) }
                }), let source = rowSource(opening, state: state, current: current), isCurrent(source)
        else { return false }
        currentFind = find
        accepted = true
        return true
    }

    func editRename(
        rootRevision: UInt64, session: UUID, revision: UInt64, draft: String,
        state: DesktopSidebarState, current: @autoclosure () -> TabMenu?
    ) -> Bool {
        guard rootRevision == self.revision, let opening = rowMenu, let editor = opening.editor,
            session == editor.session, revision == editor.revision, revision > 0, !editor.canRetry
        else { return false }
        return withRow(opening, state: state, current: current) { source in
            guard editor.edit(session: session, revision: revision, draft: draft, current: source)
            else { retireTabMenu(); return false }
            return true
        } ?? false
    }

    func resolveRename(_ bytes: Data, state: DesktopSidebarState, current: @autoclosure () -> TabMenu?)
        -> DesktopTabRename.Effect?
    {
        guard let event = currentEvent(bytes, state: state), event.kind == .rename,
            let opening = rowMenu, let editor = opening.editor, editor.revision > 0, !editor.canRetry
        else { return nil }
        return withRow(opening, state: state, current: current) { source in
            let effect = editor.resolve(Data(event.payload.utf8), current: source)
            if editor.retired { retireTabMenu() }
            return effect
        }
    }

    typealias IconValidator = (UInt64, UUID, UInt64, Int, String) -> UInt64?

    /// The initial validation runs inside snapshot delivery. Use the checked source
    /// without re-entering the toolbar reader. Recheck both after delivery.
    func presentTabIcon(
        _ state: DesktopSidebarState, rootRevision: UInt64, failed: Bool = false,
        current: @autoclosure () -> TabMenu?, send: (Data, IconValidator) -> Bool
    ) -> Bool {
        guard !submitting, revision == rootRevision, let opening = rowMenu, let icon = opening.icon,
            failed ? opening.iconSubmission != nil : icon.revision == 0
        else { return false }
        let accepted = presentRowEditor(
            opening, state: state, current: current, field: "tab_icon",
            encode: { source in
                guard let editor = icon.present(source, failedSave: opening.iconSubmission) else { return nil }
                let prefix =
                    #"{"menu":"\#(opening.menu.session.uuidString)","tab":"\#(opening.tab.uuidString)","editor":"#
                var frame = Data(prefix.utf8)
                frame.append(editor)
                frame.append(0x7D)
                return frame
            }, isCurrent: icon.isCurrent
        ) { bytes, source in
            send(bytes) { root, session, revision, preset, emoji in
                guard root == self.revision, self.rowMenu?.icon === icon, icon.session == session,
                    self.sidebar.isCurrent(state, presentation: opening.scope.generation)
                else { return nil }
                return icon.validate(revision: revision, preset: preset, emoji: emoji, current: source)
            }
        }
        if accepted { rowMenu?.iconSubmission = nil }
        return accepted
    }

    func validateTabIcon(
        rootRevision: UInt64, session: UUID, revision: UInt64, preset: Int, emoji: String,
        state: DesktopSidebarState, current: @autoclosure () -> TabMenu?
    ) -> UInt64? {
        guard rootRevision == self.revision, let opening = rowMenu, let icon = opening.icon,
            icon.session == session, icon.revision == revision, revision > 0, opening.iconSubmission == nil
        else { return nil }
        return withRow(opening, state: state, current: current) { source in
            let ticket = icon.validate(revision: revision, preset: preset, emoji: emoji, current: source)
            if icon.retired { retireTabMenu() }
            return ticket
        }
    }

    func resolveTabIcon(_ bytes: Data, state: DesktopSidebarState, current: @autoclosure () -> TabMenu?)
        -> DesktopTabIcon.Effect?
    {
        guard let event = currentEvent(bytes, state: state), event.kind == .tabIcon,
            let opening = rowMenu, let icon = opening.icon, icon.revision > 0, opening.iconSubmission == nil
        else { return nil }
        return withRow(opening, state: state, current: current) { source in
            let payload = Data(event.payload.utf8)
            let effect = icon.resolve(payload, current: source)
            if icon.retired {
                retireTabMenu()
            } else if case .save? = effect {
                rowMenu?.iconSubmission = payload
            }
            return effect
        }
    }
}

extension DesktopWindowTransfer {
    /// Object identity scopes delivery to this exact root and presentation.
    final class Artwork {
        let revision: UInt64
        let presentation: UUID
        fileprivate let host: DesktopDynamicPreview.Host
        fileprivate let revoke: (UInt64, UUID) -> Void

        fileprivate init(
            revision: UInt64, presentation: UUID, host: DesktopDynamicPreview.Host,
            revoke: @escaping (UInt64, UUID) -> Void
        ) {
            self.revision = revision
            self.presentation = presentation
            self.host = host
            self.revoke = revoke
        }
    }

    struct ArtworkRequest {
        let tab, profile: UUID
        let role: DesktopSidebarIcon.Role?  // nil is an Essential
        let revision: UInt64
    }

    /// Call synchronously on loss of host admission, including from a reader.
    /// An old completion must never withdraw a replacement window's images.
    func retireArtwork(_ grant: Artwork) {
        guard artwork === grant else { return }
        artwork = nil
        guard installing !== grant else { return }
        let busy = sending
        sending = true
        defer { sending = busy }
        grant.revoke(grant.revision, grant.presentation)
    }

    /// A callback can retire the grant before the native side installs its
    /// content. Drop Swift authority immediately but revoke the native handle
    /// only after the synchronous borrow ends. Both callers hold the send guard.
    private func installingArtwork(_ grant: Artwork?, send: () -> Bool) -> Bool {
        guard let grant else { return send() }
        installing = grant
        let accepted = send()
        installing = nil
        guard artwork === grant else {
            grant.revoke(grant.revision, grant.presentation)
            return false
        }
        return accepted
    }

    typealias ArtworkReader = () -> DesktopDynamicPreview.Source?

    private func artworkSource(_ grant: Artwork, _ current: ArtworkReader) -> DesktopDynamicPreview.Source? {
        guard artwork === grant, revision == grant.revision, toolbar?.matchesDisplayedSelection() == true,
            artwork === grant, let source = current(), source.host == grant.host, source.admitted,
            toolbar?.matchesDisplayedSelection() == true, artwork === grant,
            sidebar.acceptsArtwork(source.state, presentation: grant.presentation)
        else { return nil }
        return source
    }

    private func canIssue(_ grant: Artwork, _ request: ArtworkRequest) -> Bool {
        !sending && !submitting && artwork === grant
            && request.revision > sidebar.iconRevision(request.tab, role: request.role)
    }

    /// The weak native handle receives the address from the grant and request,
    /// then metadata and the immutable image in separate synchronous buffers.
    func deliverArtwork(
        _ grant: Artwork, request: ArtworkRequest, current: ArtworkReader, send: (DesktopSidebarIcon) -> Bool
    ) -> Bool {
        guard canIssue(grant, request) else { return false }
        sending = true
        defer { sending = false }
        guard let source = artworkSource(grant, current) else { retireArtwork(grant); return false }
        let delivery = sidebar.issueIcon(
            source, presentation: grant.presentation, tab: request.tab, profile: request.profile,
            revision: request.revision, role: request.role)
        return finishArtwork(grant, delivery: delivery, current: current, send: send)
    }

    private func finishArtwork(
        _ grant: Artwork, delivery: DesktopSidebarBinding.IconDelivery?, current: ArtworkReader,
        cancellable: Bool = false, send: (DesktopSidebarIcon) -> Bool
    ) -> Bool {
        if case .capacity? = delivery { return false }
        guard artwork === grant, let icon = delivery?.value, !cancellable || !Task.isCancelled,
            installingArtwork(grant, send: { send(icon) }), artworkSource(grant, current) != nil,
            !cancellable || !Task.isCancelled
        else { retireArtwork(grant); return false }
        return true
    }

    #if os(macOS)
        /// The existing storage adapter prepares legacy images off the owner loop.
        /// Never hold the window send guard across a suspension.
        @MainActor
        func deliverMacArtwork(
            _ grant: Artwork, request: ArtworkRequest, current: ArtworkReader, send: (DesktopSidebarIcon) -> Bool
        ) async -> Bool {
            guard grant.host == .mac, canIssue(grant, request) else { return false }
            let delivery = await sidebar.macIconDelivery(
                presentation: grant.presentation, tab: request.tab, profile: request.profile,
                revision: request.revision, role: request.role
            ) {
                guard !self.sending, !self.submitting,
                    self.sidebar.iconRevision(request.tab, role: request.role) <= request.revision
                else { return nil }
                self.sending = true
                defer { self.sending = false }
                return self.artworkSource(grant, current)
            }
            guard artwork === grant, sidebar.iconRevision(request.tab, role: request.role) <= request.revision else {
                return false
            }
            sending = true
            defer { sending = false }
            guard !Task.isCancelled, artworkSource(grant, current) != nil, !Task.isCancelled else {
                retireArtwork(grant); return false
            }
            return finishArtwork(grant, delivery: delivery, current: current, cancellable: true, send: send)
        }
    #endif
}

extension DesktopWindowTransfer {
    /// One source ticket per native callback turn. Copy borrowed input immediately.
    /// Finish after the host's deferred callbacks, even if append reported overflow.
    final class FindBatch {
        fileprivate let find: FindOwner
        fileprivate let revision, document, generation, query: UInt64
        private let window, space: UUID
        fileprivate var messages: [Data] = []
        fileprivate var overflow = false
        private var remaining = 1 << 20
        private var sealed = false

        fileprivate init(_ owner: FindOwner, revision: UInt64, field: Find, window: UUID, space: UUID) {
            self.window = window
            self.space = space
            find = owner
            self.revision = revision
            document = field.document
            generation = field.generation
            query = field.queryRevision
        }

        func append(_ bytes: Data) -> Bool {
            guard !sealed else { return false }
            if bytes.count > 1 << 20 {
                overflow = true
                seal()
                return false
            }
            guard let event = Event.read(bytes), event.kind == .find, event.window == window,
                event.space == space, event.revision == revision
            else { return false }
            guard messages.count < 64, bytes.count <= remaining else {
                overflow = true
                seal()
                return false
            }
            remaining -= bytes.count
            messages.append(Data(event.payload.utf8))
            return true
        }

        fileprivate func seal() {
            sealed = true
            messages.removeAll()
        }
    }

    func beginFindBatch(_ find: FindOwner, document: UInt64) -> FindBatch? {
        guard !sending, !submitting, batch == nil, let currentFind, let currentSpace, findPage != nil,
            currentFind.document == document, currentFind.queryRevision == find.revision,
            find.owns(root, generation: currentFind.generation, on: document)
        else { return nil }
        let ticket = FindBatch(find, revision: revision, field: currentFind, window: window, space: currentSpace)
        batch = ticket
        return ticket
    }

    /// Apply each effect synchronously. The renderer must accept or reject a search
    /// before the next command can decide whether to continue that request.
    /// Sample current admission on the owning loop without pumping events. A change of
    /// document during sampling must deny admission or retire the originating field.
    func drainFindBatch(
        _ ticket: FindBatch, state: DesktopSidebarState,
        current: () -> (admitted: Bool, composing: Bool), apply: (FindOwner.Effect) -> Bool
    ) {
        guard !sending, !submitting, batch === ticket, state.windowID == window, state.spaceID == currentSpace,
            let page = findPage, let toolbar
        else { return }
        sending = true
        let messages = ticket.messages
        ticket.seal()
        defer {
            batch = nil
            sending = false
        }
        let find = ticket.find
        func ownsField() -> Bool {
            ticket.revision == revision && currentFind?.queryRevision == find.revision
                && find.owns(root, generation: ticket.generation, on: ticket.document)
        }
        func retire() {
            guard ownsField() else { return }
            currentFind = nil
            findPage = nil
            for effect in find.retire() { _ = apply(effect) }
        }
        var composing = false
        func eligible(closed: Bool = false) -> Bool {
            func matches() -> Bool {
                closed ? find.dismissed(generation: ticket.generation) : ownsField()
            }
            guard matches(), toolbar.displayedPage == page, toolbar.matchesDisplayedPage(), matches() else {
                return false
            }
            let live = current()
            composing = live.composing
            return live.admitted && owner?.visiting == false && currentSpace == state.spaceID
                && sidebar.isCurrent(state) && matches()
        }
        func deliver(_ effects: [FindOwner.Effect]) -> Bool {
            let closed = currentFind == nil
            for effect in effects {
                let accepted = apply(effect)
                if !accepted, case .search(_, let request, _, _, _) = effect {
                    find.rejected(request)
                }
                if case .focusPage = effect { return false }
                guard (!closed || accepted), eligible(closed: closed) else { return false }
            }
            return !closed
        }

        guard ticket.query == find.revision, ownsField(), ticket.overflow || !messages.isEmpty else { return }
        retireFolderMenu()
        retireTabMenu()
        guard !ticket.overflow, eligible() else { return retire() }
        var pending: [FindOwner.Pending] = []
        for payload in messages {
            guard case .find(let delivery) = ingestFind(payload, findOwner: find, document: ticket.document)
            else { continue }
            switch delivery {
            case .ignored: break
            case .apply(let applied):
                guard deliver(applied) else { return retire() }
            case .deferred(let action): pending.append(action)
            }
        }
        for action in pending {
            guard deliver(find.dispatch(action, on: ticket.document, eligible: !composing)) else { return retire() }
        }
    }
}

extension DesktopWindowTransfer {
    /// Admit only the visible regular strip with host-resolved Aven catalog glyphs
    /// and at least 240 points of page width remaining. Retire on loss of focus, fit,
    /// or routing rights, including changes during a toolbar read or native send.
    final class Footer {
        let window, space: UUID
        let host: DesktopDynamicPreview.Host
        let width: Int
        let fitting: [UUID]
        let catalog: [String: String]
        private(set) var admitted = true

        init(
            window: UUID, space: UUID, host: DesktopDynamicPreview.Host, width: Int, fitting: [UUID],
            catalog: [String: String]
        ) {
            self.window = window
            self.space = space
            self.host = host
            self.width = width
            self.fitting = fitting
            self.catalog = catalog
        }

        func retire() { admitted = false }
    }

    enum FooterProposal: Equatable {
        case libraryDownloads, downloads, create, select(UUID)
    }

    private struct FooterGrant {
        let source: Footer
        let presentation: UUID
        let context: UInt64
        let encoded: Data

        init?(
            _ source: Footer, presentation: UUID, state: DesktopSidebarState, owner: DesktopWorkspace,
            headingIcon: String
        ) {
            let child = source.window == owner.primaryWindowID ? nil : source.window
            let count = source.fitting.count
            guard (1...32).contains(count), (256...480).contains(source.width) else { return nil }
            let mac = source.host == .mac
            // Match FooterView's explicit desktop button size and both native insets.
            let required = 2 * (12 + 28) + (mac ? 24 : 0) + 28 * count + (mac ? 12 : 8) * (count - 1)
            guard source.width >= required,
                source.window == state.windowID, source.space == state.spaceID, source.admitted,
                let context = owner.commandRevisions(in: child)?.context,
                let model = owner.commandSnapshot(in: child), model.sidebarVisible != false,
                model.selectedSpaceID == source.space, model.spaces.count == count,
                model.spaces.map(\.id) == source.fitting, Set(source.fitting).count == source.fitting.count
            else { return nil }
            var spaces = [[String: String]]()
            for space in model.spaces {
                let label = "Space " + space.name
                guard space.protection == nil, owner.spaceIsAccessible(space.id),
                    !space.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    label.utf8.count <= 4096,
                    !label.unicodeScalars.contains(where: {
                        $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}"
                    }),
                    let icon = source.catalog[space.symbol], DesktopWindowTransfer.catalogGlyph(icon),
                    space.id != source.space || icon == headingIcon
                else { return nil }
                spaces.append(["id": space.id.uuidString, "label": label, "icon": icon])
            }
            guard
                let encoded = try? JSONSerialization.data(withJSONObject: [
                    "style": source.host.rawValue, "width": source.width, "right": model.sidebarPosition == .right,
                    "downloadsLabel": mac ? "View Library" : "Downloads", "newTabOnly": false, "spaces": spaces,
                ]), encoded.count <= 128 * 1024
            else { return nil }
            self.source = source
            self.presentation = presentation
            self.context = context
            self.encoded = encoded
        }

        func current(_ owner: DesktopWorkspace) -> Bool {
            let child = source.window == owner.primaryWindowID ? nil : source.window
            return source.admitted && !owner.visiting && owner.spaceAuthentication == nil
                && owner.commandRevisions(in: child)?.context == context && !owner.hasPresentedQuickView(in: child)
        }

        func proposal(_ payload: String) -> FooterProposal? {
            let prefix = "1|\(source.window.uuidString)|\(source.space.uuidString)|\(presentation.uuidString)|"
            if payload == prefix + "create" { return .create }
            let mac = source.host == .mac
            if payload == prefix + (mac ? "libraryDownloads" : "downloads") {
                return mac ? .libraryDownloads : .downloads
            }
            return source.fitting.first { payload == prefix + "select|" + $0.uuidString }.map(FooterProposal.select)
        }
    }

    func resolveFooter(_ bytes: Data, state: DesktopSidebarState, current: Footer) -> FooterProposal? {
        guard !submitting, let event = currentEvent(bytes, state: state), event.kind == .footer,
            let grant = footerGrant
        else { return nil }
        footerGrant = nil
        sending = true
        defer { sending = false }
        guard current === grant.source, let owner, grant.current(owner),
            toolbar?.matchesDisplayedSelection() == true, grant.current(owner),
            sidebar.isCurrent(state, presentation: grant.presentation)
        else { return nil }
        return grant.proposal(event.payload)
    }
}

extension DesktopWindowTransfer {
    /// Start from an admitted regular page and a fitting drawer, reserving at least
    /// 240 points for the page. The mounted host checks the actual viewport.
    private func openDrawer<D: DesktopWindowDrawer>(
        _ state: DesktopSidebarState, host: DesktopArchiveSearch.Host, width: Int,
        profiles: DesktopLibraryArchive.Profiles,
        make: (DesktopWorkspace, DesktopWindowOpening) -> D?
    ) -> D? {
        guard !sending, !submitting, drawer == nil, commands == nil, batch == nil, emptyToken == nil,
            rowMenu?.editor == nil, rowMenu?.icon == nil, let owner, !owner.visiting,
            currentSpace == state.spaceID, let toolbar, let page = toolbar.displayedPage,
            sidebar.isCurrent(state)
        else { return nil }
        sending = true
        defer { sending = false }
        if let artwork { retireArtwork(artwork) }
        retireTabMenu()
        retireFolderMenu()
        footerGrant = nil
        guard toolbar.matchesDisplayedSelection(), sidebar.isCurrent(state),
            let location = DesktopWindowOpening(
                owner: owner, state: state, host: host, width: width, page: page, profiles: profiles),
            location.admitted(owner, state: state, page: toolbar.displayedPage),
            let opening = make(owner, location)
        else { return nil }
        drawer = opening
        return opening
    }

    func openArchive(_ state: DesktopSidebarState, host: DesktopArchiveSearch.Host, width: Int) -> DesktopWindowArchive?
    {
        openDrawer(state, host: host, width: width, profiles: .allEligible) {
            DesktopWindowArchive(owner: $0, location: $1)
        }
    }

    func openDownloads(
        _ state: DesktopSidebarState, host: DesktopArchiveSearch.Host, width: Int,
        filter: DownloadFilter = DownloadFilter()
    ) -> DesktopWindowDownloads? {
        openDrawer(state, host: host, width: width, profiles: .selected) {
            DesktopWindowDownloads(owner: $0, location: $1, filter: filter)
        }
    }

    private func checkDrawer(_ current: any DesktopWindowDrawer, state: DesktopSidebarState) -> Bool {
        guard let owner, let toolbar, current.admitted(owner, state: state, page: toolbar.displayedPage),
            toolbar.matchesDisplayedSelection(), sidebar.isCurrent(state),
            current.admitted(owner, state: state, page: toolbar.displayedPage)
        else {
            current.retire()
            return false
        }
        return true
    }

    /// Synchronous input only. Do not enqueue the draft with window events.
    func editDrawer(
        _ current: any DesktopWindowDrawer, state: DesktopSidebarState, revision: UInt64,
        opening: UUID, action: DesktopArchiveSearch.Action
    ) -> Bool {
        guard !sending, !submitting, current === drawer, current.opening == opening, self.revision == revision
        else { return false }
        sending = true
        defer { sending = false }
        return checkDrawer(current, state: state) && current.commit(action, revision: revision)
    }

    func resolveDrawer<D: DesktopWindowDrawer>(_ bytes: Data, state: DesktopSidebarState, current: D) -> D.Proposal? {
        guard !submitting, current === drawer, let event = currentEvent(bytes, state: state),
            event.kind == .archive || event.kind == .downloads
        else { return nil }
        sending = true
        defer { sending = false }
        guard checkDrawer(current, state: state) else { return nil }
        return current.resolve(event.payload, revision: revision)
    }
}
