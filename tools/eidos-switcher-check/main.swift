import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private typealias Host = DesktopSettingsNavigation.Host

private func send(_ frame: Data) throws {
    var line = frame
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
}

private func exchange(_ host: Host) throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let path = directory.appendingPathComponent("workspace.json")
    var workspace = Workspace()
    var expected = BrowserPreferences()
    expected.grain = 0.375
    workspace.preferences = expected
    try JSONEncoder().encode(workspace).write(to: path, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: path.path)
    let window = UUID()
    let navigation = DesktopSettingsNavigation(window: window, host: host)
    let group = DesktopTabSwitcherSettings(navigation: navigation, owner: owner)
    try send(Data(window.uuidString.utf8))
    try send(Data(group.session.uuidString.utf8))
    for step in 0...3 {
        guard let data = group.present(from: navigation.snapshot.scope, current: host, admitted: true)
        else { return false }
        try send(data)
        guard let line = readLine() else { return false }
        if step == 3 {
            group.retire()
            return line == "cleared"
        }
        let event = Data(line.utf8)
        guard try group.apply(event, current: host, admitted: true),
            try !group.apply(event, current: host, admitted: true)
        else { return false }
        switch step {
        case 0: expected.tabSwitcher.layout = .gallery
        case 1: expected.tabSwitcher.count = .seven
        default: expected.tabSwitcher.scope = .currentSpace
        }
        // Decode the saved snapshot without acquiring a second exclusive workspace lease.
        let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
        guard owner.snapshot?.preferences == expected, saved.preferences == expected else { return false }
    }
    return false
}

private let mac = Host.macOS(account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
private let host: Host = CommandLine.arguments.contains("--windows") ? .windows(siteTransparency: true) : mac
exit((try? exchange(host)) == true ? 0 : 1)
