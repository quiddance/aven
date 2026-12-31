import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private typealias Host = DesktopSettingsNavigation.Host
private typealias Startup = DesktopStartupSettings
private typealias Sidebar = DesktopSidebarSettings

private func send(_ bytes: Data) throws {
    var line = bytes
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
}

private func sidebar(
    _ navigation: DesktopSettingsNavigation, _ host: Host, _ owner: DesktopWorkspace?, _ path: URL,
    workspace: inout Workspace, preferences: BrowserPreferences
) throws -> Bool {
    let source = UUID()
    let sidebar =
        owner.map { Sidebar(navigation: navigation, owner: $0) }
        ?? Sidebar(navigation: navigation, macSource: source)
    try send(Data(sidebar.session.uuidString.utf8))
    var expected = preferences
    for step in 0...2 {
        let scope = navigation.snapshot.scope
        let availability: Sidebar.Availability =
            owner != nil
            ? .windows(canPosition: step != 1, canFullURL: step != 2)
            : .macOS(
                .init(
                    scope: scope, source: source, revision: UInt64(step + 1),
                    position: workspace.sidebarPosition ?? .left,
                    fullURL: workspace.preferences?.showFullURL == true))
        if step == 1 {
            let absent: Sidebar.Availability = .windows(canPosition: false, canFullURL: false)
            guard
                sidebar.present(
                    from: scope, current: host, admitted: owner != nil,
                    availability: owner == nil ? availability : absent
                ) == nil, sidebar.revision == 2
            else { return false }
            try send(Data())
        }
        guard let frame = sidebar.present(from: scope, current: host, admitted: true, availability: availability)
        else { return false }
        try send(frame)
        guard let line = readLine() else { return false }
        if step == 2 {
            sidebar.retire()
            return line == "cleared"
        }
        let bytes = Data(line.utf8)
        guard let effect = sidebar.resolve(bytes, current: host, admitted: true, availability: availability),
            effect == (step == 0 ? .position(.right) : .fullURL(true)),
            sidebar.resolve(bytes, current: host, admitted: true, availability: availability) == nil
        else { return false }
        if step == 1 { expected.showFullURL = true }
        if let owner {
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            switch effect {
            case .position(let side):
                var status: Int32 = -1
                _ = applyWorkspace(handle, Action.setSidebarPosition.rawValue, "", side.rawValue, "", &status, nil)
                guard status == 0 else { return false }
            case .fullURL(let value):
                guard setDesktopBrowserPreference(handle, 0, value ? 1 : 0, nil) == 0 else { return false }
            }
            let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
            guard saved.sidebarPosition == .right, saved.preferences == expected,
                owner.snapshot?.sidebarPosition == .right, owner.snapshot?.preferences == expected
            else { return false }
        } else {
            switch effect {
            case .position(let side): workspace.sidebarPosition = side
            case .fullURL(let value):
                guard workspace.updateBrowserPreferences({ $0.showFullURL = value }) != nil else { return false }
            }
            guard workspace.sidebarPosition == .right, workspace.preferences == expected else { return false }
        }
    }
    return false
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
            guard line == "cleared" else { return false }
            return try sidebar(navigation, host, owner, path, workspace: &workspace, preferences: expected)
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
