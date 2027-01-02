import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private func send(_ line: Data) throws {
    var bytes = line
    bytes.append(10)
    try FileHandle.standardOutput.write(contentsOf: bytes)
}

private func checkRename(
    _ menu: DesktopTabMenu, _ source: DesktopTabMenu.Source,
    windows: Bool, tab: UUID, space: UUID, admitted: () -> Bool
) throws -> Bool {
    var current = source
    guard admitted(), let editor = menu.takeRename(current), menu.takeRename(current) == nil,
        let frame = editor.present(current)
    else { return false }
    defer { editor.retire() }
    try send(frame)
    guard let edit = readLine() else { return false }
    let parts = edit.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
    current.workspace.admitted = admitted()
    guard parts.count == 3, let session = UUID(uuidString: String(parts[0])), let revision = UInt64(parts[1]),
        editor.edit(session: session, revision: revision, draft: String(parts[2]), current: current),
        let reply = readLine()
    else { return false }
    let event = Data(reply.utf8)
    let save = DesktopTabRename.Effect.save(space: space, tab: tab, name: "Reading 東京")
    current.workspace.admitted = admitted()
    guard editor.resolve(event, current: current) == save, editor.resolve(event, current: current) == nil
    else { return false }
    if windows {
        guard let retry = editor.failedSave(revision: revision, current: current),
            editor.resolve(event, current: current) == nil
        else { return false }
        try send(retry)
        guard let again = readLine() else { return false }
        current.workspace.admitted = admitted()
        guard editor.resolve(Data(again.utf8), current: current) == save else { return false }
    }
    return true
}

private func checkRowMenus(
    _ binding: DesktopSidebarBinding, _ state: DesktopSidebarState, _ owner: DesktopWorkspace,
    _ workspace: Workspace, _ tab: UUID
) throws -> Bool {
    typealias Menu = DesktopTabMenu
    let store = UUID()
    let space = state.spaceID
    guard workspace.spaces.count == 2, workspace.spaces[0].id == space else { return false }
    let expected: [Menu.Effect] = [
        .duplicate(space: space, tab: tab), .window(space: space, tab: tab),
        .move(.move(space: space, tab: tab, destination: workspace.spaces[1].id)),
        .move(.newSpace(space: space, tab: tab)), .rename(space: space, tab: tab),
    ]
    for windows in [false, true] {
        for effect in expected {
            guard let shown = binding.present(state) else { return false }
            let scope = DesktopSpaceAccess.Scope(window: state.windowID, space: space, generation: shown.token)
            let menu =
                windows
                ? Menu(scope: scope, owner: owner, tab: tab)
                : Menu(scope: scope, macSource: store, tab: tab)
            defer { menu.retire() }
            var source = Menu.Source(
                workspace: .init(
                    scope: scope, admitted: binding.isCurrent(state, presentation: shown.token),
                    availability: windows
                        ? .windows
                        : .macOS(
                            source: store, revision: 1, workspace: workspace, isPrivate: false,
                            accessible: Set(workspace.profiles.map(\.id)))),
                host: windows
                    ? .windows(row: 9, duplicate: true, window: 10, editing: .init(actions: 51, rename: 52))
                    : .macOS(showWindow: true, editing: true))
            guard let frame = menu.present(source, includeMove: true) else { return false }
            try send(Data(shown.token.uuidString.utf8))
            try send(shown.bytes)
            try send(frame)
            guard let reply = readLine() else { return false }
            source.workspace.admitted = binding.isCurrent(state, presentation: shown.token)
            let bytes = Data(reply.utf8)
            guard menu.resolve(bytes, current: source) == effect else { return false }
            if case .rename = effect {
                guard
                    try checkRename(
                        menu, source, windows: windows, tab: tab, space: space,
                        admitted: {
                            binding.isCurrent(state, presentation: shown.token)
                        })
                else { return false }
            }
            guard menu.resolve(bytes, current: source) == nil else { return false }
        }
    }
    return true
}

private func checkClear(
    _ binding: DesktopSidebarBinding, _ state: DesktopSidebarState, space: AvenSpace, regular: UUID,
    left: UUID, right: UUID
) throws -> Bool {
    typealias Clear = DesktopSidebarClear
    for windows in [false, true] {
        for disabled in [true, false] {
            let media = Clear.Tab(profile: space.profileID, page: UUID(), audible: true, available: true)
            let meeting = Clear.Tab(profile: space.profileID, page: UUID(), meeting: true, available: true)
            let idle = Clear.Tab(profile: space.profileID, page: UUID(), pictureInPicture: disabled, available: true)
            let current = Clear.Source(
                window: state.windowID, space: space.id,
                host: windows ? .windows(ticket: 68) : .macOS(store: UUID(), revision: 1),
                admitted: true, tabs: [regular: idle, left: meeting, right: media])
            guard let shown = binding.present(state),
                let grant = binding.presentClear(state, presentation: shown.token, current: current)
            else { return false }
            try send(Data(shown.token.uuidString.utf8))
            try send(shown.bytes)
            try send(grant)
            guard let line = readLine() else { return false }
            if disabled {
                guard line == "disabled" else { return false }
                continue
            }
            let event = Data(line.utf8)
            guard let proposal = binding.resolveClear(event, state: state, current: current),
                proposal.space == space.id, proposal.tabs == [regular],
                binding.resolveClear(event, state: state, current: current) == nil
            else { return false }
        }
    }
    return true
}

private func checkCounts(_ directory: URL) throws -> Bool {
    guard let inbox = URL(string: "https://mail.google.com/mail/u/0/"),
        let page = URL(string: "https://example.test/")
    else { return false }
    var mail = AvenTab(url: inbox, title: "Mail", pinned: true)
    mail.essential = true
    // Synthetic one-pixel RGBA PNG (41, 109, 233, 255), generated for this exchange.
    guard
        let pixel = Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGPQzH35HwAEwQJ/2rGPqAAAAABJRU5ErkJggg==")
    else { return false }
    mail.faviconData = pixel
    let regular = AvenTab(url: page, title: "Reading")
    var workspace = Workspace()
    workspace.spaces[0].tabs = [mail, regular]
    workspace.spaces[0].selectedTabID = regular.id
    workspace.spaces[0].dynamicEssentials?.badges = true
    let original = try JSONEncoder().encode(workspace)
    for host in [DesktopDynamicPreview.Host.mac, .windows] {
        let file = directory.appendingPathComponent("counts-\(host.rawValue).json")
        try original.write(to: file, options: .withoutOverwriting)
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: host)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        guard let shown = binding.present(state) else { return false }
        for id in [state.windowID, state.spaceID, shown.token] { try send(Data(id.uuidString.utf8)) }
        try send(shown.bytes)
        let api = owner.integrations
        for revision in UInt64(1)...3 {
            _ = try api.perform(["op": "retry", "id": mail.id.uuidString], owner: owner)
            let job = try api.perform(["op": "poll"], owner: owner)
            guard let ticket = job.id("ticket") else { return false }
            var result: IntegrationData = ["op": "result", "ticket": ticket.uuidString]
            if revision != 2 {
                let items = ["a", "b"].map {
                    ["title": "Private report", "detail": "Synthetic", "url": inbox.absoluteString + "#inbox/" + $0]
                }
                result["snapshot"] =
                    ["url": job.string("url"), "title": "Inbox", "signedOut": revision == 3, "items": items]
                    as IntegrationData
            }
            _ = try api.perform(result, owner: owner)
            guard let frame = binding.essentialCounts(source, presentation: shown.token, revision: revision),
                binding.essentialCounts(source, presentation: shown.token, revision: revision) == nil
            else { return false }
            try send(frame)
            if revision == 1 {
                guard
                    let icon = binding.essentialIcon(
                        source, presentation: shown.token, tab: mail.id,
                        profile: workspace.spaces[0].profileID, revision: revision),
                    icon.image == pixel
                else { return false }
                try send(icon.metadata)
                try send(JSONEncoder().encode(Array(icon.image)))
            }
        }
        guard let reply = readLine(), binding.resolve(Data(reply.utf8), state: state) == .workspace(.selectTab, mail.id)
        else { return false }
        binding.retire()
        guard binding.essentialCounts(source, presentation: shown.token, revision: 4) == nil,
            try Data(contentsOf: file) == original
        else { return false }
    }
    return try checkRowIcons(directory, page: page, pixel: pixel)
}

private func checkRowIcons(_ directory: URL, page: URL, pixel: Data) throws -> Bool {
    var pin = AvenTab(url: page, title: "Pinned", pinned: true)
    pin.faviconData = pixel
    let regular = AvenTab(url: page, title: "Regular")
    var workspace = Workspace()
    workspace.spaces[0].tabs = [pin, regular]
    workspace.spaces[0].selectedTabID = regular.id
    let original = try JSONEncoder().encode(workspace)
    for host in [DesktopDynamicPreview.Host.mac, .windows] {
        let file = directory.appendingPathComponent("row-icons-\(host.rawValue).json")
        try original.write(to: file, options: .withoutOverwriting)
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: host)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        guard let shown = binding.present(state) else { return false }
        for id in [state.windowID, state.spaceID, shown.token] { try send(Data(id.uuidString.utf8)) }
        try send(shown.bytes)
        for (tab, role) in [(pin, DesktopSidebarIcon.Role.pin), (regular, DesktopSidebarIcon.Role.regular)] {
            guard
                let icon = binding.rowIcon(
                    source, presentation: shown.token, tab: tab.id,
                    profile: workspace.spaces[0].profileID, revision: 1, role: role),
                icon.image == (role == .pin ? pixel : Data())
            else { return false }
            try send(icon.metadata)
            try send(JSONEncoder().encode(Array(icon.image)))
        }
        guard let reply = readLine(), binding.resolve(Data(reply.utf8), state: state) == .workspace(.selectTab, pin.id),
            try Data(contentsOf: file) == original
        else { return false }
        binding.retire()
    }
    return try checkNewTabHelp(directory, workspace: workspace)
}

private func checkNewTabHelp(_ directory: URL, workspace: Workspace) throws -> Bool {
    let original = try JSONEncoder().encode(workspace)
    for host in [DesktopDynamicPreview.Host.mac, .windows] {
        let file = directory.appendingPathComponent("new-tab-\(host.rawValue).json")
        try original.write(to: file, options: .withoutOverwriting)
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let source = DesktopDynamicPreview.Source(state: state, admitted: true, host: host)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        guard let shown = binding.present(state) else { return false }
        for id in [state.windowID, state.spaceID, shown.token] { try send(Data(id.uuidString.utf8)) }
        try send(shown.bytes)
        for revision in UInt64(1)...2 {
            var mac: DesktopSidebarBinding.MacNewTabShortcut?
            if host == .mac {
                mac = .init(
                    presentation: shown.token, revision: revision, workspace: workspace, legacyPosition: { _ in nil },
                    available: { _ in true }
                ) {
                    $0 == ShortcutBinding("t", modifiers: ShortcutBinding.command) ? "⌘T" : ""
                }
            }
            guard let frame = binding.newTabHelp(source, presentation: shown.token, revision: revision, mac: mac)
            else { return false }
            try send(frame)
        }
        guard let reply = readLine(), binding.resolve(Data(reply.utf8), state: state) == .command(.newTab),
            try Data(contentsOf: file) == original
        else { return false }
        binding.retire()
    }
    return try checkFolderMenu(directory)
}

private func checkFolderMenu(_ directory: URL) throws -> Bool {
    let parent = AvenFolder(name: "Parent")
    var folder = AvenFolder(name: "Source")
    folder.parentID = parent.id
    let target = AvenFolder(name: "Same")
    var workspace = Workspace()
    workspace.spaces[0].folders = [parent, folder, AvenFolder(name: "Same"), target]
    workspace.spaces[0].nestedOrder = [.folder(folder.id)]
    let file = directory.appendingPathComponent("folders.json")
    let original = try JSONEncoder().encode(workspace)
    try original.write(to: file, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: file.path)
    let revision = owner.revision
    let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
    let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
    for host in [DesktopDynamicPreview.Host.mac, .windows] {
        guard let shown = binding.present(state) else { return false }
        let source = DesktopFolderMenu.Source(
            window: state.windowID, space: state.spaceID, presentation: shown.token, folder: folder.id,
            host: host, ticket: 1, admitted: true, isPrivate: false, editing: false, sharing: false)
        guard let frame = binding.presentFolderMenu(state, current: source) else { return false }
        for id in [state.windowID, state.spaceID, shown.token] { try send(Data(id.uuidString.utf8)) }
        try send(shown.bytes)
        try send(frame)
        guard let reply = readLine() else { return false }
        let expected = DesktopFolderMenu.Proposal(
            window: state.windowID, space: state.spaceID, folder: folder.id, action: .move(under: target.id))
        let event = Data(reply.utf8)
        guard binding.resolveFolderMenu(event, state: state, current: source) == expected,
            binding.resolveFolderMenu(event, state: state, current: source) == nil,
            owner.revision == revision, try Data(contentsOf: file) == original
        else { return false }
    }
    return true
}

private func exchange() throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let path = directory.appendingPathComponent("workspace.json")
    guard let url = URL(string: "https://example.test/") else { return false }
    var folder = AvenFolder(name: "Notes")
    folder.collapsed = true
    var pin = AvenTab(url: url, title: "Loaded", pinned: true)
    pin.folderID = folder.id
    let regular = AvenTab(url: url, title: "Regular")
    let left = AvenTab(url: url, title: "Left")
    let right = AvenTab(url: url, title: "Right")
    var workspace = Workspace()
    var space = AvenSpace(name: "Example", profileID: workspace.profiles[0].id)
    space.folders = [folder]
    space.tabs = [pin, regular, left, right]
    space.splits = [AvenSplit(tabIDs: [left.id, right.id], layout: .sideBySide, anchor: left.id)]
    space.selectedTabID = right.id
    let other = AvenSpace(name: "Other", profileID: space.profileID)
    workspace.spaces = [space, other]
    workspace.selectedSpaceID = space.id
    try JSONEncoder().encode(workspace).write(to: path, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: path.path)
    let before = try Data(contentsOf: path)
    let revision = owner.revision
    let binding = DesktopSidebarBinding(owner: owner, window: owner.primaryWindowID)
    var state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: space.id, loadedTabIDs: [pin.id])
    try send(Data(state.windowID.uuidString.utf8))
    try send(Data(space.id.uuidString.utf8))
    guard let first = binding.present(state) else { return false }
    try send(Data(first.token.uuidString.utf8))
    try send(first.bytes)
    let expected: [DesktopSidebarBinding.Target] = [
        .workspace(.selectTab, regular.id), .workspace(.selectTab, left.id),
        .workspace(.toggleFolder, folder.id), .command(.newTab), .workspace(.selectTab, pin.id),
    ]
    var events = [Data]()
    for target in expected {
        guard let reply = readLine() else { return false }
        let event = Data(reply.utf8)
        guard binding.resolve(event, state: state) == target else { return false }
        events.append(event)
    }
    state.loadedTabIDs.removeAll()
    guard events.allSatisfy({ binding.resolve($0, state: state) == nil }),
        let next = binding.present(state), next.token != first.token,
        events.allSatisfy({ binding.resolve($0, state: state) == nil })
    else { return false }
    try send(Data(next.token.uuidString.utf8))
    try send(next.bytes)
    guard let reply = readLine() else { return false }
    let fresh = Data(reply.utf8)
    let denied = DesktopSidebarState(windowID: state.windowID, spaceID: other.id)
    guard binding.resolve(fresh, state: state) == .command(.newTab),
        binding.present(denied) == nil, binding.resolve(fresh, state: state) == nil
    else { return false }
    // Clear the denied window before issuing a fresh grant. Keep the original
    // read-only workspace separate from the disposable disclosure exercise.
    try send(Data())
    let scratch = directory.appendingPathComponent("heading.json")
    try before.write(to: scratch, options: .withoutOverwriting)
    let preview = try DesktopWorkspace(path: scratch.path)
    let window = preview.primaryWindowID
    let headings = DesktopSidebarBinding(owner: preview, window: window)
    let current = DesktopSidebarState(windowID: window, spaceID: space.id)
    try send(Data(window.uuidString.utf8))
    for _ in 0..<2 {
        for collapsed in [false, true] {
            guard let shown = headings.present(current, headingActive: true) else { return false }
            try send(Data(shown.token.uuidString.utf8))
            try send(shown.bytes)
            guard let toggle = readLine() else { return false }
            let data = Data(toggle.utf8)
            guard headings.resolve(data, state: current) == .workspace(.togglePins, space.id),
                headings.resolve(data, state: current) == nil, !headings.isCurrent(current)
            else { return false }
            try preview.regularSidebarAction(in: nil, expectedSpace: space.id, kind: 0, item: nil, anchor: nil)
            guard preview.sidebarSnapshot(in: window, state: current)?.pinsCollapsed == !collapsed else { return false }
        }
    }
    try send(Data())
    guard readLine() == "cleared",
        try checkRowMenus(binding, state, owner, workspace, regular.id),
        try checkClear(binding, state, space: space, regular: regular.id, left: left.id, right: right.id),
        try checkCounts(directory), readLine() == nil, owner.revision == revision
    else { return false }
    return try Data(contentsOf: path) == before
}

exit((try? exchange()) == true ? 0 : 1)
