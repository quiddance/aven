import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

// Both peers know this synthetic draft. Only edit markers and modifier facts come back.
private let draft = "https://command.invalid/"

private func exchange() throws -> Bool {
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
    guard let bar = DesktopCommandBar(workspace: owner, editCurrent: false, addingSplit: false),
        bar.enableNewDocument()
    else { return false }

    func present(_ revision: UInt64) throws -> UUID? {
        var frame = Data()
        guard
            root.present(
                state, find: nil, bar: bar,
                send: {
                    frame = $0; return true
                }),
            let payload = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
            let content = payload["content"] as? [String: Any],
            let commands = content["commands"] as? [String: Any],
            commands["revision"] as? UInt64 == revision,
            let session = commands["session"] as? String, let id = UUID(uuidString: session),
            let rows = commands["state"] as? [String: Any]
        else { return nil }
        var data = try JSONSerialization.data(withJSONObject: rows)
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
        return id
    }

    guard let session = try present(1), readLine() == "\(session.uuidString)|1|1|edit" else { return false }
    bar.setQuery(draft)
    guard try present(2) == session, readLine() == "\(session.uuidString)|2|1|shift-return" else { return false }
    let event = DesktopCommandKeyboard(
        window: state.windowID, space: state.spaceID, rootRevision: root.revision, session: session,
        revision: 2, generation: 1, key: .enter, shift: true, control: false, alt: false, command: false)
    var deliveries = 0
    var valid = true
    func submit(_ composing: Bool) -> Bool {
        root.submitKeyboard(
            event, state: state, bar: bar,
            editor: {
                .init(generation: 1, draft: draft, focused: true, composing: composing, completionPending: false)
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

exit((try? exchange()) == true ? 0 : 1)
