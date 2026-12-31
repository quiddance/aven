import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private func exchange(_ platform: DesktopTabSwitcher.Platform) throws -> Bool {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: directory) }
    let path = directory.appendingPathComponent("workspace.json")
    var workspace = Workspace()
    guard let url = URL(string: "https://example.test/") else { return false }
    let first = AvenTab(url: url, title: "Same")
    let second = AvenTab(url: url, title: "Same")
    workspace.spaces[0].name = "General"
    workspace.spaces[0].tabs = [first, second]
    workspace.spaces[0].selectedTabID = first.id
    var preferences = BrowserPreferences()
    preferences.tabSwitcher.layout = .list
    workspace.preferences = preferences
    try JSONEncoder().encode(workspace).write(to: path, options: .withoutOverwriting)
    let owner = try DesktopWorkspace(path: path.path)
    guard
        let hold = DesktopTabSwitcher(
            owner: owner, windowID: owner.primaryWindowID, platform: platform,
            ownership: { _ in .regular(elsewhere: []) }, previous: second.id, loaded: [], backward: false),
        let initial = hold.choices, initial.ids == [first.id, second.id], initial.index == 1,
        hold.refresh(initial, stepBackward: true)?.index == 0
    else { return false }
    let transfer = DesktopTabSwitcherTransfer(hold: hold)
    guard var line = transfer.frame(revision: 1) else { return false }
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
    guard let reply = readLine() else { return false }
    let event = Data(reply.utf8)
    guard transfer.resolve(event, admitted: true) == second.id,
        transfer.resolve(event, admitted: true) == nil, hold.choices == nil
    else { return false }
    // A click returns a target to the native owner. Only that owner may activate it.
    let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
    return owner.snapshot?.spaces.first?.selectedTabID == first.id && saved.spaces.first?.selectedTabID == first.id
}

exit((try? exchange(CommandLine.arguments.contains("--windows") ? .windows : .macOS)) == true ? 0 : 1)
