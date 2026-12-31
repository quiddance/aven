import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private typealias Host = DesktopSettingsNavigation.Host
private typealias Startup = DesktopStartupSettings

private func send(_ bytes: Data) throws {
    var line = bytes
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
}

private func exchange(windows: Bool) throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let path = directory.appendingPathComponent("workspace.json")
    var workspace = Workspace()
    var expected = BrowserPreferences()
    expected.grain = 0.375
    workspace.preferences = expected
    let owner: DesktopWorkspace?
    if windows {
        try JSONEncoder().encode(workspace).write(to: path, options: .withoutOverwriting)
        owner = try DesktopWorkspace(path: path.path)
    } else {
        owner = nil
    }
    // Stand in for Mac AppStorage independently of the workspace and real user defaults.
    var warn = true
    let host: Host =
        windows
        ? .windows(siteTransparency: true)
        : .macOS(account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    let window = UUID()
    let navigation = DesktopSettingsNavigation(window: window, host: host)
    let group = Startup(navigation: navigation, owner: owner)
    try send(Data(window.uuidString.utf8))
    try send(Data(group.session.uuidString.utf8))
    for step in 0...2 {
        let state: Startup.Availability =
            windows
            ? .windows(canRestore: step < 2, canWarn: true)
            : .macOS(restore: workspace.preferences?.restoreSession == true, warn: warn)
        guard
            let frame = group.present(
                from: navigation.snapshot.scope, current: host, admitted: true, availability: state)
        else { return false }
        try send(frame)
        guard let line = readLine() else { return false }
        if step == 2 {
            group.retire()
            return line == "cleared"
        }
        let event = Data(line.utf8)
        guard let effect = group.resolve(event, current: host, admitted: true, availability: state),
            group.resolve(event, current: host, admitted: true, availability: state) == nil
        else { return false }
        if step == 0 { expected.restoreSession = false }
        if let owner {
            if step == 1 { expected.warnBeforeQuitting = false }
            guard effect == (step == 0 ? .windowsRestore(false) : .windowsWarn(false)) else { return false }
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            guard setDesktopBrowserPreference(handle, step == 0 ? 2 : 3, 0, nil) == 0 else { return false }
            let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
            guard owner.snapshot?.preferences == expected, saved.preferences == expected else { return false }
        } else {
            switch (step, effect) {
            case (0, .macRestore(let value)):
                guard workspace.updateBrowserPreferences({ $0.restoreSession = value }) != nil else { return false }
            case (1, .macWarn(let value)): warn = value
            default: return false
            }
            guard workspace.preferences == expected, warn == (step == 0) else { return false }
        }
    }
    return false
}

exit((try? exchange(windows: CommandLine.arguments.contains("--windows"))) == true ? 0 : 1)
