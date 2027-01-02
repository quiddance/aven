import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

// Both peers know this synthetic draft. Only scoped edit and key markers come back.
private let draft = "https://command.invalid/"

// An empty query can keep its prompt while a failed history read recovers.
private func historyStatus(_ owner: DesktopWorkspace) throws -> Bool {
    guard let bar = DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: false) else {
        return false
    }
    let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: true, editorID: UUID())
    defer { transfer.retire() }
    for count in [-1, 0] {
        guard let request = bar.beginHistory(),
            bar.finishHistory(
                token: request.token, profile: request.profile, count: count, counted: false, read: { _ in nil }),
            bar.historyUnavailable == (count < 0), var frame = transfer.refresh()
        else { return false }
        frame.append(10)
        try FileHandle.standardOutput.write(contentsOf: frame)
    }
    return readLine() == "history verified"
}

private func exchange(provider: Bool) throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let path = directory.appendingPathComponent("workspace.json")
    var workspace = Workspace()
    if provider {
        guard let docs = SearchProvider(name: "Docs", queryURL: "https://docs.test/?q={query}") else { return false }
        var preferences = ProfilePreferences()
        preferences.searchProviders = [docs]
        workspace.profiles[0].preferences = preferences
    }
    let original = try JSONEncoder().encode(workspace)
    try original.write(to: path, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: path.path)
    if provider, try !historyStatus(owner) { return false }
    let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
    let root = DesktopWindowTransfer(owner: owner, window: state.windowID)
    guard let bar = DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: false),
        provider || bar.enableNewDocument()
    else { return false }

    let editorID = UUID()
    func present(_ revision: UInt64) throws -> UUID? {
        var frame = Data()
        guard
            root.present(
                state, find: nil, bar: bar, commandEditor: editorID,
                send: {
                    frame = $0; return true
                }),
            let payload = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
            let content = payload["content"] as? [String: Any],
            let commands = content["commands"] as? [String: Any],
            commands["revision"] as? UInt64 == revision,
            commands["generation"] as? UInt64 == revision - 1,
            let session = commands["session"] as? String, let id = UUID(uuidString: session),
            let rows = commands["state"] as? [String: Any]
        else { return nil }
        var data = try JSONSerialization.data(withJSONObject: rows)
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
        return id
    }

    guard let session = try present(1) else { return false }
    let issued = root.revision
    guard let marker = readLine() else { return false }
    let fields = marker.split(separator: "|", omittingEmptySubsequences: false)
    guard fields.count == 4, fields[3] == "edit", let source = UUID(uuidString: String(fields[0])),
        let revision = UInt64(fields[1]), let generation = UInt64(fields[2]),
        marker == "\(source.uuidString)|\(revision)|\(generation)|edit"
    else { return false }
    let edit = DesktopWindowTransfer.CommandEdit(
        root: root.root, window: state.windowID, space: state.spaceID, session: source, editorID: editorID,
        rootRevision: issued, revision: revision, generation: generation)
    let text = provider ? "Docs" : draft
    guard
        root.commitEdit(
            edit, draft: text, state: state, bar: bar,
            editor: {
                (
                    editorID,
                    .init(
                        generation: generation, draft: text, focused: true, composing: false, completionPending: false)
                )
            })
    else { return false }
    if provider {
        guard try present(2) == session else { return false }
        let event = DesktopCommandKeyboard(
            window: state.windowID, space: state.spaceID, rootRevision: root.revision, session: session,
            revision: 2, generation: generation, key: .tab, shift: false, control: false, alt: false, command: false)
        var admissions = 0
        var deliveries = 0
        var validProvider = true
        func tab(pending: Bool) -> Bool {
            root.submitKeyboard(
                event, state: state, bar: bar,
                editor: {
                    .init(
                        generation: generation, draft: "Docs", focused: true, composing: false,
                        completionPending: pending)
                },
                admit: { target in
                    admissions += 1
                    guard case .provider = target else { return false }
                    return true
                }
            ) { _, kind, _ in
                deliveries += 1
                validProvider = validProvider && kind == .provider
            }
        }
        for pending in [true, false] {
            guard readLine() == "\(session.uuidString)|2|1|tab" else { return false }
            let handled = tab(pending: pending)
            guard handled != pending, validProvider,
                admissions == (pending ? 0 : 1), deliveries == admissions,
                bar.providerName == (pending ? nil : "Docs")
            else { return false }
            try FileHandle.standardOutput.write(contentsOf: Data((handled ? "handled\n" : "pass\n").utf8))
        }
        guard !tab(pending: false), admissions == 1, deliveries == 1 else { return false }
        return try Data(contentsOf: path) == original
    }
    guard try present(2) == session, readLine() == "\(session.uuidString)|2|1|shift-return" else { return false }
    let event = DesktopCommandKeyboard(
        window: state.windowID, space: state.spaceID, rootRevision: root.revision, session: session,
        revision: 2, generation: generation, key: .enter, shift: true, control: false, alt: false, command: false)
    var deliveries = 0
    var valid = true
    func submit(_ composing: Bool) -> Bool {
        root.submitKeyboard(
            event, state: state, bar: bar,
            editor: {
                .init(
                    generation: generation, draft: draft, focused: true, composing: composing, completionPending: false)
            },
            admit: { $0 == .navigation }
        ) { target, kind, value in
            deliveries += 1
            valid = valid && target == .navigation && kind == .navigate && value == draft
        }
    }
    guard !submit(true), submit(false), !submit(false), valid, deliveries == 1 else { return false }
    return try Data(contentsOf: path) == original
}

// The Rust peer runs Shift-Return, Mac Tab and Windows Tab with separate openings.
private func run() throws -> Bool {
    guard try exchange(provider: false) else { return false }
    #if os(macOS) || os(Windows)
        return try exchange(provider: true) && exchange(provider: true)
    #else
        return true
    #endif
}
exit((try? run()) == true ? 0 : 1)
