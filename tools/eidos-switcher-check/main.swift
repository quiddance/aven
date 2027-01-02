import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private typealias Navigation = DesktopSettingsNavigation
private typealias Group = DesktopTabSwitcherSettings

private func send(_ frame: Data) throws {
    var line = frame
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
}

private func exchange(
    _ navigation: Navigation, _ group: Group, initial: BrowserPreferences,
    present: () -> Data?, commit: (Data, BrowserPreferences) throws -> Bool
) throws -> Bool {
    var expected = initial
    try send(Data(navigation.snapshot.scope.window.uuidString.utf8))
    try send(Data(group.session.uuidString.utf8))
    for step in 0...3 {
        guard let data = present() else { return false }
        try send(data)
        guard let line = readLine() else { return false }
        switch step {
        case 0: expected.tabSwitcher.layout = .gallery
        case 1: expected.tabSwitcher.count = .seven
        case 2: expected.tabSwitcher.scope = .currentSpace
        default:
            group.retire()
            return line == "cleared"
        }
        guard try commit(Data(line.utf8), expected) else { return false }
    }
    return false
}

private func mac(_ initial: BrowserPreferences) throws -> Bool {
    var workspace = Workspace()
    workspace.preferences = initial
    let host = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    let navigation = Navigation(window: UUID(), host: host)
    let source = UUID()
    let group = Group(navigation: navigation, macSource: source)
    var revision: UInt64 = 0
    func snapshot() -> Group.MacSnapshot {
        Group.MacSnapshot(
            scope: navigation.snapshot.scope, source: source, revision: revision,
            value: (workspace.preferences ?? BrowserPreferences()).tabSwitcher)
    }
    return try exchange(navigation, group, initial: initial) {
        group.present(from: navigation.snapshot.scope, current: host, admitted: true, mac: snapshot())
    } commit: { event, expected in
        guard let next = group.resolveMac(event, current: host, admitted: true, mac: snapshot()),
            workspace.updateBrowserPreferences({ $0.tabSwitcher = next }) != nil
        else { return false }
        revision += 1
        return workspace.preferences == expected
            && group.resolveMac(event, current: host, admitted: true, mac: snapshot()) == nil
    }
}

private func windows(_ initial: BrowserPreferences) throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let path = directory.appendingPathComponent("workspace.json")
    var workspace = Workspace()
    workspace.preferences = initial
    try JSONEncoder().encode(workspace).write(to: path, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: path.path)
    let host = Navigation.Host.windows(siteTransparency: true)
    let navigation = Navigation(window: UUID(), host: host)
    let group = Group(navigation: navigation, owner: owner)
    return try exchange(navigation, group, initial: initial) {
        group.present(from: navigation.snapshot.scope, current: host, admitted: true)
    } commit: { event, expected in
        guard try group.apply(event, current: host, admitted: true),
            try !group.apply(event, current: host, admitted: true)
        else { return false }
        // Decode the saved snapshot without acquiring a second exclusive workspace lease.
        let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
        return owner.snapshot?.preferences == expected && saved.preferences == expected
    }
}

private var initial = BrowserPreferences()
initial.grain = 0.375
private let run = CommandLine.arguments.contains("--windows") ? windows : mac
exit((try? run(initial)) == true ? 0 : 1)
