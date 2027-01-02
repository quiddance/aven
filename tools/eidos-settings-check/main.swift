import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private typealias Navigation = DesktopSettingsNavigation
private typealias Demand = DesktopSettingsDemand
private typealias General = DesktopGeneralSettings

// Only synthetic identifiers, v1 frames and fixture layout indices go to the Rust peer.
private func send(_ bytes: Data?) throws {
    guard var bytes, !bytes.contains(10) else { throw CocoaError(.fileWriteUnknown) }
    bytes.append(10)
    try FileHandle.standardOutput.write(contentsOf: bytes)
}

private func event(_ window: UUID, _ session: UUID, _ revision: Int, _ action: String) -> Data? {
    let expected = "1|\(window.uuidString)|\(session.uuidString)|\(revision)|\(action)"
    guard let line = readLine(), line.utf8.elementsEqual(expected.utf8) else { return nil }
    return Data(line.utf8)
}

// Exercise the actual detail opening. Requests stop at a synthetic owner.
private func checkSites(_ navigation: Navigation, _ host: Navigation.Host, source: UUID) throws -> Bool {
    let catalog = DesktopSiteCatalog(navigation: navigation, source: source)
    defer { catalog.retire() }
    let name = "alpha.invalid"
    var preferences = BrowserPreferences()
    preferences.siteTransparencyRules = [SiteTransparencyRule(host: name)]
    var live = DesktopSiteCatalog.Live(
        scope: navigation.snapshot.scope, current: host, admitted: true, source: source,
        revision: 1, generation: 0, query: "", page: URL(string: "https://current.invalid/path"),
        preferences: preferences, catalog: SiteStyleCatalog(styles: ["beta.invalid": "private-style"], cleanup: [:]))
    try send(Data(catalog.session.uuidString.utf8))
    func publish() throws -> Bool {
        guard case .frame(let data) = catalog.refresh(live) else { return false }
        try send(data)
        return true
    }
    func requested(_ expected: DesktopSiteCatalog.Request) -> Bool {
        guard let line = readLine() else { return false }
        let action = Data(line.utf8)
        return catalog.resolve(action, live: live) == expected && catalog.resolve(action, live: live) == nil
    }
    guard try publish() else { return false }
    if case .windows = host {
        guard requested(.select(name)), try publish() else { return false }
    }
    guard requested(.edit(name)), try publish(), requested(.current("current.invalid")),
        try publish(), readLine() == "filtered"
    else { return false }
    live.generation = 1
    live.query = "unmatched"
    return try publish() && requested(.add)
}

private func reveal(
    _ navigation: Navigation, _ host: Navigation.Host,
    complete: ([String], (Int) -> Void) -> Bool
) throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let path = directory.appendingPathComponent("workspace.json")
    var workspace = Workspace()
    var expected = BrowserPreferences()
    expected.grain = 0.375
    expected.transparentWebContent = false
    workspace.preferences = expected
    var owner: DesktopWorkspace?
    var created = false
    defer {
        owner = nil
        if created { try? files.removeItem(at: directory) }
    }
    if case .windows = host {
        try files.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        created = true
        try JSONEncoder().encode(workspace).write(to: path, options: .withoutOverwriting)
        owner = try DesktopWorkspace(path: path.path)
    }
    let source = UUID()
    var sourceRevision: UInt64 = 1
    let pane =
        owner.map { General(navigation: navigation, owner: $0) }
        ?? General(navigation: navigation, macSource: source)
    for id in [
        pane.startupSession, pane.sidebarSession, pane.switcherSession, pane.defaultBrowserSession,
        pane.transparencySession, pane.updatesSession,
    ] {
        try send(Data(id.uuidString.utf8))
    }
    // Keep the reported HTTP-only association even after opening the chooser.
    let browser: General.DefaultBrowser = owner == nil ? .macOS : .windows(canOpen: true, status: .http)

    func facts() -> General.Facts {
        if owner != nil { return .windows(canRestore: true, canWarn: true, canPosition: false, canFullURL: true) }
        return .macOS(
            scope: navigation.snapshot.scope, source: source, revision: sourceRevision,
            restore: expected.restoreSession, warn: true, position: .left, fullURL: expected.showFullURL,
            switcher: workspace.preferences?.tabSwitcher ?? .init())
    }
    func transparency() -> General.Transparency {
        owner == nil ? .macOS(enabled: expected.transparentWebContent) : .windows(readable: true)
    }
    // Synthetic state only. Observe the requests without connecting an updater.
    var automatic = true
    var staged = false
    func updates() -> DesktopUpdateSettings {
        guard owner != nil else { return .macOS(automatic: automatic) }
        return .windows(
            readable: true, automatic: automatic, canAutomatic: true, updateReady: staged,
            canCheck: !staged, canRestart: staged, status: staged ? "Ready" : "")
    }
    func publish(_ revision: UInt64) throws -> Bool {
        guard
            let frame = pane.present(
                from: navigation.snapshot.scope, current: host, admitted: true, facts: facts(), defaultBrowser: browser,
                transparency: transparency(), updates: updates()),
            frame.revision == revision
        else { return false }
        try send(frame.startup)
        try send(frame.sidebar)
        try send(frame.switcher)
        try send(frame.defaultBrowser)
        try send(frame.transparency)
        try send(frame.updates)
        return true
    }
    func resolve(_ action: Data) throws -> General.Effect? {
        try pane.resolve(
            action, current: host, admitted: true, facts: facts(), defaultBrowser: browser,
            transparency: transparency(), updates: updates())
    }
    guard try publish(1) else { return false }
    let titles = (0..<6).compactMap { _ in readLine() }
    guard
        titles == [
            "Startup", "Default browser", owner == nil ? "Sidebar and address bar" : "Address bar", "Tab switcher",
            "Web transparency", "Updates",
        ]
    else { return false }
    var hits: [Int] = []
    guard complete(titles, { hits.append($0) }), !complete(titles, { hits.append($0) }), hits == [3] else {
        return false
    }
    try send(Data(String(hits[0]).utf8))
    guard let edit = event(navigation.snapshot.scope.window, pane.switcherSession, 1, "layout|gallery"),
        let effect = try resolve(edit), pane.activeRevision == nil
    else { return false }
    expected.tabSwitcher.layout = .gallery
    switch (owner, effect) {
    case (nil, .macSwitcher(let choice)):
        guard workspace.updateBrowserPreferences({ $0.tabSwitcher = choice }) != nil,
            workspace.preferences == expected
        else { return false }
        sourceRevision += 1
    case (.some(let live), .windowsSwitcherApplied):
        let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
        guard live.snapshot?.preferences == expected, saved.preferences == expected else { return false }
    default: return false
    }
    guard try publish(2), try resolve(edit) == nil,
        pane.activeRevision == 2, readLine() == "refreshed"
    else { return false }
    guard
        pane.present(
            from: navigation.snapshot.scope, current: host, admitted: false, facts: facts(), defaultBrowser: browser)
            == nil,
        pane.revision == 3
    else { return false }
    try send(Data())
    guard try publish(4), readLine() == "restored",
        let request = event(navigation.snapshot.scope.window, pane.defaultBrowserSession, 4, "default|open"),
        try resolve(request) == (owner == nil ? .macMakeDefault : .windowsOpenDefaultApps),
        pane.activeRevision == nil, try resolve(request) == nil,
        try publish(5), try resolve(request) == nil, pane.activeRevision == 5,
        readLine() == "unchanged"
    else { return false }
    let window = navigation.snapshot.scope.window
    guard let toggle = event(window, pane.transparencySession, 5, "transparency|1"),
        let change = try resolve(toggle), try resolve(toggle) == nil
    else { return false }
    expected.transparentWebContent = true
    switch (owner, change) {
    case (nil, .macTransparency(true)):
        guard workspace.updateBrowserPreferences({ $0.transparentWebContent = true }) != nil,
            workspace.preferences == expected
        else { return false }
        sourceRevision += 1
    case (.some(let live), .windowsTransparencyApplied):
        let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
        guard live.snapshot?.preferences == expected, saved.preferences == expected else { return false }
    default: return false
    }
    guard try publish(6), try resolve(toggle) == nil, pane.activeRevision == 6,
        let open = event(window, pane.transparencySession, 6, "sites|open"),
        try resolve(open) == .siteTransparencyOpened, try resolve(open) == nil,
        navigation.snapshot.pane == .siteTransparency, navigation.backTarget == .siteTransparencyLauncher,
        try checkSites(navigation, host, source: source),
        navigation.perform(.back, from: navigation.snapshot.scope, current: host, admitted: true),
        navigation.snapshot.pane == .section(.general), try publish(7),
        try resolve(open) == nil, pane.activeRevision == 7, readLine() == "returned"
    else { return false }
    let session = pane.updatesSession
    guard let off = event(window, session, 7, "automatic|0"),
        try resolve(off) == .updates(.automatic(false)), try resolve(off) == nil
    else { return false }
    automatic = false
    guard try publish(8), try resolve(off) == nil, pane.activeRevision == 8 else { return false }
    if owner != nil {
        guard let check = event(window, session, 8, "updates|check"),
            try resolve(check) == .updates(.check), try resolve(check) == nil
        else { return false }
        staged = true
        guard try publish(9), try resolve(check) == nil, pane.activeRevision == 9,
            let restart = event(window, session, 9, "updates|restart"),
            try resolve(restart) == .updates(.restart), try resolve(restart) == nil
        else { return false }
    }
    guard readLine() == "updates verified", (owner?.snapshot?.preferences ?? workspace.preferences) == expected
    else { return false }
    pane.retire()
    return try checkPanes(navigation, host, owner: owner, source: source, workspace: workspace, facts: facts)
}

// Exercise the sheet in the same synthetic Settings scope as its launcher.
private func checkWebsiteRules(
    _ navigation: Navigation, _ host: Navigation.Host, owner: DesktopWorkspace?, source: UUID,
    workspace: inout Workspace
) throws -> Bool {
    typealias Sheet = DesktopWebsiteRulesPresentation
    let sheet =
        owner.map { Sheet(navigation: navigation, owner: $0) }
        ?? Sheet(navigation: navigation, macSource: source)
    defer { sheet.retire() }
    let scope = navigation.snapshot.scope
    let first = workspace.profiles[0]
    let second = AvenProfile(name: first.name)
    func change(_ update: (inout Workspace) -> Void) throws {
        if let owner {
            try owner.mutate { update(&$0) }
        } else {
            update(&workspace)
        }
    }
    try change {
        $0.profiles.append(second)
        precondition($0.setWebsiteProfile(second.id, for: "a.example", isPrivate: false))
        precondition($0.setWebsiteProfile(first.id, for: "z.example", isPrivate: false))
    }
    try send(Data(sheet.session.uuidString.utf8))
    let actions: [Sheet.Effect] = [
        .assign(host: "a.example", expected: second.id, requested: first.id),
        .assign(host: "a.example", expected: first.id, requested: nil),
        .assign(host: "z.example", expected: first.id, requested: nil),
        .add(host: "new.example", expected: nil, requested: second.id),
        .add(host: "new.example", expected: second.id, requested: first.id),
        .assign(host: "new.example", expected: first.id, requested: nil),
        .done,
    ]
    struct Draft: Decodable {
        let revision: UInt64
        let profile: Int
        let text: String
    }
    var selection: UUID?
    for (index, expected) in actions.enumerated() {
        let mac: Sheet.Mac? =
            owner == nil
            ? .init(scope: scope, source: source, revision: UInt64(index + 1), workspace: workspace) : nil
        try send(sheet.present(from: scope, current: host, admitted: true, mac: mac, draftProfile: selection))
        let bytes: Data
        while true {
            guard let input = readLine() else { return false }
            if !input.hasPrefix("{") {
                bytes = Data(input.utf8)
                break
            }
            let draft = try JSONDecoder().decode(Draft.self, from: Data(input.utf8))
            let token = sheet.validate(
                draft.text, profile: draft.profile, revision: draft.revision, current: host, admitted: true, mac: mac)
            try send(Data(String(token ?? 0).utf8))
        }
        guard sheet.resolve(bytes, current: host, admitted: true, mac: mac) == expected,
            sheet.resolve(bytes, current: host, admitted: true, mac: mac) == nil
        else { return false }
        func update(_ name: String, _ previous: UUID?, _ target: UUID?) throws {
            try change {
                precondition($0.websiteProfiles?[name] == previous)
                precondition($0.setWebsiteProfile(target, for: name, isPrivate: false))
            }
        }
        switch expected {
        case .assign(let name, let previous, let target):
            try update(name, previous, target)
        case .add(let name, let previous, let target):
            try update(name, previous, target)
            selection = target
        case .done: break
        }
    }
    return readLine() == "website rules verified"
}

private func checkTraffic(
    _ navigation: Navigation, _ host: Navigation.Host, owner: DesktopWorkspace?, source: UUID,
    workspace: inout Workspace
) throws -> Bool {
    typealias Sheet = DesktopTrafficPresentation
    let sheet =
        owner.map { Sheet(navigation: navigation, owner: $0) }
        ?? Sheet(navigation: navigation, macSource: source)
    defer { sheet.retire() }
    let scope = navigation.snapshot.scope
    let first = TrafficRule(pattern: "first.example", spaceID: workspace.selectedSpaceID)
    let second = TrafficRule(pattern: "second.example", spaceID: workspace.selectedSpaceID)
    let other = AvenSpace(name: workspace.spaces[0].name, profileID: workspace.profiles[0].id)
    func prepare(_ model: inout Workspace) {
        var destination = other
        var pin = AvenTab(url: URL(string: "https://saved.invalid/start")!, title: "Saved", pinned: true)
        pin.url = URL(string: "https://current.invalid/away")!
        destination.tabs.append(pin)
        model.spaces.append(destination)
        model.preferences?.trafficRules = [first, second]
    }
    if let owner {
        try owner.mutate { prepare(&$0) }
    } else {
        prepare(&workspace)
    }
    guard let initial = (owner?.snapshot ?? workspace).preferences else { return false }
    let mac: Sheet.Mac? =
        owner == nil
        ? .init(scope: scope, source: source, revision: 1, workspace: workspace, locked: []) : nil
    try send(Data(sheet.session.uuidString.utf8))
    struct TrafficInput: Decodable {
        let revision: UInt64
        let row: Int?
        let text: String
    }
    for step in 1...8 {
        try send(sheet.present(from: scope, current: host, admitted: true, mac: mac))
        let event: Data
        while true {
            guard let input = readLine() else { return false }
            if !input.hasPrefix("{") {
                event = Data(input.utf8)
                break
            }
            let edit = try JSONDecoder().decode(TrafficInput.self, from: Data(input.utf8))
            if let row = edit.row {
                let state = sheet.editPattern(
                    edit.text, row: row, revision: edit.revision, current: host, admitted: true, mac: mac)
                try send(JSONEncoder().encode(state.map { [$0.canSave, $0.canAdd] }))
            } else {
                let target = sheet.preview(
                    edit.text, revision: edit.revision, current: host, admitted: true, mac: mac)
                try send(JSONEncoder().encode(target))
            }
        }
        guard let result = sheet.resolve(event, current: host, admitted: true, mac: mac),
            sheet.resolve(event, current: host, admitted: true, mac: mac) == nil,
            (owner?.snapshot ?? workspace).preferences == initial
        else { return false }
        if step == 8 {
            // The two Space labels are identical. After reordering, edit different rows.
            var moved = second
            moved.match = .host
            var redirected = first
            redirected.spaceID = other.id
            redirected.pattern = "updated.example"
            redirected.enabled = false
            guard case .save(let proposed) = result, proposed.trafficRules == [moved, redirected],
                !proposed.externalLinksInGlance, proposed.defaultLinkSpaceID == nil
            else { return false }
        } else if result != .edited {
            return false
        }
    }
    return readLine() == "traffic verified"
}

private func checkProfileRemoval(
    _ navigation: Navigation, _ host: Navigation.Host, owner: DesktopWorkspace?, source: UUID,
    workspace: Workspace, selected: DesktopProfilePresentation.Selection
) throws -> Bool {
    typealias Removal = DesktopProfileRemoval
    let scope = navigation.snapshot.scope
    let facts: DesktopProfilePicker.Availability =
        owner != nil
        ? .windows(selection: selected)
        : .macOS(
            .init(
                scope: scope, source: source, revision: 1, workspace: workspace,
                profile: selected.profile, accessible: true),
            selection: selected, accessible: Set(workspace.profiles.map(\.id)))
    let prompt =
        owner.map { Removal(navigation: navigation, owner: $0, target: selected) }
        ?? Removal(navigation: navigation, macSource: source, target: selected)
    defer { prompt.retire() }
    try send(Data(prompt.session.uuidString.utf8))
    try send(prompt.present(from: scope, current: host, admitted: true, availability: facts))
    guard let line = readLine() else { return false }
    let bytes = Data(line.utf8)
    // This profile still owns Spaces. Confirming cannot produce a removal proposal.
    return prompt.resolve(bytes, current: host, admitted: true, availability: facts, isImporting: false)
        == .blocked(selected)
        && prompt.resolve(bytes, current: host, admitted: true, availability: facts, isImporting: false) == nil
}

private func checkProfileEditor(
    _ navigation: Navigation, _ host: Navigation.Host, owner: DesktopWorkspace?, source: UUID,
    workspace: Workspace, selected: DesktopProfilePresentation.Selection, mode: DesktopProfileEditor.Mode,
    icons: Bool = false, emoji: Bool = false
) throws -> Bool {
    typealias Editor = DesktopProfileEditor
    let scope = navigation.snapshot.scope
    let availability: Editor.Availability =
        owner != nil
        ? .windows(selection: selected)
        : .macOS(
            .init(
                scope: scope, source: source, revision: 1, workspace: workspace,
                profile: selected.profile, accessible: true), selection: selected)
    guard let original = workspace.profiles.first(where: { $0.id == selected.profile }) else { return false }
    let fallback = owner == nil ? "person.crop.circle.fill" : nil
    let editor =
        owner.map { Editor(navigation: navigation, owner: $0, mode: mode, icons: icons, emoji: emoji) }
        ?? Editor(navigation: navigation, macSource: source, mode: mode, icons: icons, emoji: emoji)
    defer { editor.retire() }
    try send(Data(editor.session.uuidString.utf8))
    let save: Editor.Effect =
        mode == .create
        ? .create(name: "Atlas", icon: icons ? "house.fill" : fallback)
        : .edit(selected.profile, name: "Atlas", icon: original.icon ?? fallback)
    let saves: [Editor.Effect]
    if emoji {
        saves = [.create(name: "Atlas", icon: "👩🏽‍🚀"), .create(name: "Atlas", icon: "house.fill")]
    } else {
        // Windows resets the retried Home draft. Mac keeps its selection.
        saves = icons ? [save, owner == nil ? save : .create(name: "Atlas", icon: nil)] : [save]
    }
    return try checkNameForm(
        saves: saves, cancel: .cancel, normalize: emoji ? editor.normalizeEmoji : nil,
        present: {
            editor.present(from: scope, current: host, admitted: true, availability: availability, failedSave: $0)
        },
        validate: {
            editor.validate(
                revision: $0.revision, name: $0.name, preset: $0.preset, emoji: $0.emoji, current: host, admitted: true,
                availability: availability)
        },
        resolve: { editor.resolve($0, current: host, admitted: true, availability: availability) },
        withdraw: {
            mode == .edit && editor.isCurrent(current: host, admitted: true, availability: availability)
                && !editor.isCurrent(current: host, admitted: false, availability: availability)
                && !editor.isCurrent(current: host, admitted: true, availability: availability)
        })
}

private func checkSpaceCreation(
    window: UUID, owner: DesktopWorkspace?, source: UUID, workspace: Workspace,
    selected: DesktopProfilePresentation.Selection, icons: Bool
) throws -> Bool {
    typealias Editor = DesktopSpaceCreation
    let scope = Editor.Scope(
        window: owner?.primaryWindowID ?? window, profile: selected.profile, generation: selected.generation)
    let symbol = icons ? "house.fill" : "circle.fill"
    let editor =
        owner.map { Editor(scope: scope, owner: $0, symbol: "circle.fill", icons: icons) }
        ?? Editor(scope: scope, macSource: source, symbol: "circle.fill", icons: icons)
    defer { editor.retire() }
    let current = Editor.Source(
        scope: scope, admitted: true,
        availability: owner == nil
            ? .macOS(
                source: source, revision: 1, workspace: workspace, isPrivate: false,
                accessible: Set(workspace.profiles.map(\.id)))
            : .windows)
    try send(Data(editor.session.uuidString.utf8))
    return try checkNameForm(
        saves: [
            Editor.Effect.create(name: "Atlas", symbol: symbol, profile: workspace.profiles[1].id),
            .createWithProfile(
                name: "Atlas", symbol: owner == nil ? symbol : "circle.fill", profileName: "Studio",
                profileIcon: owner == nil ? "person.crop.circle.fill" : nil),
        ], cancel: .cancel,
        present: { editor.present(current, failedSave: $0) },
        validate: { input in
            guard let selected = input.selected, let newName = input.newName else { return nil }
            return editor.validate(
                revision: input.revision, name: input.name, selected: selected, newName: newName, preset: input.preset,
                current: current)
        },
        resolve: { editor.resolve($0, current: current) }, withdraw: { false })
}

// The two Spaces and two profiles deliberately share their display names.
// A menu action must address the original column without changing selection.
private func checkSpaceProfile(
    window: UUID, owner: DesktopWorkspace?, source: UUID, workspace: Workspace
) throws -> Bool {
    typealias Menu = DesktopSpaceProfileMenu
    guard let space = workspace.spaces.last, space.id != workspace.selectedSpaceID,
        workspace.profiles.count == 2, space.profileID == workspace.profiles[0].id,
        workspace.profiles[0].name == workspace.profiles[1].name
    else { return false }
    let actions: [Menu.Effect] = [
        .assign(space: space.id, profile: workspace.profiles[1].id),
        .newProfile(space: space.id),
    ]
    func freshSource() -> Menu.Source {
        let scope = Menu.Scope(window: owner?.primaryWindowID ?? window, space: space.id, generation: UUID())
        return Menu.Source(
            scope: scope, admitted: true,
            availability: owner == nil
                ? .macOS(
                    source: source, revision: 1, workspace: workspace, isPrivate: false,
                    accessible: Set(workspace.profiles.map(\.id)))
                : .windows)
    }
    for expected in actions {
        let current = freshSource()
        let menu = owner.map { Menu(scope: current.scope, owner: $0) } ?? Menu(scope: current.scope, macSource: source)
        defer { menu.retire() }
        try send(Data(menu.session.uuidString.utf8))
        try send(menu.present(current))
        guard let line = readLine() else { return false }
        let bytes = Data(line.utf8)
        guard let proposal = menu.resolve(bytes, current: current), proposal == expected,
            menu.resolve(bytes, current: current) == nil
        else { return false }
        if case .newProfile(let target) = proposal {
            guard target == space.id, try checkSpaceItem(owner, source, freshSource(), .assignedProfile) else {
                return false
            }
        }
    }
    guard try checkSpaceItem(owner, source, freshSource(), .folder) else { return false }
    guard let pin = space.tabs.first else { return false }
    typealias PinMenu = DesktopPinnedURLMenu
    let choices: [PinMenu.Effect] = [
        .replace(space: space.id, tab: pin.id, address: "https://current.invalid/away"),
        .edit(space: space.id, tab: pin.id, address: "https://saved.invalid/start"),
    ]
    for choice in choices {
        let current = freshSource()
        let menu =
            owner.map { PinMenu(scope: current.scope, owner: $0, tab: pin.id) }
            ?? PinMenu(scope: current.scope, macSource: source, tab: pin.id)
        defer { menu.retire() }
        try send(Data(menu.session.uuidString.utf8))
        try send(menu.present(current))
        guard let line = readLine() else { return false }
        let bytes = Data(line.utf8)
        guard menu.resolve(bytes, current: current) == choice else { return false }
        if case .edit(_, let tab, _) = choice {
            let opening = freshSource()
            guard let editor = menu.takeEditor(opening), menu.takeEditor(opening) == nil,
                try checkPinEditor(editor, opening, tab, retry: owner != nil)
            else { return false }
        }
        guard menu.resolve(bytes, current: current) == nil else { return false }
    }
    let opening = freshSource()
    typealias SiteMenu = DesktopWebsiteProfileMenu
    let site =
        owner.map { SiteMenu(scope: opening.scope, owner: $0, tab: pin.id) }
        ?? SiteMenu(scope: opening.scope, macSource: source, tab: pin.id)
    defer { site.retire() }
    try send(Data(site.session.uuidString.utf8))
    try send(site.present(opening))
    guard let line = readLine() else { return false }
    let request = Data(line.utf8)
    let expected = SiteMenu.Effect.choose(
        space: space.id, tab: pin.id, host: "current.invalid", expected: nil, profile: workspace.profiles[1].id)
    guard site.resolve(request, current: opening) == expected, site.resolve(request, current: opening) == nil else {
        return false
    }
    typealias Move = DesktopMoveMenu
    guard workspace.spaces.count == 2, workspace.spaces[0].name == space.name else { return false }
    let moves: [Move.Effect] = [
        .move(space: space.id, tab: pin.id, destination: workspace.spaces[0].id),
        .newSpace(space: space.id, tab: pin.id),
    ]
    for move in moves {
        let invocation = freshSource()
        let menu =
            owner.map { Move(scope: invocation.scope, owner: $0, tab: pin.id) }
            ?? Move(scope: invocation.scope, macSource: source, tab: pin.id)
        defer { menu.retire() }
        try send(Data(menu.session.uuidString.utf8))
        try send(menu.present(invocation))
        guard let input = readLine() else { return false }
        let action = Data(input.utf8)
        guard menu.resolve(action, current: invocation) == move, menu.resolve(action, current: invocation) == nil else {
            return false
        }
    }
    guard try checkGlancePromotion(window, source, workspace, owner) else { return false }
    let after = owner?.snapshot ?? workspace
    return after.selectedSpaceID == workspace.selectedSpaceID && after.spaces == workspace.spaces
        && after.websiteProfiles == workspace.websiteProfiles
}

private func checkGlancePromotion(
    _ window: UUID, _ source: UUID, _ workspace: Workspace, _ owner: DesktopWorkspace?
) throws -> Bool {
    typealias Promotion = DesktopGlancePromotion
    guard let current = workspace.spaces.first, current.id == workspace.selectedSpaceID,
        let other = workspace.spaces.last, other.name == current.name,
        current.id != other.id, current.profileID == other.profileID,
        let url = URL(string: "https://glance.invalid/synthetic")
    else { return false }
    let page = UUID()
    let glance: UUID
    if let owner {
        guard
            let id = owner.beginGlance(
                from: nil, profile: current.profileID, page: page, independent: true, externalURL: url),
            owner.glances.update(id, page: page, navigation: .init(url: url, title: "Synthetic"))
        else { return false }
        glance = id
    } else {
        glance = UUID()
    }
    defer { if let owner { precondition(owner.glances.discard(glance, page: page)) } }
    for (index, destination) in [current.id, other.id, current.id, other.id].enumerated() {
        let scope = DesktopSpaceAccess.Scope(
            window: owner?.primaryWindowID ?? window, space: current.id, generation: UUID())
        let opening = Promotion.Source(
            scope: scope, admitted: true,
            availability: owner == nil
                ? .macOS(
                    source: source, revision: 1, workspace: workspace, isPrivate: false,
                    accessible: Set(workspace.profiles.map(\.id))) : .windows,
            glance: glance, page: page, profile: current.profileID, url: url, navigation: 1, enabled: true)
        if index >= 2 {
            typealias Header = DesktopGlanceHeader
            let edit = index == 2
            let live = Header.Source(
                promotion: opening, security: edit ? .secure : .warning, canEdit: edit, prompt: false)
            let header =
                owner.map { Header(scope: scope, owner: $0, glance: glance, page: page) }
                ?? Header(scope: scope, macSource: source, glance: glance, page: page)
            defer { header.retire() }
            try send(Data(scope.window.uuidString.utf8))
            try send(Data(header.session.uuidString.utf8))
            try send(header.present(live))
            guard let line = readLine() else { return false }
            let action = Data(line.utf8)
            let expected: Header.Effect =
                edit
                ? .edit(glance: glance, page: page)
                : .promote(.adopt(glance: glance, page: page, space: destination))
            guard header.resolve(action, current: live) == expected, header.resolve(action, current: live) == nil
            else { return false }
            continue
        }
        let view =
            owner.map { Promotion(scope: scope, owner: $0, glance: glance, page: page) }
            ?? Promotion(scope: scope, macSource: source, glance: glance, page: page)
        defer { view.retire() }
        try send(Data(view.session.uuidString.utf8))
        try send(view.present(opening))
        guard let line = readLine() else { return false }
        let action = Data(line.utf8)
        guard view.resolve(action, current: opening) == .adopt(glance: glance, page: page, space: destination),
            view.resolve(action, current: opening) == nil
        else { return false }
    }
    return true
}

private func checkPinEditor(
    _ editor: DesktopPinnedURLEditor, _ current: DesktopSpaceAccess.Source, _ tab: UUID, retry: Bool
) throws -> Bool {
    typealias Editor = DesktopPinnedURLEditor
    defer { editor.retire() }
    let save = Editor.Effect.save(space: current.scope.space, tab: tab, address: "https://edited.invalid/path")
    try send(Data(editor.session.uuidString.utf8))
    return try checkNameForm(
        saves: [save], cancel: .cancel, retry: retry,
        present: { editor.present(current, failedSave: $0) },
        validate: { editor.validate(revision: $0.revision, name: $0.name, current: current) },
        resolve: { editor.resolve($0, current: current) }, withdraw: { false })
}

private func checkSpaceItem(
    _ owner: DesktopWorkspace?, _ source: UUID, _ current: DesktopSpaceProfileMenu.Source,
    _ kind: DesktopSpaceItemEditor.Kind
) throws -> Bool {
    typealias Editor = DesktopSpaceItemEditor
    let editor =
        owner.map { Editor(scope: current.scope, owner: $0, kind: kind) }
        ?? Editor(scope: current.scope, macSource: source, kind: kind)
    defer { editor.retire() }
    let save: Editor.Effect
    switch kind {
    case .assignedProfile:
        save = .assignedProfile(
            space: current.scope.space, name: "Atlas", icon: owner == nil ? "person.crop.circle.fill" : nil)
    case .folder:
        save = .folder(space: current.scope.space, name: "Atlas")
    }
    try send(Data(editor.session.uuidString.utf8))
    return try checkNameForm(
        saves: [save], cancel: .cancel, retry: owner != nil,
        present: { editor.present(current, failedSave: $0) },
        validate: { editor.validate(revision: $0.revision, name: $0.name, current: current) },
        resolve: { editor.resolve($0, current: current) }, withdraw: { false })
}

private struct NameEdit: Decodable {
    let preset: Int?
    let emoji: String?
    let revision: UInt64
    let name: String
    let selected: Int?
    let newName: String?
}

private func checkNameForm<Effect: Equatable>(
    saves: [Effect], cancel: Effect, retry: Bool = true, normalize: ((String) -> String)? = nil,
    present: (Data?) -> Data?, validate: (NameEdit) -> UInt64?,
    resolve: (Data) -> Effect?, withdraw: () -> Bool
) throws -> Bool {
    var submission: Data?
    for expected in saves + (retry ? [cancel] : []) {
        try send(present(submission))
        while true {
            guard let line = readLine() else { return false }
            if line == "withdraw" {
                guard expected == cancel, withdraw() else { return false }
                try send(Data("retired".utf8))
                return true
            }
            let bytes = Data(line.utf8)
            if let normalize, line.first == "\"" {
                let raw = try JSONDecoder().decode(String.self, from: bytes)
                try send(JSONEncoder().encode(normalize(raw)))
                continue
            }
            if line.hasPrefix("{") {
                let input = try JSONDecoder().decode(NameEdit.self, from: bytes)
                try send(JSONEncoder().encode(validate(input)))
                continue
            }
            guard resolve(bytes) == expected, resolve(bytes) == nil else { return false }
            submission = bytes
            break
        }
    }
    return true
}

// Reuse the same Settings window and synthetic stores. OS commands stop at typed effects.
private func checkPanes(
    _ navigation: Navigation, _ host: Navigation.Host, owner: DesktopWorkspace?, source: UUID,
    workspace initial: Workspace, facts: () -> General.Facts
) throws -> Bool {
    var workspace = initial
    typealias Links = DesktopLinksPresentation
    typealias Profiles = DesktopProfilePresentation
    typealias ProfilePane = DesktopProfilePane
    typealias Autofill = DesktopAutofillPresentation
    typealias Shortcuts = DesktopShortcutPresentation
    typealias Protection = DesktopProtectionPresentation
    let sidebar = DesktopSettingsTransfer(navigation)
    let general =
        owner.map { General(navigation: navigation, owner: $0) }
        ?? General(navigation: navigation, macSource: source)
    let links =
        owner.map { Links(navigation: navigation, owner: $0) }
        ?? Links(navigation: navigation, macSource: source)
    let profiles =
        owner.map { ProfilePane(navigation: navigation, owner: $0) }
        ?? ProfilePane(navigation: navigation, macSource: source)
    let autofill =
        owner.map { Autofill(navigation: navigation, owner: $0) }
        ?? Autofill(navigation: navigation, macSource: source)
    let shortcuts =
        owner.map { Shortcuts(navigation: navigation, owner: $0) }
        ?? Shortcuts(navigation: navigation, macSource: source)
    let protection =
        owner.map { Protection(navigation: navigation, owner: $0) }
        ?? Protection(navigation: navigation, macSource: source)
    defer {
        protection.retire()
        shortcuts.retire()
        autofill.retire()
        profiles.retire()
        sidebar.retire()
        general.retire()
        links.retire()
    }
    for id in [
        sidebar.session, general.startupSession, general.sidebarSession, general.switcherSession, links.session,
        profiles.session, autofill.session, shortcuts.session, protection.session, profiles.pickerSession,
    ] {
        try send(Data(id.uuidString.utf8))
    }
    func rows() throws {
        try send(sidebar.presentCurrent(from: navigation.snapshot.scope, current: host, admitted: true))
    }
    func publishGeneral() throws -> Bool {
        try rows()
        guard
            let frame = general.present(
                from: navigation.snapshot.scope, current: host, admitted: true, facts: facts())
        else { return false }
        try send(frame.startup)
        try send(frame.sidebar)
        try send(frame.switcher)
        return true
    }
    func select(_ section: SettingsSection) -> Bool {
        guard let line = readLine() else { return false }
        let bytes = Data(line.utf8)
        return sidebar.perform(bytes, current: host, admitted: true)
            && navigation.snapshot.pane == .section(section)
            && !sidebar.perform(bytes, current: host, admitted: true)
    }
    guard try publishGeneral(), select(.links) else { return false }
    general.retire()
    let scope = navigation.snapshot.scope
    let actions: [Links.Effect] = [.openGlance, .archive(24), .hover(.option), .shift(false), .websites, .traffic]
    for (index, expected) in actions.enumerated() {
        try rows()
        let availability: Links.Availability =
            owner != nil
            ? .windows(capabilities: [.all, .websites, .traffic], shortcut: "Ctrl+G", canEnableGlobal: true)
            : .macOS(
                .init(
                    scope: scope, source: source, revision: UInt64(index + 1),
                    preferences: workspace.preferences ?? .init()),
                capabilities: [.all, .websites, .traffic], shortcut: "⌘G")
        try send(links.present(from: scope, current: host, admitted: true, availability: availability))
        guard let line = readLine() else { return false }
        let bytes = Data(line.utf8)
        guard let effect = links.resolve(bytes, current: host, admitted: true, availability: availability),
            effect == expected,
            links.resolve(bytes, current: host, admitted: true, availability: availability) == nil
        else { return false }
        if case .websites = effect {
            guard try checkWebsiteRules(navigation, host, owner: owner, source: source, workspace: &workspace)
            else { return false }
        }
        if case .traffic = effect {
            guard try checkTraffic(navigation, host, owner: owner, source: source, workspace: &workspace)
            else { return false }
        }
        if case .shift(let enabled) = effect {
            if let owner {
                guard
                    setDesktopBrowserPreference(
                        Unmanaged.passUnretained(owner).toOpaque(), 1, enabled ? 1 : 0, nil) == 0
                else { return false }
            } else {
                guard workspace.updateBrowserPreferences({ $0.quickViewShiftClick = enabled }) != nil else {
                    return false
                }
            }
        }
    }
    try rows()
    let availability: Links.Availability =
        owner != nil
        ? .windows(capabilities: .shift, shortcut: nil, canEnableGlobal: false)
        : .macOS(
            .init(
                scope: scope, source: source, revision: UInt64(actions.count + 1),
                preferences: workspace.preferences ?? .init()),
            capabilities: .shift, shortcut: nil)
    try send(links.present(from: scope, current: host, admitted: true, availability: availability))
    guard (owner?.snapshot?.preferences ?? workspace.preferences)?.quickViewShiftClick == false,
        select(.general), !links.isCurrent(current: host, admitted: true, availability: availability)
    else { return false }
    links.retire()
    guard try publishGeneral(), readLine() == "links verified", select(.profiles),
        let profile = workspace.profiles.first?.id
    else { return false }
    general.retire()
    guard let catalog = SearchProvider(name: "Catalog", queryURL: "https://catalog.invalid/?q={query}"),
        let index = SearchProvider(name: "Index", queryURL: "https://index.invalid/{query}")
    else { return false }
    func seed(_ value: inout Workspace) {
        precondition(value.updateProfilePreferences(profile) { $0.searchProviders = [catalog, index] })
    }
    if let owner { try owner.mutate { seed(&$0) } } else { seed(&workspace) }
    let model = owner?.snapshot ?? workspace
    guard model.profiles.count == 2, model.profiles[0].name == model.profiles[1].name else { return false }
    var selected = Profiles.Selection(profile: profile, generation: UUID())
    let target = navigation.snapshot.scope
    let first = UUID()
    let second = UUID()
    func profileState(_ step: UInt64) -> ProfilePane.Availability {
        let engine = Profiles.Engine(
            selection: selected, revision: step, ask: step > 2,
            folder: selected.profile == profile ? "Downloads" : "Other location", pages: true,
            search: .init(
                selection: selected, revision: 100 + step,
                providers: [.init(key: first, name: "Local"), .init(key: second, name: "Reference")],
                selected: step > 4 ? second : first, suggestions: step > 5, manage: true), customProviders: step >= 7)
        let body: Profiles.Availability =
            owner != nil
            ? .windows(selection: selected, engine: engine)
            : .macOS(
                .init(
                    scope: target, source: source, revision: step, workspace: model,
                    profile: selected.profile, accessible: true), selection: selected, engine: engine)
        return .init(body: body, accessible: Set(model.profiles.map(\.id)))
    }
    func publishProfiles(_ state: ProfilePane.Availability, reset: Bool = false) throws {
        try rows()
        guard
            let pair = profiles.present(
                from: target, current: host, admitted: true, availability: state, resetProviderDraft: reset)
        else { throw CocoaError(.fileWriteUnknown) }
        try send(pair.picker)
        try send(pair.body)
    }
    func destination(_ step: UInt64) -> Profiles.Target {
        .init(selection: selected, engineRevision: step)
    }
    let requests: [Profiles.Effect] = [
        .chooseFolder(destination(1)), .ask(destination(2), true), .page(destination(3), .privacy),
        .engine(destination(104), second), .suggestions(destination(105), true), .page(destination(106), .search),
        .confirmRemoveProvider(destination(7), index.id),
    ]
    for (index, request) in requests.enumerated() {
        let state = profileState(UInt64(index + 1))
        try publishProfiles(state)
        guard let line = readLine() else { return false }
        let bytes = Data(line.utf8)
        guard profiles.resolve(bytes, current: host, admitted: true, availability: state) == .body(request),
            profiles.resolve(bytes, current: host, admitted: true, availability: state) == nil
        else { return false }
        if case .confirmRemoveProvider(let target, let provider) = request {
            guard let dialog = profiles.providerRemoval else { return false }
            defer { dialog.retire() }
            try send(Data(dialog.session.uuidString.utf8))
            try send(dialog.present(current: host, admitted: true, availability: state))
            guard let response = readLine() else { return false }
            let reply = Data(response.utf8)
            guard
                dialog.resolve(reply, current: host, admitted: true, availability: state) == .remove(target, provider),
                dialog.resolve(reply, current: host, admitted: true, availability: state) == nil
            else { return false }
        }
    }
    var entry = profileState(UInt64(requests.count + 1))
    try publishProfiles(entry)
    struct ProviderInput: Decodable {
        let revision: UInt64
        let name, queryURL: String
    }
    struct ProviderCheck: Encodable {
        let token: UInt64
        let duplicate: Bool
    }
    while true {
        guard let line = readLine() else { return false }
        let data = Data(line.utf8)
        if line == "refresh provider" {
            guard profiles.revision == 8 else { return false }
            entry = profileState(9)
            try publishProfiles(entry)
            continue
        }
        if line.hasPrefix("{") {
            let input = try JSONDecoder().decode(ProviderInput.self, from: data)
            let result = profiles.validateProvider(
                input.name, queryURL: input.queryURL, revision: input.revision,
                current: host, admitted: true, availability: entry)
            try send(JSONEncoder().encode(result.map { ProviderCheck(token: $0.token, duplicate: $0.duplicate) }))
            continue
        }
        guard
            case .body(.addProvider(let target, let provider)) = profiles.resolve(
                data, current: host, admitted: true, availability: entry),
            target == destination(9), provider.name == "Atlas",
            provider.queryURL == "https://atlas.invalid/?q={query}",
            profiles.resolve(data, current: host, admitted: true, availability: entry) == nil
        else { return false }
        break
    }
    func headerRequest(_ revision: UInt64) throws -> DesktopProfilePicker.Effect? {
        let state = profileState(revision)
        try publishProfiles(state, reset: revision == 10)
        guard let line = readLine() else { return nil }
        let bytes = Data(line.utf8)
        guard
            case .picker(let action) = profiles.resolve(
                bytes, current: host, admitted: true, availability: state),
            profiles.resolve(bytes, current: host, admitted: true, availability: state) == nil
        else { return nil }
        return action
    }
    let initialGeneration = selected.generation
    for (revision, expected) in [(10, model.profiles[1].id), (11, profile)] {
        guard case .select(let next) = try headerRequest(UInt64(revision)),
            next.profile == expected, next.generation != selected.generation, next.generation != initialGeneration
        else { return false }
        selected = next
    }
    guard try headerRequest(12) == .confirmRemove(selected),
        try checkProfileRemoval(
            navigation, host, owner: owner, source: source, workspace: model, selected: selected)
    else { return false }
    for (revision, mode) in [(13, DesktopProfileEditor.Mode.create), (14, .edit)] {
        let expected: DesktopProfilePicker.Effect = mode == .create ? .create(selected) : .edit(selected)
        guard try headerRequest(UInt64(revision)) == expected,
            try checkProfileEditor(
                navigation, host, owner: owner, source: source, workspace: model, selected: selected, mode: mode)
        else { return false }
    }
    guard
        try checkProfileEditor(
            navigation, host, owner: owner, source: source, workspace: model, selected: selected, mode: .create,
            icons: true),
        try checkProfileEditor(
            navigation, host, owner: owner, source: source, workspace: model, selected: selected, mode: .create,
            emoji: true)
    else { return false }
    for icons in [false, true] {
        guard
            try checkSpaceCreation(
                window: target.window, owner: owner, source: source, workspace: model, selected: selected, icons: icons)
        else { return false }
    }
    guard try checkSpaceProfile(window: target.window, owner: owner, source: source, workspace: model) else {
        return false
    }
    let state = profileState(15)
    try publishProfiles(state)
    guard select(.autofill), !profiles.isCurrent(current: host, admitted: true, availability: state) else {
        return false
    }
    profiles.retire()
    let chosen = Autofill.Selection(profile: profile, generation: UUID())
    let formScope = navigation.snapshot.scope
    func formState(_ step: UInt64) -> Autofill.Availability {
        let engine = Autofill.Engine(
            selection: chosen, revision: step,
            preferences: .init([
                "passwordSuggestions": step == 1, "offerToSavePasswords": false,
                "automaticSignIn": true, "fillAddresses": false, "fillPaymentMethods": false,
                "managedAutofillSettings": ["fillAddresses"],
            ]), hasEngine: true, pending: false, canOpenPages: true)
        if owner != nil { return .windows(selection: chosen, engine: engine) }
        return .macOS(
            .init(
                scope: formScope, source: source, revision: step, workspace: workspace,
                profile: profile, accessible: true), selection: chosen, engine: engine)
    }
    let form = formState(1)
    try rows()
    try send(autofill.present(from: formScope, current: host, admitted: true, availability: form))
    guard let line = readLine() else { return false }
    let action = Data(line.utf8)
    let change = Autofill.Effect.set(.init(selection: chosen, engineRevision: 1), .passwordSuggestions, false)
    guard autofill.resolve(action, current: host, admitted: true, availability: form) == change,
        autofill.resolve(action, current: host, admitted: true, availability: form) == nil
    else { return false }
    let pages: [DesktopProfileSettingsPage] = [.passwords, .addresses, .payments]
    for (offset, page) in pages.enumerated() {
        let revision = UInt64(offset + 2)
        let state = formState(revision)
        try rows()
        try send(autofill.present(from: formScope, current: host, admitted: true, availability: state))
        guard let request = readLine() else { return false }
        let wire = Data(request.utf8)
        let target = Autofill.Target(selection: chosen, engineRevision: revision)
        guard autofill.resolve(wire, current: host, admitted: true, availability: state) == .page(target, page),
            autofill.resolve(wire, current: host, admitted: true, availability: state) == nil
        else { return false }
    }
    let updated = formState(5)
    try rows()
    try send(autofill.present(from: formScope, current: host, admitted: true, availability: updated))
    guard select(.general), !autofill.isCurrent(current: host, admitted: true, availability: updated) else {
        return false
    }
    autofill.retire()
    guard try publishGeneral(), readLine() == "profiles verified", select(.shortcuts) else { return false }
    general.retire()
    let scopeKeys = navigation.snapshot.scope
    let title = "New Tab…"
    let key = ShortcutBinding("t", modifiers: ShortcutBinding.command)
    let effects: [Shortcuts.Effect] = [.record(.newTab), .disable(.newTab), .reset(.newTab), .resetAll]
    for (index, expected) in effects.enumerated() {
        // Demonstrate a disabled override in disposable data. Never capture input or edit a host preference.
        if index == 2 {
            let disabled = [BrowserCommand.newTab.rawValue: ShortcutOverride(binding: nil)]
            if let owner {
                try owner.mutate { $0.setShortcutOverrides(disabled, for: .windows) }
            } else {
                workspace.setShortcutOverrides(disabled, for: .macOS)
            }
        }
        let mac: Shortcuts.Mac? =
            owner != nil
            ? nil
            : .init(
                scope: scopeKeys, source: source, revision: UInt64(index + 1), workspace: workspace,
                bindings: [.newTab: index < 2 ? [key] : []], available: [.newTab], display: [key: "⌘T"])
        try rows()
        try send(shortcuts.present(from: scopeKeys, current: host, admitted: true, query: title, mac: mac))
        guard let reply = readLine() else { return false }
        let request = Data(reply.utf8)
        guard shortcuts.resolve(request, current: host, admitted: true, query: title, mac: mac) == expected,
            shortcuts.resolve(request, current: host, admitted: true, query: title, mac: mac) == nil
        else { return false }
        if expected == .resetAll {
            guard let dialog = shortcuts.resetConfirmation else { return false }
            defer { dialog.retire() }
            try send(Data(dialog.session.uuidString.utf8))
            try send(dialog.present(current: host, admitted: true, query: title, mac: mac))
            guard let response = readLine() else { return false }
            let answer = Data(response.utf8)
            guard dialog.resolve(answer, current: host, admitted: true, query: title, mac: mac) == .resetAll,
                dialog.resolve(answer, current: host, admitted: true, query: title, mac: mac) == nil
            else { return false }
        }
    }
    let mac: Shortcuts.Mac? =
        owner != nil
        ? nil
        : .init(
            scope: scopeKeys, source: source, revision: 5, workspace: workspace,
            bindings: [.newTab: []], available: [.newTab], display: [:])
    let missing = "unmatched-shortcut-fixture"
    try rows()
    try send(shortcuts.present(from: scopeKeys, current: host, admitted: true, query: missing, mac: mac))
    guard select(.general), !shortcuts.isCurrent(current: host, admitted: true, query: missing, mac: mac)
    else { return false }
    shortcuts.retire()
    guard try publishGeneral(), readLine() == "shortcuts verified", select(.privacy) else { return false }
    general.retire()
    let privacy = navigation.snapshot.scope
    func protectionState(_ revision: UInt64, enabled: Bool) -> Protection.Availability {
        if owner != nil { return .windows(enabled: enabled) }
        return .macFallback(
            .init(
                scope: privacy, source: source, revision: revision,
                preferences: workspace.preferences ?? .init()),
            enabled: enabled)
    }
    for (index, expected) in [Protection.Effect.ads(false), .trackers(false)].enumerated() {
        let current = protectionState(UInt64(index + 1), enabled: true)
        try rows()
        try send(protection.present(from: privacy, current: host, admitted: true, availability: current))
        guard let reply = readLine() else { return false }
        let request = Data(reply.utf8)
        guard protection.resolve(request, current: host, admitted: true, availability: current) == expected,
            protection.resolve(request, current: host, admitted: true, availability: current) == nil
        else { return false }
        // Reflect the requested value only in the disposable Settings fixture.
        func apply(_ workspace: inout Workspace) {
            precondition(
                workspace.updateBrowserPreferences {
                    switch expected {
                    case .ads(let value): $0.contentBlocking.blockAds = value
                    case .trackers(let value): $0.contentBlocking.blockTrackers = value
                    case .diagnostics, .retryDiagnostics, .exception, .addException, .duplicateException:
                        preconditionFailure("Unexpected protection request")
                    }
                } != nil)
        }
        if let owner {
            try owner.mutate { apply(&$0) }
        } else {
            apply(&workspace)
        }
    }
    // Apply typed effects only to the disposable workspace, using the same Lorica rule as the hosts.
    let site = "example.test"
    let child = "sub.example.test"
    func install(_ rule: SiteBlockingException) throws {
        func update(_ value: inout Workspace) {
            precondition(value.updateBrowserPreferences { $0.contentBlocking.replaceException(rule) } != nil)
        }
        if let owner { try owner.mutate { update(&$0) } } else { update(&workspace) }
    }
    try install(.init(host: child, allowTrackers: true))
    try install(.init(host: site, allowAds: true))
    let edits: [SiteBlockingException] = [
        .init(host: site, allowAds: true, allowTrackers: true),
        .init(host: site, allowTrackers: true),
        .init(host: site),
        .init(host: child),
    ]
    for (index, expected) in edits.enumerated() {
        let current = protectionState(UInt64(3 + index), enabled: true)
        try rows()
        try send(
            protection.present(
                from: privacy, current: host, admitted: true, availability: current, includeExceptions: true))
        guard let reply = readLine(), !reply.contains(site) else { return false }
        func resolve() -> Protection.Effect? {
            protection.resolve(
                Data(reply.utf8), current: host, admitted: true, availability: current, includeExceptions: true)
        }
        guard case .exception(let effect) = resolve(), effect == expected, resolve() == nil else { return false }
        try install(effect)
    }
    struct SiteDraft: Decodable {
        let revision: UInt64
        let text: String
    }
    // Foundation decodes the URL’s %25 zone separator before Lorica brackets the host.
    let newSite = SiteBlockingException(host: "[fe80::1%en_0]", allowAds: true, allowTrackers: true)
    for (index, expected) in [Protection.Effect.addException(newSite), .duplicateException].enumerated() {
        let current = protectionState(UInt64(7 + index), enabled: true)
        try rows()
        try send(
            protection.present(
                from: privacy, current: host, admitted: true, availability: current, includeExceptions: true))
        for invalid in (index == 0 ? [true, false] : [false]) {
            guard let input = readLine() else { return false }
            let draft = try JSONDecoder().decode(SiteDraft.self, from: Data(input.utf8))
            switch protection.validateSite(
                draft.text, revision: draft.revision, current: host, admitted: true, availability: current)
            {
            case .invalid where invalid: try send(Data("invalid".utf8))
            case .ready(let token) where !invalid: try send(Data(String(token).utf8))
            default: return false
            }
        }
        guard let reply = readLine(), !reply.contains(newSite.host) else { return false }
        func resolve() -> Protection.Effect? {
            protection.resolve(
                Data(reply.utf8), current: host, admitted: true, availability: current, includeExceptions: true)
        }
        guard resolve() == expected, resolve() == nil else { return false }
        if case .addException(let rule) = expected { try install(rule) }
    }
    let unavailable = protectionState(9, enabled: false)
    // Diagnostics has its own admission and never changes the synthetic workspace.
    for (index, expected) in [Protection.Effect.diagnostics(true), .retryDiagnostics].enumerated() {
        let retry = index == 1
        let diagnostics = Protection.Diagnostics(
            scope: privacy, source: owner?.primaryWindowID ?? source, revision: UInt64(index + 1), style: host,
            enabled: retry, paused: false, retry: retry, warning: retry ? "Try again" : nil)
        try rows()
        try send(
            protection.present(
                from: privacy, current: host, admitted: true, availability: unavailable, diagnostics: diagnostics))
        guard let reply = readLine() else { return false }
        let request = Data(reply.utf8)
        func resolve() -> Protection.Effect? {
            protection.resolve(
                request, current: host, admitted: true, availability: unavailable, diagnostics: diagnostics)
        }
        guard resolve() == expected, resolve() == nil else { return false }
    }
    try rows()
    try send(protection.present(from: privacy, current: host, admitted: true, availability: unavailable))
    guard select(.general), !protection.isCurrent(current: host, admitted: true, availability: unavailable)
    else { return false }
    protection.retire()
    guard try publishGeneral(), readLine() == "protection verified", select(.icon) else { return false }
    general.retire()
    return try checkIconPresets(navigation, host, owner: owner, source: source, workspace: workspace)
}

private func checkIconPresets(
    _ navigation: Navigation, _ host: Navigation.Host, owner: DesktopWorkspace?, source: UUID,
    workspace: Workspace
) throws -> Bool {
    typealias Icons = DesktopIconPresets
    let icons =
        owner.map { Icons(navigation: navigation, owner: $0) }
        ?? Icons(navigation: navigation, macSource: source)
    defer { icons.retire() }
    let scope = navigation.snapshot.scope
    let availability: Icons.Availability
    let expected: [Icons.Effect]
    if owner != nil {
        availability = .windows(
            enabled: true, readable: true, available: Set(AppIconPreset.allCases),
            artwork: [.ivory, .cobalt, .midnight])
        expected = [
            .preview(.cobalt), .preview(.ivory), .preview(.midnight),
            .apply(expected: .ivory, requested: .midnight), .preview(.cobalt),
        ]
    } else {
        availability = .mac(
            .init(scope: scope, source: source, revision: 1, preferences: workspace.preferences ?? .init()),
            enabled: true)
        expected = [.apply(expected: .ivory, requested: .cobalt)]
    }
    func publish() throws {
        try send(icons.present(from: scope, current: host, admitted: true, availability: availability))
    }
    try send(Data(icons.session.uuidString.utf8))
    for effect in expected {
        try publish()
        guard let line = readLine() else { return false }
        let request = Data(line.utf8)
        guard icons.resolve(request, current: host, admitted: true, availability: availability) == effect,
            icons.resolve(request, current: host, admitted: true, availability: availability) == nil
        else { return false }
    }
    // A proposal never changes the fixture. Dismiss the last Windows preview without applying it.
    try publish()
    guard readLine() == "dismiss icons" else { return false }
    icons.retire()
    try publish()
    guard readLine() == "icons verified",
        navigation.perform(.select(.general), from: scope, current: host, admitted: true)
    else { return false }
    return !icons.isCurrent(current: host, admitted: true, availability: availability)
}

private func mac() throws -> Bool {
    let window = UUID()
    let host = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    let navigation = Navigation(window: window, host: host)
    let demand = Demand(navigation)
    func context() -> Demand.Context {
        Demand.Context(scope: navigation.snapshot.scope, host: host, features: [], focus: .settings, admitted: true)
    }
    try send(Data(window.uuidString.utf8))
    let initial = demand.open(.menu, in: context())
    guard let session = demand.session else { return false }
    try send(Data(session.uuidString.utf8))
    try send(initial)
    try send(demand.edit("no-result-fixture", session: session, revision: 1, in: context()))
    try send(demand.edit("priv", session: session, revision: 2, in: context()))
    guard let pick = event(window, session, 3, "pick:1"),
        let effects = demand.perform(pick, in: context()),
        case .revealAfterLayout(let heading) = effects.last, heading.title == "Space VPN",
        demand.canReveal(heading, in: context()),
        navigation.snapshot.pane == .section(.privacy), demand.session == nil
    else { return false }

    let reopened = demand.open(.menu, in: context())
    guard let next = demand.session, next != session, demand.perform(pick, in: context()) == nil,
        !demand.canReveal(heading, in: context())
    else { return false }
    try send(Data(next.uuidString.utf8))
    try send(reopened)
    guard let back = event(window, next, 1, "back"), demand.perform(back, in: context()) != nil else { return false }
    guard navigation.snapshot.pane == .section(.general), demand.perform(back, in: context()) == nil,
        navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true)
    else { return false }

    let opened = demand.open(.menu, in: context())
    guard let group = demand.session else { return false }
    try send(Data(group.uuidString.utf8))
    try send(opened)
    try send(demand.edit("tab switcher", session: group, revision: 1, in: context()))
    guard let enter = event(window, group, 2, "enter"),
        let selection = demand.perform(enter, in: context()),
        case .revealAfterLayout(let target) = selection.last, demand.session == nil
    else { return false }
    let shown = try reveal(navigation, host) { titles, deliver in
        demand.completeLayout(
            target, pane: navigation.snapshot.pane, laidOutStaticTitles: titles, in: context(), deliver: deliver)
    }
    return shown && !demand.canReveal(target, in: context())
        && navigation.snapshot.pane == .section(.general)
}

private func windows() throws -> Bool {
    let window = UUID()
    let host = Navigation.Host.windows(siteTransparency: true)
    let navigation = Navigation(window: window, host: host)
    let transfer = DesktopSettingsSearchTransfer(navigation)
    try send(Data(window.uuidString.utf8))
    try send(Data(transfer.session.uuidString.utf8))
    for query in ["", "no-result-fixture", "priv"] {
        try send(transfer.refresh(query, from: navigation.snapshot.scope, current: host, features: [], admitted: true))
    }
    guard let enter = event(window, transfer.session, 3, "enter"),
        transfer.perform(enter, current: host, features: [], admitted: true) != nil,
        navigation.snapshot.pane == .section(.privacy),
        transfer.perform(enter, current: host, features: [], admitted: true) == nil
    else { return false }
    try send(transfer.refresh("", from: navigation.snapshot.scope, current: host, features: [], admitted: true))
    guard let back = event(window, transfer.session, 4, "back"),
        transfer.perform(back, current: host, features: [], admitted: true) != nil
    else {
        return false
    }
    guard navigation.snapshot.pane == .section(.general),
        transfer.perform(back, current: host, features: [], admitted: true) == nil,
        navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true)
    else { return false }
    let scope = navigation.snapshot.scope
    let features: Set<DesktopSettingsSearch.Feature> = [.general, .defaultApps, .fullURL, .tabSwitcher, .updates]
    try send(transfer.refresh("tab switcher", from: scope, current: host, features: [], admitted: true))
    try send(
        transfer.refresh(
            "tab switcher", from: scope, current: host, features: features, admitted: true))
    guard let pick = event(window, transfer.session, 6, "pick:0"),
        let selection = transfer.perform(
            pick, current: host, features: features, admitted: true),
        case .revealAfterLayout(let target) = selection.last, target.title == "Tab switcher"
    else { return false }
    guard navigation.snapshot.pane == .section(.general),
        transfer.canReveal(target, current: host, features: features, admitted: true),
        !transfer.canReveal(target, current: host, features: [], admitted: true)
    else { return false }
    try send(
        transfer.refresh(
            "", from: navigation.snapshot.scope, current: host, features: features,
            admitted: true))
    return try reveal(navigation, host) { titles, deliver in
        transfer.completeLayout(
            target, pane: navigation.snapshot.pane, laidOutStaticTitles: titles,
            current: host, features: features, admitted: true, deliver: deliver)
    }
}

private func checkTabIcon(
    _ workspace: DesktopSpaceAccess.Source, tab: UUID, store: UUID, owner: DesktopWorkspace?
) throws -> Bool {
    typealias Menu = DesktopTabMenu
    let windows = owner != nil
    let scope = workspace.scope
    let source = Menu.Source(
        workspace: workspace,
        host: windows
            ? .windows(row: 9, duplicate: true, window: 10, editing: .init(actions: 51, rename: 52))
            : .macOS(showWindow: true, editing: true))
    let revision = owner?.revision
    func save(_ icon: String?) -> DesktopTabIcon.Effect { .save(space: scope.space, tab: tab, icon: icon) }
    let paths: [[DesktopTabIcon.Effect]] =
        windows ? [[save("house.fill"), save(nil)], [save("👩🏽‍🚀")]] : [[save("💻")], [save(nil)], [save("👩🏽‍🚀")]]
    for saves in paths {
        let menu =
            owner.map { Menu(scope: scope, owner: $0, tab: tab) }
            ?? Menu(scope: scope, macSource: store, tab: tab)
        defer { menu.retire() }
        let action = Data("1|\(menu.session)|1|icon".utf8)
        guard menu.present(source) != nil,
            menu.resolve(action, current: source) == .icon(space: scope.space, tab: tab),
            let editor = menu.takeIcon(source), menu.takeIcon(source) == nil
        else { return false }
        defer { editor.retire() }
        try send(Data(editor.session.uuidString.utf8))
        guard
            try checkNameForm(
                saves: saves, cancel: .cancel, retry: false, normalize: editor.normalizeEmoji,
                present: { editor.present(source, failedSave: $0) },
                validate: {
                    guard let preset = $0.preset, let emoji = $0.emoji else { return nil }
                    return editor.validate(revision: $0.revision, preset: preset, emoji: emoji, current: source)
                },
                resolve: { editor.resolve($0, current: source) }, withdraw: { false }),
            owner?.revision == revision
        else { return false }
    }
    return true
}

// Exercise independent Quick View and icon grants from one synthetic web tab.
private func checkTabActions(windows: Bool) throws -> Bool {
    typealias Actions = DesktopQuickViewActions
    guard let url = URL(string: "https://quick.invalid/synthetic") else { return false }
    let tab = AvenTab(url: url)
    var model = Workspace()
    model.spaces[0].tabs = [tab]
    model.spaces[0].selectedTabID = tab.id
    let space = model.spaces[0]
    let store = UUID(), page = UUID()
    let sessions = AuxiliarySessions<ObjectIdentifier>()
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var owner: DesktopWorkspace?
    var created = false
    defer {
        owner = nil
        if created { try? FileManager.default.removeItem(at: file) }
    }
    let preview: UUID
    if windows {
        try JSONEncoder().encode(model).write(to: file, options: .withoutOverwriting)
        created = true
        owner = try DesktopWorkspace(path: file.path)
        guard let id = owner?.beginQuickView(source: tab.id, page: page, profile: space.profileID, in: nil)
        else { return false }
        preview = id
    } else {
        preview = UUID()
        guard sessions.register(preview, kind: .quickView(source: tab.id)) else { return false }
    }
    let scope = Actions.Scope(window: owner?.primaryWindowID ?? UUID(), space: space.id, generation: UUID())
    let live = Actions.Source(
        workspace: .init(
            scope: scope, admitted: true,
            availability: windows
                ? .windows
                : .macOS(
                    source: store, revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id)))),
        preview: preview, page: page, source: tab.id, profile: space.profileID, url: url,
        document: UUID(), interactive: true,
        host: windows
            ? .windows(bound: true, ready: true)
            : .macOS(
                lifecycle: sessions, networkSpace: space.id, visible: space.visibleTabIDs,
                shortcut: "Esc", escape: true, highlighted: false))
    var proposals: [Actions.Effect] = [
        .close(preview: preview, page: page), .maximize(preview: preview, page: page, space: space.id),
    ]
    if !windows { proposals.append(.split(preview: preview, page: page, source: tab.id)) }
    let revision = owner?.revision
    for proposal in proposals {
        let rail =
            owner.map { Actions(scope: scope, owner: $0, preview: preview, page: page) }
            ?? Actions(scope: scope, macSource: store, preview: preview, page: page)
        defer { rail.retire() }
        try send(Data(rail.session.uuidString.utf8))
        try send(rail.present(live))
        guard let line = readLine() else { return false }
        let input = Data(line.utf8)
        guard rail.resolve(input, current: live) == proposal, rail.resolve(input, current: live) == nil,
            owner?.revision == revision
        else { return false }
    }
    guard owner?.discardQuickView(id: preview, page: page, in: nil) ?? true else { return false }
    return try checkTabIcon(live.workspace, tab: tab.id, store: store, owner: owner)
}

private func checkSetup(_ style: DesktopSetupBlocking.Style) throws -> Bool {
    typealias Setup = DesktopSetupBlocking
    let scope = Setup.Scope(window: UUID(), opening: UUID(), style: style, profiles: [UUID()])
    let pane = Setup(scope: scope)
    defer { pane.retire() }
    var source = Setup.Source(
        scope: scope, revision: 1, admitted: true,
        page: style == .mac ? .mac(.blocking) : .windows(.blocking, available: true), draft: .init())
    source.draft.blockAds = true
    source.draft.blockTrackers = true
    try send(Data(scope.window.uuidString.utf8))
    try send(Data(pane.session.uuidString.utf8))
    for (suffix, expected) in [("setupAds|0", Setup.Proposal.ads(false)), ("setupTrackers|0", .trackers(false))] {
        try send(pane.present(source))
        guard let input = event(scope.window, pane.session, Int(pane.revision), suffix),
            let proposal = pane.resolve(input, current: source), proposal == expected,
            pane.resolve(input, current: source) == nil
        else { return false }
        switch proposal {
        case .ads(let value): source.draft.blockAds = value
        case .trackers(let value): source.draft.blockTrackers = value
        }
        source.revision += 1
    }
    try send(pane.present(source))
    return readLine() == "applied"
}

private func checkSetupDefault(_ style: DesktopSetupBlocking.Style) throws -> Bool {
    typealias Setup = DesktopSetupBlocking
    let scope = Setup.Scope(window: UUID(), opening: UUID(), style: style, profiles: [UUID()])
    let pane = DesktopSetupDefault(scope: scope)
    defer { pane.retire() }
    var source = Setup.Source(
        scope: scope, revision: 1, admitted: true,
        page: style == .mac ? .mac(.defaultBrowser) : .windows(.defaultBrowser, available: true), draft: .init())
    let initial: DesktopSetupDefault.Observation =
        style == .mac ? .mac(isDefault: false, available: true) : .windows(.neither)
    let expected: General.Effect = style == .mac ? .macMakeDefault : .windowsOpenDefaultApps
    try send(Data(scope.window.uuidString.utf8))
    try send(Data(pane.session.uuidString.utf8))
    try send(pane.present(source, observation: initial))
    guard let action = event(scope.window, pane.session, Int(pane.revision), "setupDefault|open"),
        pane.resolve(action, current: source, observation: initial) == expected,
        pane.resolve(action, current: source, observation: initial) == nil
    else { return false }
    if style == .windows {
        try send(pane.report(.launchFailed, session: pane.session, revision: 1, current: source, observation: initial))
        guard let retry = event(scope.window, pane.session, 2, "setupDefault|open"),
            pane.resolve(retry, current: source, observation: initial) == expected
        else { return false }
    }
    source.revision += 1
    try send(
        pane.present(source, observation: style == .mac ? .mac(isDefault: true, available: true) : .windows(.both)))
    return readLine() == "applied"
}

private func checkSetupSearch(_ style: DesktopSetupBlocking.Style) throws -> Bool {
    typealias Setup = DesktopSetupBlocking
    let scope = Setup.Scope(window: UUID(), opening: UUID(), style: style, profiles: [UUID()])
    let pane = DesktopSetupSearch(scope: scope)
    defer { pane.retire() }
    var source = Setup.Source(
        scope: scope, revision: 1, admitted: true,
        page: style == .mac ? .mac(.search) : .windows(.search, available: true), draft: .init())
    try send(Data(scope.window.uuidString.utf8))
    try send(Data(pane.session.uuidString.utf8))
    try send(pane.present(source))
    guard let action = event(scope.window, pane.session, 1, "setupSearch|2"),
        let engine = pane.resolve(action, current: source), engine == .bing,
        pane.resolve(action, current: source) == nil
    else { return false }
    source.draft.searchEngine = engine
    source.revision += 1
    try send(pane.present(source))
    return readLine() == "applied"
}

private func checkSetupNavigation(_ style: DesktopSetupBlocking.Style) throws -> Bool {
    typealias Setup = DesktopSetupBlocking
    typealias Navigation = DesktopSetupNavigation
    let mac = style == .mac
    let blocking: Setup.Page = mac ? .mac(.blocking) : .windows(.blocking, available: false)
    let browser: Setup.Page = mac ? .mac(.defaultBrowser) : .windows(.defaultBrowser, available: true)
    let search: Setup.Page = mac ? .mac(.search) : .windows(.search, available: true)
    let incomplete: Navigation.Observation = mac ? .mac(isDefault: false, available: true) : .windows(.https)
    let complete: Navigation.Observation = mac ? .mac(isDefault: true, available: true) : .windows(.both)
    let cases: [(Setup.Page, Navigation.Observation?, Navigation.Proposal)] = [
        (blocking, nil, .next), (browser, incomplete, .next), (browser, complete, .next),
        (search, nil, .back), (blocking, nil, .skip), (search, nil, .save),
    ]
    for (page, observation, expected) in cases {
        let scope = Setup.Scope(window: UUID(), opening: UUID(), style: style, profiles: [UUID()])
        let pane = Navigation(scope: scope)
        defer { pane.retire() }
        let source = Setup.Source(scope: scope, revision: 1, admitted: true, page: page, draft: .init())
        try send(Data(scope.window.uuidString.utf8))
        try send(Data(pane.session.uuidString.utf8))
        try send(pane.present(source, observation: observation))
        guard let action = event(scope.window, pane.session, 1, "setupNavigation|\(expected.rawValue)"),
            pane.resolve(action, current: source, observation: observation) == expected,
            pane.resolve(action, current: source, observation: observation) == nil,
            readLine() == "applied"
        else { return false }
    }
    return true
}

private func checkSetupSearchPage(_ style: DesktopSetupBlocking.Style) throws -> Bool {
    typealias Setup = DesktopSetupBlocking
    let scope = Setup.Scope(window: UUID(), opening: UUID(), style: style, profiles: [UUID()])
    let page = DesktopSetupPage(scope: scope, page: .search)
    defer { page.retire() }
    var source = Setup.Source(
        scope: scope, revision: 1, admitted: true,
        page: style == .mac ? .mac(.search) : .windows(.search, available: true), draft: .init())
    source.draft.searchEngine = .duckDuckGo
    try send(Data(scope.window.uuidString.utf8))
    try send(Data(page.bodySession.uuidString.utf8))
    try send(Data(page.navigationSession.uuidString.utf8))
    guard let initial = page.present(source) else { return false }
    try send(initial.body)
    try send(initial.navigation)
    guard let choice = event(scope.window, page.bodySession, 1, "setupSearch|2"),
        case .search(let engine) = page.resolve(choice, current: source), engine == .bing,
        readLine() == "applied"
    else { return false }
    source.draft.searchEngine = engine
    source.revision += 1
    guard let refreshed = page.present(source) else { return false }
    try send(refreshed.body)
    try send(refreshed.navigation)
    guard let save = event(scope.window, page.navigationSession, 2, "setupNavigation|save"),
        case .navigation(.save) = page.resolve(save, current: source),
        readLine() == "applied"
    else { return false }
    return true
}

private func checkSetupReady(_ style: DesktopSetupBlocking.Style) throws -> Bool {
    typealias Ready = DesktopSetupReady
    let profile = UUID()
    let scope = Ready.Scope(window: UUID(), opening: UUID(), style: style, profiles: [profile])
    let pane = Ready(scope: scope)
    defer { pane.retire() }
    var progress = OnboardingProgress()
    _ = progress.advance()
    let mac = style == .mac
    let observation: Ready.Observation =
        mac
        ? .mac(
            progress: progress, tourRequested: false, importOnly: false, pending: true,
            awaitingChoice: true, reporting: false, failure: nil)
        : .windows(page: .ready, profile: profile)
    let source = Ready.Source(scope: scope, revision: 1, admitted: true, observation: observation)
    try send(Data(scope.window.uuidString.utf8))
    try send(Data(pane.session.uuidString.utf8))
    let choices: [(String, Ready.Proposal)] = [("tour", .tour), ("finish", .finish)]
    for (suffix, proposal) in choices {
        try send(pane.present(source))
        guard let action = event(scope.window, pane.session, Int(pane.revision), "setupReady|\(suffix)"),
            pane.resolve(action, current: source) == proposal, pane.resolve(action, current: source) == nil,
            readLine() == "applied"
        else { return false }
    }
    return true
}

private func checkSetupTour(_ style: DesktopSetupBlocking.Style, replay: Bool = false) throws -> Bool {
    typealias Tour = DesktopSetupTour
    let profile = UUID()
    let scope = Tour.Scope(window: UUID(), opening: UUID(), style: style, profiles: replay ? [] : [profile])
    let pane = Tour(scope: scope)
    defer { pane.retire() }
    var progress = OnboardingProgress()
    try send(Data(scope.window.uuidString.utf8))
    try send(Data(pane.session.uuidString.utf8))
    let pages: [DesktopOnboarding.Page] = [.spaces, .pins, .commandBar, .splits, .glance]
    for (index, page) in pages.enumerated() {
        _ = progress.advance()
        let observation: Tour.Observation =
            style == .mac
            ? .mac(
                progress: progress, tourRequested: true, importOnly: false, pending: true,
                shortcut: page == .commandBar ? "⌘T" : nil)
            : .windows(page: page, profile: replay ? nil : profile, replay: replay)
        let source = Tour.Source(scope: scope, revision: UInt64(index + 1), admitted: true, observation: observation)
        try send(pane.present(source))
        let last = style == .windows && page == .glance
        let suffix = last ? "finish" : "next"
        guard let action = event(scope.window, pane.session, Int(pane.revision), "setupTour|\(suffix)"),
            pane.resolve(action, current: source) == (last ? .finish : .next),
            pane.resolve(action, current: source) == nil, readLine() == "applied"
        else { return false }
    }
    return true
}

exit(
    (try? mac() && windows() && checkTabActions(windows: false) && checkTabActions(windows: true)
        && checkSetup(.mac) && checkSetup(.windows) && checkSetupDefault(.mac) && checkSetupDefault(.windows)
        && checkSetupSearch(.mac) && checkSetupSearch(.windows)
        && checkSetupNavigation(.mac) && checkSetupNavigation(.windows)
        && checkSetupSearchPage(.mac) && checkSetupSearchPage(.windows)
        && checkSetupReady(.mac) && checkSetupReady(.windows)
        && checkSetupTour(.mac) && checkSetupTour(.windows) && checkSetupTour(.windows, replay: true)) == true
        ? 0 : 1)
