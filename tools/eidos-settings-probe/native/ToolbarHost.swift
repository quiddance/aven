import AppKit
import EidosHost

// Windowless, synthetic AppKit guest only.
let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"

func mount() -> EidosHost {
    let app = Data(window.utf8).withUnsafeBytes { buffer in
        aven_toolbar_probe_create(EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count), 1)
    }
    guard let app else { fatalError("Toolbar factory failed") }
    let host = EidosHost(application: app, registry: EidosNativeRegistry())
    host.lifecycle(0)
    host.resize(CGSize(width: 600, height: 100))
    return host
}

func controls<T: NSControl>(_ root: NSView, _ type: T.Type) -> [T] {
    root.subviews.flatMap { child in
        if let item = child as? T { return [item] }
        return controls(child, type)
    }
}

func settle() {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
}

func retired(_ button: NSButton) {
    precondition(button.superview == nil && button.target == nil && button.action == nil, "Button still mounted")
    button.performClick(nil)
}

func expected(_ revision: Int, _ action: String) -> Data {
    let token = (action == "edit-current" ? 10 : 20) + revision
    return Data("1|\(window)|AAAAAAAA-BBBB-CCCC-DDDD-0000000000\(token)|\(action)".utf8)
}

precondition(CommandLine.arguments.count == 2)
let frames = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    .split(whereSeparator: \.isNewline).map { Data($0.utf8) }
let actions = ["edit-current", "back", "forward", "stop", "reload", "edit-current"]
precondition(frames.count == actions.count)
_ = NSApplication.shared
let host = mount()
var emitted: [Data] = []
var wanted: [Data] = []
host.onIntent = { emitted.append($0) }
var previous: [NSButton] = []
var previousMode: NSButton?
var previousAddress: NSButton?
for (index, frame) in frames.enumerated() {
    let revision = index + 1
    precondition(host.updateSnapshot(frame), "Rejected revision \(revision)")
    let buttons = controls(host.root, NSButton.self)
    let empty = revision == 6
    precondition(buttons.count == (empty ? 1 : 4), "Unexpected controls at revision \(revision)")
    guard let address = buttons.first(where: { $0.accessibilityLabel() == "Address bar" }) else {
        fatalError("Missing address name at revision \(revision)")
    }
    let help = revision == 2 ? "Connection is not secure" : ""
    precondition((address.accessibilityHelp() ?? "") == help, "Unexpected address help at revision \(revision)")
    guard let cell = address.cell else { fatalError("Missing address cell") }
    precondition((cell.accessibilityHelp() ?? "") == help, "Unexpected cell help at revision \(revision)")
    let label = empty ? "Search or Enter URL…" : "example.test"
    precondition(controls(address, NSTextField.self).map(\.stringValue) == [label], "Unexpected address text")
    if let previousAddress, !empty { precondition(address === previousAddress, "Replaced address") }
    let action = actions[index]
    var target = address
    if empty {
        for old in previous { retired(old) }
    } else {
        let mode = revision == 4 ? "Stop" : "Reload"
        let navigation = buttons.filter { $0 !== address }
        precondition(navigation.map(\.title).sorted() == ["Back", "Forward", mode].sorted())
        guard let current = navigation.first(where: { $0.title == mode }) else { fatalError("Missing mode") }
        if let previousMode, previousMode.title != mode { retired(previousMode) }
        previousMode = current
        if action != "edit-current" {
            guard let item = navigation.first(where: { $0.title.lowercased() == action }) else {
                fatalError("Missing action")
            }
            target = item
        }
    }
    if revision > 1 {
        settle()
        precondition(emitted == wanted, "Incorrect queued intent before revision \(revision)")
    }
    precondition(target.isEnabled, "Disabled action at revision \(revision)")
    target.performClick(nil)
    wanted.append(expected(revision, action))
    previousAddress = address
    previous = buttons
}
precondition(host.updateSnapshot(Data()), "Clear rejected")
precondition(controls(host.root, NSButton.self).isEmpty && controls(host.root, NSTextField.self).isEmpty)
for old in previous { retired(old) }
settle()
precondition(emitted == wanted, "Stale or missing intents after clear")
precondition(host.close() == nil && !host.updateSnapshot(frames[0]))
print("PASS Toolbar AppKit retained address, warning help, navigation, scoped intents and clear")
