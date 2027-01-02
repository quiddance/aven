import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private typealias Find = DesktopWindowTransfer.FindOwner
private let query = "東京 / café"

// Exchange only synthetic window frames. The owner never sees a real browser or renderer.
private func send(_ data: Data) -> Bool {
    do {
        var line = data
        line.append(10)
        try FileHandle.standardOutput.write(contentsOf: line)
        return readLine() == "ready"
    } catch {
        return false
    }
}

private func journey(_ platform: Find.Session.Host) throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let path = directory.appendingPathComponent("workspace.json")
    let workspace = Workspace()
    let original = try JSONEncoder().encode(workspace)
    try original.write(to: path, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: path.path)
    let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
    let root = DesktopWindowTransfer(owner: owner, window: state.windowID)
    let find = Find(host: platform)
    try FileHandle.standardOutput.write(contentsOf: Data((state.windowID.uuidString + "\n").utf8))

    func show(_ page: UInt64, opening: Bool = false) -> Bool {
        var label = ""
        if let matches = find.session.matches, let total = matches.total, let ordinal = matches.ordinal {
            label = "\(ordinal) of \(total)"
        }
        let enabled = !find.session.query.isEmpty
        let snapshot = DesktopWindowTransfer.Find(
            document: page, generation: page, queryRevision: opening ? 1 : find.revision,
            count: label, spokenCount: label, previous: enabled, next: enabled, close: true,
            replacement: opening ? find.session.query : nil)
        return root.present(state, find: snapshot, bar: nil, send: send)
    }

    func resolve(_ event: String, on page: UInt64) -> Find.Delivery? {
        guard case .find(let result) = root.resolve(Data(event.utf8), state: state, findOwner: find, document: page)
        else { return nil }
        return result
    }

    guard show(1, opening: true),
        let opening = find.bind(root.root, generation: 1, revision: 1, on: 1),
        opening.count == 2, case .stop(1) = opening[0], case .focusField = opening[1],
        let edit = readLine(), resolve(edit, on: 2) == nil,
        case .apply(let effects) = resolve(edit, on: 1), effects.count == 1,
        case .search(1, let first, query, true, false) = effects[0],
        resolve(edit, on: 1) == nil,
        find.receive(first, on: 1, total: 3, ordinal: 1, final: true)
    else { return false }

    var previous = first
    for forward in [true, false, true, false] {
        guard show(1), let action = readLine(), case .deferred(let pending) = resolve(action, on: 1)
        else { return false }
        let result = find.dispatch(pending, on: 1, eligible: true)
        guard result.count == 1, case .search(1, let request, query, forward, true) = result[0],
            find.dispatch(pending, on: 1, eligible: true).isEmpty,
            !find.receive(previous, on: 1, total: 500, ordinal: 99, final: true),
            find.receive(request, on: 1, total: -1, ordinal: forward ? 2 : 1, final: true)
        else { return false }
        previous = request
    }

    let command = workspace.commandIntent(.find, context: .init(selectedTab: nil, findOpen: true), isPrivate: false)
    func refocus(composing: Bool) -> [Find.Effect]? {
        find.perform(
            command, from: root.root, generation: 1, revision: find.revision, on: 1,
            admitted: true, composing: composing)
    }
    guard let field = find.session.presentation, refocus(composing: true) == nil,
        let refresh = refocus(composing: false), case .focusField(let focused) = refresh.last,
        focused === field
    else { return false }
    switch platform {
    case .macOS:
        guard refresh.count == 2, case .search(1, let restarted, query, true, false) = refresh[0],
            !find.receive(previous, on: 1, total: 2, ordinal: 2, final: true),
            find.receive(restarted, on: 1, total: 3, ordinal: 1, final: true)
        else { return false }
        previous = restarted
    case .windows:
        guard refresh.count == 1, find.session.matches?.total == 3, find.session.matches?.ordinal == 1
        else { return false }
    }

    guard show(1), let stale = readLine(), case .deferred(let pending) = resolve(stale, on: 1),
        case .stop(1) = find.retire().first, root.present(state, find: nil, bar: nil, send: send),
        show(2, opening: true), let rebound = find.bind(root.root, generation: 2, revision: 1, on: 2),
        rebound.count == 2, case .search(2, let request, query, true, false) = rebound[0],
        case .focusField = rebound[1], resolve(stale, on: 2) == nil,
        find.dispatch(pending, on: 2, eligible: true).isEmpty,
        !find.receive(previous, on: 2, total: 3, ordinal: 2, final: true),
        !find.receive(request, on: 1, total: 3, ordinal: 1, final: true),
        find.receive(request, on: 2, total: 0, ordinal: 0, final: true), show(2),
        let close = readLine(), case .apply(let dismissal) = resolve(close, on: 2),
        dismissal.count == 2, case .stop(2) = dismissal[0], case .focusPage(2) = dismissal[1],
        resolve(close, on: 2) == nil, !find.receive(request, on: 2, total: 1, ordinal: 1, final: true),
        root.clear(send: send)
    else { return false }
    return try Data(contentsOf: path) == original
}

// Keep the editor and command opening alive while both toolbar slots change.
private func combinedWindow() throws -> Bool {
    let fixture = try ToolbarFixture()
    guard let space = fixture.owner.snapshot?.selectedSpaceID,
        let bar = DesktopCommandBar(workspace: fixture.owner, editCurrent: false, addingSplit: false),
        bar.enableNewDocument()
    else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: space)
    let root = DesktopWindowTransfer(owner: fixture.owner, window: fixture.window) { fixture.selection }
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    var previous: Data?
    for index in 0..<5 {
        let expected = fixture.prepare(index)
        let snapshot = DesktopWindowTransfer.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1 of 2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: index == 0 ? query : nil)
        guard root.present(state, find: snapshot, bar: bar, send: send), let line = readLine() else { return false }
        if let previous, root.resolve(previous, state: state) != nil { return false }
        let current = Data(line.utf8)
        guard case .toolbar(let target) = root.resolve(current, state: state), target == expected,
            root.resolve(current, state: state) == nil
        else { return false }
        previous = current
    }
    guard let line = readLine(), case .command(.newDocument) = root.resolve(Data(line.utf8), state: state),
        let target = root.pageFocusTarget(state),
        root.present(state, find: nil, bar: nil, focusPage: target, send: send),
        root.present(state, find: nil, bar: nil, send: send),
        root.clear(send: send), let previous, root.resolve(previous, state: state) == nil
    else { return false }
    return true
}

// Reuse the bar but retire its opening. The peer sends actual scrim events, never row actions.
private func dismissTwice() throws -> Bool {
    let fixture = try ToolbarFixture()
    guard let space = fixture.owner.snapshot?.selectedSpaceID,
        let bar = DesktopCommandBar(workspace: fixture.owner, editCurrent: false, addingSplit: false),
        bar.enableNewDocument()
    else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: space)
    let root = DesktopWindowTransfer(owner: fixture.owner, window: fixture.window) { fixture.selection }
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    var previous: Data?
    for index in 0..<2 {
        _ = fixture.prepare(index)
        guard root.present(state, find: nil, bar: bar, send: send),
            root.present(state, find: nil, bar: bar, send: send),
            let line = readLine()
        else { return false }
        if let previous, root.consumeDismissal(previous, state: state, bar: bar) { return false }
        let event = Data(line.utf8)
        guard root.resolve(event, state: state) == nil,
            root.consumeDismissal(event, state: state, bar: bar),
            !root.consumeDismissal(event, state: state, bar: bar),
            root.present(state, find: nil, bar: nil, send: send)
        else { return false }
        previous = event
    }
    return root.clear(send: send)
}

// Both peers know the disposable drafts. Pass only event identity back to the owner.
private func editThenDismiss() throws -> Bool {
    let fixture = try ToolbarFixture()
    guard let space = fixture.owner.snapshot?.selectedSpaceID,
        let bar = DesktopCommandBar(workspace: fixture.owner, editCurrent: false, addingSplit: false),
        bar.enableNewDocument()
    else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: space)
    let root = DesktopWindowTransfer(owner: fixture.owner, window: fixture.window) { fixture.selection }
    let editorID = UUID()
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    for (index, text) in ["café", "café 東京"].enumerated() {
        let generation = UInt64(index + 1)
        guard root.present(state, find: nil, bar: bar, commandEditor: editorID, send: send),
            let line = readLine(), let first = line.split(separator: "|").first,
            let session = UUID(uuidString: String(first)),
            line == "\(session.uuidString)|1|\(root.revision)|\(generation)|\(generation)"
        else { return false }
        let edit = DesktopWindowTransfer.CommandEdit(
            root: root.root, window: state.windowID, space: state.spaceID, session: session,
            editorID: editorID, rootRevision: root.revision, revision: generation, generation: generation)
        func commit() -> Bool {
            root.commitEdit(edit, draft: text, state: state, bar: bar) {
                (
                    editorID,
                    .init(
                        generation: generation, draft: text, focused: true, composing: false, completionPending: false)
                )
            }
        }
        guard commit(), !commit() else { return false }
    }
    guard let line = readLine() else { return false }
    let event = Data(line.utf8)
    return root.consumeDismissal(event, state: state, bar: bar)
        && !root.consumeDismissal(event, state: state, bar: bar)
        && root.present(state, find: nil, bar: nil, send: send)
        && root.clear(send: send)
}

// Refresh only the pinned section while a regular page and Find remain mounted.
private func toggleHeading() throws -> Bool {
    let fixture = try ToolbarFixture()
    guard let url = URL(string: "https://example.test/pin") else { return false }
    var folder = AvenFolder(name: "Notes")
    folder.collapsed = true
    var pin = AvenTab(url: url, title: "Pinned", pinned: true)
    pin.folderID = folder.id
    try fixture.owner.mutate {
        $0.spaces[0].folders = [folder]
        $0.spaces[0].tabs.insert(pin, at: 0)
    }
    guard let model = fixture.owner.snapshot,
        let space = model.spaces.first(where: { $0.id == model.selectedSpaceID })
    else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: space.id)
    let root = DesktopWindowTransfer(owner: fixture.owner, window: fixture.window) { fixture.selection }
    try FileHandle.standardOutput.write(contentsOf: Data("\(fixture.window.uuidString)\n\(space.name)\n".utf8))

    func show(heading: Bool, opening: Bool = false) -> Bool {
        let find = DesktopWindowTransfer.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1 of 2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: opening ? query : nil)
        return root.present(state, find: find, bar: nil, headingIcon: heading ? "\u{F04D}" : nil, send: send)
    }

    var previous: Data?
    for collapsed in [false, true] {
        guard show(heading: true, opening: previous == nil), let line = readLine() else { return false }
        if let previous, root.resolve(previous, state: state) != nil { return false }
        let event = Data(line.utf8)
        guard case .sidebar(.workspace(.togglePins, space.id)) = root.resolve(event, state: state),
            root.resolve(event, state: state) == nil
        else { return false }
        try fixture.owner.regularSidebarAction(in: nil, expectedSpace: space.id, kind: 0, item: nil, anchor: nil)
        guard fixture.owner.sidebarSnapshot(in: fixture.window, state: state)?.pinsCollapsed == !collapsed
        else { return false }
        previous = event
    }
    guard show(heading: false), let previous, root.resolve(previous, state: state) == nil else { return false }
    return root.clear(send: send)
}

// A click must enter New Tab, even though the toolbar also exposes Open Location.
private func emptyBrowser(_ platform: Find.Session.Host) throws -> Bool {
    let fixture = try ToolbarFixture.empty()
    guard let space = fixture.owner.snapshot?.selectedSpaceID else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: space)
    let root = DesktopWindowTransfer(owner: fixture.owner, window: fixture.window) { fixture.selection }
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    let title = platform == .macOS ? "Search or enter a URL (⌘T)" : "Search or enter a URL"
    var last: Data?
    for width in [640, 260, 140] {
        guard root.present(state, find: nil, bar: nil, emptySearch: .init(title: title, width: width), send: send),
            let line = readLine()
        else { return false }
        if let last, root.resolve(last, state: state) != nil { return false }
        let event = Data(line.utf8)
        guard case .sidebar(.command(let action)) = root.resolve(event, state: state), action == .newTab,
            root.resolve(event, state: state) == nil,
            let model = fixture.owner.snapshot,
            case .openCommandBar(let edit, let split) = model.commandIntent(
                action, context: .init(selectedTab: nil), isPrivate: false),
            !edit, !split,
            let bar = DesktopCommandBar(workspace: fixture.owner, editCurrent: edit, addingSplit: split),
            root.present(state, find: nil, bar: bar, send: send),
            let dismissal = readLine(), root.consumeDismissal(Data(dismissal.utf8), state: state, bar: bar),
            !root.consumeDismissal(Data(dismissal.utf8), state: state, bar: bar)
        else { return false }
        last = event
    }
    return root.present(state, find: nil, bar: nil, send: send) && root.clear(send: send)
}

private func renameInWindow(
    _ root: DesktopWindowTransfer, _ state: DesktopSidebarState, windows: Bool, tab: UUID,
    sample: () -> DesktopWindowTransfer.TabMenu?
) -> Bool {
    defer { root.retireTabMenu() }
    let menu = root.revision
    guard root.presentRename(state, rootRevision: menu, current: sample(), send: send),
        root.revision == menu + 1, let edit = readLine()
    else { return false }
    let parts = edit.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
    guard parts.count == 4, let window = UInt64(parts[0]), window == root.revision,
        let session = UUID(uuidString: String(parts[1])), let revision = UInt64(parts[2]), revision == 1,
        root.editRename(
            rootRevision: window, session: session, revision: revision, draft: String(parts[3]),
            state: state, current: sample()), let reply = readLine()
    else { return false }
    let first = Data(reply.utf8)
    let save = DesktopTabRename.Effect.save(space: state.spaceID, tab: tab, name: "Reading 東京")
    guard root.resolveRename(first, state: state, current: sample()) == save,
        root.resolveRename(first, state: state, current: sample()) == nil
    else { return false }
    if windows {
        guard root.presentRename(state, rootRevision: window, failed: true, current: sample(), send: send),
            root.revision == window + 1, root.resolveRename(first, state: state, current: sample()) == nil,
            let retry = readLine(), root.resolveRename(Data(retry.utf8), state: state, current: sample()) == save
        else { return false }
    }
    return true
}

private struct IconDraft: Decodable {
    let root, revision: UInt64
    let session: UUID
    let preset: Int
    let emoji: String
}

private func iconInWindow(
    _ root: DesktopWindowTransfer, _ state: DesktopSidebarState, windows: Bool, tab: UUID,
    sample: () -> DesktopWindowTransfer.TabMenu?
) -> Bool {
    defer { root.retireTabMenu() }
    func receive(_ validate: DesktopWindowTransfer.IconValidator) -> String? {
        while let line = readLine() {
            guard let draft = try? JSONDecoder().decode(IconDraft.self, from: Data(line.utf8)) else { return line }
            guard draft.root == root.revision else { return nil }
            let ticket = validate(draft.root, draft.session, draft.revision, draft.preset, draft.emoji)
            do {
                try FileHandle.standardOutput.write(contentsOf: Data("\(ticket ?? 0)\n".utf8))
            } catch { return nil }
        }
        return nil
    }
    func exchange(failed: Bool) -> Data? {
        let previous = root.revision
        guard
            root.presentTabIcon(
                state, rootRevision: previous, failed: failed, current: sample(),
                send: { frame, validate in
                    do {
                        try FileHandle.standardOutput.write(contentsOf: frame + Data([10]))
                    } catch { return false }
                    return receive(validate) == "ready"
                }), root.revision == previous + 1
        else { return nil }
        return receive { window, session, revision, preset, emoji in
            root.validateTabIcon(
                rootRevision: window, session: session, revision: revision, preset: preset,
                emoji: emoji, state: state, current: sample())
        }.map { Data($0.utf8) }
    }
    let saved = DesktopTabIcon.Effect.save(
        space: state.spaceID, tab: tab, icon: windows ? SpaceSymbols.presets[1].symbol : "🏠")
    guard let first = exchange(failed: false),
        root.resolveTabIcon(first, state: state, current: sample()) == saved,
        root.resolveTabIcon(first, state: state, current: sample()) == nil
    else { return false }
    if windows {
        guard let retry = exchange(failed: true),
            root.resolveTabIcon(first, state: state, current: sample()) == nil,
            root.resolveTabIcon(retry, state: state, current: sample()) == .cancel,
            root.resolveTabIcon(retry, state: state, current: sample()) == nil
        else { return false }
    }
    return true
}

private func rowMenu(windows: Bool) throws -> Bool {
    let fixture = try ToolbarFixture()
    let owner = fixture.owner
    let store = UUID()
    guard let url = URL(string: "https://background.invalid/?utm_source=test&q=keep#part"),
        let first = owner.snapshot?.spaces.first
    else { return false }
    guard let profile = owner.snapshot?.profiles.first, owner.snapshot?.profiles.count == 1 else { return false }
    let second = AvenProfile(name: profile.name)
    let parent = AvenFolder(name: "Reading")
    var child = AvenFolder(name: parent.name)
    child.parentID = parent.id
    let tab = AvenTab(url: url, title: "Background")
    let other = AvenSpace(name: first.name, profileID: first.profileID)
    try owner.mutate {
        $0.profiles.append(second)
        $0.spaces[0].folders = [parent, child]
        $0.spaces[0].tabs.append(tab)
        $0.spaces.append(other)
    }
    let revision = owner.revision
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: first.id)
    let root = DesktopWindowTransfer(owner: owner, window: fixture.window) { fixture.selection }
    func sample() -> DesktopWindowTransfer.TabMenu? {
        guard let model = owner.commandSnapshot(in: nil) else { return nil }
        return .init(
            window: fixture.window, space: first.id, tab: tab.id, admitted: true,
            availability: windows
                ? .windows
                : .macOS(
                    source: store, revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id))),
            host: windows
                ? .windows(
                    row: 31, duplicate: true, window: 9, split: 23,
                    placement: .init(pin: 24, essential: 25, folders: [parent.id: 26, child.id: 27]),
                    copyLink: .init(tab: tab.id, address: url, generation: 1), editing: .init(actions: 51, rename: 52))
                : .macOS(
                    showWindow: true, split: true, pin: true, folders: true,
                    copyLink: .init(tab: tab.id, address: url, generation: 1), editing: true))
    }
    var effects: [DesktopTabMenu.Effect] = [
        .split(space: first.id, tab: tab.id),
        .duplicate(space: first.id, tab: tab.id), .window(space: first.id, tab: tab.id),
        .website(.choose(space: first.id, tab: tab.id, host: "background.invalid", expected: nil, profile: profile.id)),
        .website(.choose(space: first.id, tab: tab.id, host: "background.invalid", expected: nil, profile: second.id)),
        .move(.move(space: first.id, tab: tab.id, destination: other.id)),
        .move(.newSpace(space: first.id, tab: tab.id)),
        .pin(space: first.id, tab: tab.id),
        .folder(space: first.id, tab: tab.id, folder: parent.id),
        .folder(space: first.id, tab: tab.id, folder: child.id),
    ]
    if windows {
        effects.append(.essential(space: first.id, tab: tab.id))
        effects.append(.copy(space: first.id, tab: tab.id, text: url.absoluteString, confirmation: nil))
    } else {
        effects.append(
            .copy(
                space: first.id, tab: tab.id, text: "https://background.invalid/?q=keep#part",
                confirmation: "Clean link copied"))
        effects.append(.copy(space: first.id, tab: tab.id, text: url.absoluteString, confirmation: "Exact URL copied"))
    }
    effects.append(.icon(space: first.id, tab: tab.id))
    effects.append(.rename(space: first.id, tab: tab.id))
    effects.append(.mute(space: first.id, tab: tab.id, muted: true))
    try FileHandle.standardOutput.write(contentsOf: Data("\(fixture.window.uuidString)\n\(first.name)\n".utf8))
    for (index, effect) in effects.enumerated() {
        let find = DesktopWindowTransfer.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1 of 2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: index == 0 ? query : nil)
        guard let live = sample(),
            root.present(state, find: find, bar: nil, headingIcon: "\u{F04D}", tabMenu: live, send: send),
            let reply = readLine()
        else { return false }
        let event = Data(reply.utf8)
        guard root.resolveTabMenu(event, state: state, current: sample()) == effect,
            root.resolveTabMenu(event, state: state, current: sample()) == nil, owner.revision == revision,
            owner.commandSnapshot(in: nil)?.websiteProfiles?["background.invalid"] == nil,
            owner.commandSnapshot(in: nil)?.spaces.first?.selectedTabID == first.selectedTabID
        else { return false }
        if case .icon = effect {
            guard iconInWindow(root, state, windows: windows, tab: tab.id, sample: sample),
                owner.revision == revision, let space = owner.commandSnapshot(in: nil)?.spaces.first,
                space.selectedTabID == first.selectedTabID,
                space.tabs.first(where: { $0.id == tab.id })?.icon == nil
            else { return false }
        }
        if case .rename = effect {
            guard renameInWindow(root, state, windows: windows, tab: tab.id, sample: sample),
                owner.revision == revision, let space = owner.commandSnapshot(in: nil)?.spaces.first,
                space.selectedTabID == first.selectedTabID,
                space.tabs.first(where: { $0.id == tab.id })?.title == "Background"
            else { return false }
        }
    }
    return root.clear(send: send)
}

private func sidebarDetails(_ host: DesktopDynamicPreview.Host, folderMenu: Bool = false, artwork: Bool = false) throws
    -> Bool
{
    let fixture = try ToolbarFixture()
    guard let inbox = URL(string: "https://mail.google.com/mail/u/0/") else { return false }
    var mail = AvenTab(url: inbox, title: "Mail", pinned: true)
    mail.essential = true
    guard let pinURL = URL(string: "https://example.test/pin") else { return false }
    let pin = AvenTab(url: pinURL, title: "Pinned", pinned: true)
    if artwork {
        // The same synthetic one-pixel PNG as the standalone sidebar exchange.
        mail.faviconData = Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPQzH35HwAEwQJ/2rGPqAAAAABJRU5ErkJggg==")
        guard mail.faviconData != nil else { return false }
    }
    let parent = AvenFolder(name: "Parent")
    var source = AvenFolder(name: "Source")
    source.parentID = parent.id
    let destination = AvenFolder(name: "Same")
    let owner = fixture.owner
    try owner.mutate {
        if artwork {
            $0.spaces[0].tabs[0].title = "Regular"
            $0.spaces[0].tabs.insert(pin, at: 0)
        }
        $0.spaces[0].tabs.insert(mail, at: 0)
        $0.spaces[0].dynamicEssentials?.badges = true
        if folderMenu {
            $0.spaces[0].folders = [parent, source, AvenFolder(name: "Same"), destination]
            $0.spaces[0].nestedOrder = [.folder(source.id)]
        }
    }
    // Complete one synthetic cache read locally. No service or renderer is connected.
    let api = owner.integrations
    _ = try api.perform(["op": "retry", "id": mail.id.uuidString], owner: owner)
    let job = try api.perform(["op": "poll"], owner: owner)
    guard let ticket = job.id("ticket") else { return false }
    let items = ["a", "b"].map {
        ["title": "Synthetic report", "detail": "Private", "url": inbox.absoluteString + "#inbox/" + $0]
    }
    let snapshot: IntegrationData = [
        "url": job.string("url"), "title": "Inbox", "signedOut": false, "items": items,
    ]
    _ = try api.perform(["op": "result", "ticket": ticket.uuidString, "snapshot": snapshot], owner: owner)
    guard let model = owner.commandSnapshot(in: nil) else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: model.selectedSpaceID)
    let root = DesktopWindowTransfer(owner: owner, window: fixture.window) { fixture.selection }
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    let reader: DesktopWindowTransfer.FolderMenuReader = { token in
        .init(
            window: state.windowID, space: state.spaceID, presentation: token, folder: source.id,
            host: host, ticket: 1, admitted: true, isPrivate: false, editing: false, sharing: false)
    }
    guard let regular = model.spaces[0].selectedTabID else { return false }
    let artSource = DesktopDynamicPreview.Source(state: state, admitted: true, host: host)
    var prior: DesktopWindowTransfer.Artwork?
    var withdrawn: UUID?
    for index in 0..<((folderMenu || artwork) ? 2 : 3) {
        let find = DesktopWindowTransfer.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1 of 2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: index == 0 ? query : nil)
        var details = DesktopWindowTransfer.SidebarDetails(
            window: state.windowID, space: state.spaceID, host: host,
            macShortcut: { token, revision in
                .init(
                    presentation: token, revision: revision, workspace: model, legacyPosition: { _ in nil },
                    available: { _ in true }
                ) {
                    $0 == ShortcutBinding("t", modifiers: ShortcutBinding.command) ? "⌘T" : ""
                }
            }, admitted: { folderMenu || artwork || index != 1 })
        if artwork {
            details.revokeArtwork = { _, token in withdrawn = token }
        }
        guard
            root.present(
                state, find: find, bar: nil, headingIcon: "\u{F04D}",
                folderMenu: folderMenu && index == 1 ? reader : nil, sidebarDetails: details, send: send)
        else { return false }
        if artwork {
            guard let grant = root.artwork else { return false }
            let profile = model.spaces[0].profileID
            let requests: [DesktopWindowTransfer.ArtworkRequest] = [
                .init(tab: mail.id, profile: profile, role: nil, revision: 1),
                .init(tab: pin.id, profile: profile, role: .pin, revision: 1),
                .init(tab: regular, profile: profile, role: .regular, revision: 1),
            ]
            if let prior {
                guard withdrawn == prior.presentation, grant !== prior,
                    !root.deliverArtwork(prior, request: requests[0], current: { artSource }, send: { _ in true })
                else { return false }
            } else {
                prior = grant
                for request in requests {
                    guard
                        root.deliverArtwork(
                            grant, request: request, current: { artSource },
                            send: { icon in
                                guard let bytes = try? JSONEncoder().encode(Array(icon.image)) else { return false }
                                var lines = icon.metadata
                                lines.append(10)
                                lines.append(bytes)
                                lines.append(10)
                                return (try? FileHandle.standardOutput.write(contentsOf: lines)) != nil
                            })
                    else { return false }
                }
            }
        }
    }
    guard let line = readLine() else { return false }
    let event = Data(line.utf8)
    if folderMenu {
        let expected = DesktopFolderMenu.Proposal(
            window: state.windowID, space: state.spaceID, folder: source.id, action: .move(under: destination.id))
        guard root.resolveFolderMenu(event, state: state, current: reader) == expected,
            root.resolveFolderMenu(event, state: state, current: reader) == nil
        else { return false }
    } else if artwork {
        guard case .sidebar(.workspace(.selectTab, regular)) = root.resolve(event, state: state),
            root.artwork == nil
        else { return false }
    } else {
        guard case .sidebar(.command(.newTab)) = root.resolve(event, state: state) else { return false }
    }
    return owner.commandSnapshot(in: nil) == model && root.clear(send: send)
}

private func batchFind(_ host: Find.Session.Host) throws -> Bool {
    let fixture = try ToolbarFixture()
    guard let space = fixture.owner.snapshot?.selectedSpaceID else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: space)
    let root = DesktopWindowTransfer(owner: fixture.owner, window: fixture.window) { fixture.selection }
    let find = Find(host: host)
    guard find.bind(root.root, generation: 1, revision: 1, on: 1) != nil,
        find.replace("seed", revision: 2, from: root.root, generation: 1, on: 1) != nil
    else { return false }
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    for step in 0..<3 {
        let field = DesktopWindowTransfer.Find(
            document: 1, generation: 1, queryRevision: find.revision, count: "", spokenCount: "",
            previous: true, next: true, close: true, replacement: step == 0 ? find.session.query : nil)
        guard root.present(state, find: field, bar: nil, send: send),
            let batch = root.beginFindBatch(find, document: 1), readLine() == "2"
        else { return false }
        for _ in 0..<2 {
            guard let line = readLine(), batch.append(Data(line.utf8)) else { return false }
        }
        var effects: [Find.Effect] = []
        root.drainFindBatch(batch, state: state, current: { (true, false) }) { effect in
            effects.append(effect)
            return true
        }
        switch step {
        case 0:
            guard find.revision == 3, effects.count == 2, case .search(1, _, "東京", true, false) = effects[0],
                case .search(1, _, "東京", true, true) = effects[1]
            else { return false }
        case 1:
            guard find.revision == 4, effects.count == 1, case .search(1, _, "café", true, false) = effects[0]
            else { return false }
        default:
            guard effects.count == 2, case .stop(1) = effects[0], case .focusPage(1) = effects[1] else { return false }
        }
    }
    return root.clear(send: send)
}

private func footer(_ host: DesktopDynamicPreview.Host) throws -> Bool {
    let fixture = try ToolbarFixture()
    let owner = fixture.owner
    try owner.mutate {
        $0.spaces[0].name = "Work"
        $0.spaces[0].symbol = "briefcase.fill"
        let home = AvenSpace(name: "Home", symbol: "house.fill", profileID: $0.spaces[0].profileID)
        $0.spaces.append(home)
    }
    guard let model = owner.commandSnapshot(in: nil), model.spaces.count == 2 else { return false }
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: model.selectedSpaceID)
    let root = DesktopWindowTransfer(owner: owner, window: fixture.window) { fixture.selection }
    let footer = DesktopWindowTransfer.Footer(
        window: fixture.window, space: state.spaceID, host: host, width: 320,
        fitting: model.spaces.map(\.id), catalog: ["briefcase.fill": "\u{F04D}", "house.fill": "\u{F10A}"])
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    let expected: [DesktopWindowTransfer.FooterProposal] = [
        host == .mac ? .libraryDownloads : .downloads, .select(model.spaces[1].id), .create,
    ]
    for (index, proposal) in expected.enumerated() {
        let find = DesktopWindowTransfer.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1 of 2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: index == 0 ? query : nil)
        guard root.present(state, find: find, bar: nil, headingIcon: "\u{F04D}", footer: footer, send: send),
            let line = readLine(), root.resolveFooter(Data(line.utf8), state: state, current: footer) == proposal,
            root.resolveFooter(Data(line.utf8), state: state, current: footer) == nil,
            owner.commandSnapshot(in: nil) == model
        else { return false }
    }
    return root.clear(send: send)
}

private func libraryDrawer(_ host: DesktopArchiveSearch.Host, downloads: Bool) throws -> Bool {
    let fixture = try ToolbarFixture()
    let owner = fixture.owner
    guard let url = URL(string: "https://archive.invalid/hidden-path"),
        let space = owner.snapshot?.spaces.first
    else { return false }
    let record = ArchivedTab(tab: AvenTab(url: url, title: "東京"), spaceID: space.id, profileID: space.profileID)
    try owner.mutate {
        if downloads {
            $0.profiles[0].name = "Work"
        } else {
            $0.archivedTabs = [record]
        }
    }
    var transfer = DownloadRecord(
        id: "private-transfer", profile: space.profileID, name: "Example.txt", path: "/hidden-path/Example.txt",
        source: "https://example.invalid/hidden-path", mime: "", state: .running,
        started: Date(timeIntervalSince1970: 1_700_000_000))
    transfer.received = 25
    transfer.total = 100
    let item = DesktopDownloadRows.Item(
        record: transfer, generation: UUID(), fileType: "Document", windowsPercent: 25, externallyRemoved: false,
        capabilities: .init(filePresent: false, verifiedPreview: false, copyFile: false, windowsMask: 4))
    let initial = owner.revision
    let state = DesktopSidebarState(windowID: fixture.window, spaceID: space.id)
    let root = DesktopWindowTransfer(owner: owner, window: fixture.window) { fixture.selection }
    try FileHandle.standardOutput.write(contentsOf: Data((fixture.window.uuidString + "\n").utf8))
    func show(_ drawer: (any DesktopWindowDrawer)?) -> Bool {
        let library = drawer as? DesktopWindowDownloads
        if let library {
            guard let request = library.request,
                library.supply(request.value.query.isEmpty ? [item] : [], for: request)
            else { return false }
        }
        let find = DesktopWindowTransfer.Find(
            document: 1, generation: 1, queryRevision: 1, count: "1 of 2", spokenCount: "1 of 2",
            previous: true, next: true, close: true, replacement: root.revision == 0 ? query : nil)
        return root.present(
            state, find: find, bar: nil, headingIcon: drawer == nil ? "\u{F04D}" : nil,
            archive: drawer as? DesktopWindowArchive, downloads: library
        ) { frame in
            !frame.contains(10) && frame.range(of: Data("hidden-path".utf8)) == nil
                && frame.range(of: Data("absent".utf8)) == nil
                && frame.range(of: Data("private-transfer".utf8)) == nil && send(frame)
        }
    }
    guard show(nil) else { return false }
    let drawer: any DesktopWindowDrawer
    if downloads {
        var filter = DownloadFilter()
        filter.state = .running
        guard let library = root.openDownloads(state, host: host, width: 420, filter: filter) else { return false }
        drawer = library
    } else {
        guard let archive = root.openArchive(state, host: host, width: 420) else { return false }
        drawer = archive
    }
    for generation in UInt64(1)...2 {
        let clear = generation == 2
        let kind = clear ? "clear" : "edit"
        guard show(drawer), readLine() == "\(root.revision)|\(drawer.opening)|\(generation)|\(kind)" else {
            return false
        }
        // Fixed local drafts on both sides. No editor text is transferred.
        let text = clear ? "" : "absent"
        drawer.live.focused = !clear
        if !clear {
            drawer.live.text = text
            drawer.live.generation = generation
        }
        let action = DesktopArchiveSearch.Action(
            editor: drawer.editor, generation: generation, text: text, clear: clear)
        guard root.editDrawer(drawer, state: state, revision: root.revision, opening: drawer.opening, action: action)
        else { return false }
        try FileHandle.standardOutput.write(contentsOf: Data("accepted\n".utf8))
        guard readLine() == "applied" else { return false }
        drawer.live.text = text
        drawer.live.generation = generation
    }
    func receive<D: DesktopWindowDrawer>(_ current: D) -> D.Proposal? {
        guard show(current), let line = readLine(),
            let proposal = root.resolveDrawer(Data(line.utf8), state: state, current: current),
            root.resolveDrawer(Data(line.utf8), state: state, current: current) == nil
        else { return nil }
        return proposal
    }
    if let library = drawer as? DesktopWindowDownloads {
        let expected = DesktopDownloadRows.Target(
            scope: library.location.scope, record: transfer.id, generation: item.generation, action: .pause, menu: true)
        guard let request = library.request, request.value.state == .running,
            case .filter(let reset) = receive(library), reset.scope == expected.scope,
            reset.revision == request.revision,
            reset.value == DownloadFilter(), library.request?.value == reset.value,
            case .row(let target) = receive(library), target == expected,
            case .back = receive(library)
        else { return false }
    } else if let archive = drawer as? DesktopWindowArchive {
        let expected = DesktopLibraryArchive.Restore(
            window: fixture.window, profile: record.profileID, record: record.id)
        guard receive(archive) == .restore(expected), receive(archive) == .back else { return false }
    } else {
        return false
    }
    return show(nil) && root.clear(send: send) && owner.revision == initial
}

private func checkWindows() throws -> Bool {
    try journey(.macOS) && journey(.windows) && combinedWindow() && combinedWindow()
        && toggleHeading() && toggleHeading() && rowMenu(windows: false) && rowMenu(windows: true)
        && emptyBrowser(.macOS) && emptyBrowser(.windows)
        && dismissTwice() && dismissTwice() && editThenDismiss() && editThenDismiss()
        && sidebarDetails(.mac) && sidebarDetails(.windows)
        && sidebarDetails(.mac, folderMenu: true) && sidebarDetails(.windows, folderMenu: true)
        && sidebarDetails(.mac, artwork: true) && sidebarDetails(.windows, artwork: true)
        && batchFind(.macOS) && batchFind(.windows)
        && footer(.mac) && footer(.windows)
        && libraryDrawer(.mac, downloads: false) && libraryDrawer(.windows, downloads: false)
        && libraryDrawer(.mac, downloads: true) && libraryDrawer(.windows, downloads: true)
}

exit((try? checkWindows()) == true ? 0 : 1)
