import AppKit
import EidosHost

// Windowless synthetic consumer for the isolated AppKit guest. No permission APIs.
let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"

func mount() -> EidosHost {
    let app = Data(window.utf8).withUnsafeBytes { buffer in
        aven_permission_probe_create(
            EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count), 1)
    }
    guard let app else { fatalError("Permission factory failed") }
    let host = EidosHost(application: app, registry: EidosNativeRegistry())
    host.lifecycle(0)
    host.resize(CGSize(width: 336, height: 360))
    return host
}

func controls<T: NSControl>(_ root: NSView, _ type: T.Type) -> [T] {
    root.subviews.flatMap { child in
        if let item = child as? T { return [item] }
        return controls(child, type)
    }
}

func checkText(_ root: NSView, revision: Int) {
    let origin = "https://request.test"
    let embedding = "Embedded in https://frame.test"
    let camera = "Use your camera?"
    var expected = [origin]
    if revision != 3 {
        expected.append(revision == 4 ? embedding + "\nPermission applies to https://frame.test" : embedding)
    }
    expected.append(revision == 4 ? camera + "\nUse your microphone?" : camera)
    let labels = controls(root, NSTextField.self)
    precondition(labels.map(\.stringValue) == expected, "Unexpected text at revision \(revision)")
    #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            precondition(labels[0].accessibilityRole() == .headingRole, "Missing origin heading")
            precondition(labels[0].cell?.accessibilityRole() == .headingRole, "Missing origin cell heading")
            precondition(labels.dropFirst().allSatisfy { $0.accessibilityRole() != .headingRole })
        }
    #endif
}

func checkChoices(_ root: NSView, revision: Int) -> [NSButton] {
    let buttons = controls(root, NSButton.self).sorted {
        $0.convert($0.bounds, to: root).minX < $1.convert($1.bounds, to: root).minX
    }
    let titles = revision <= 2 ? ["Don’t Allow", "Allow This Time", "Allow"] : ["Don’t Allow", "Allow"]
    precondition(buttons.map(\.title) == titles, "Unexpected Mac choice order at revision \(revision)")
    precondition(buttons.allSatisfy { $0.isEnabled == (revision != 1) && $0.bounds.width > 0 })
    return buttons
}

func checkRetired(_ old: [NSButton]) {
    for button in old {
        precondition(button.superview == nil && button.target == nil && button.action == nil)
        button.performClick(nil)
    }
}

func settle() {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
}

precondition(CommandLine.arguments.count == 2)
let frames = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    .split(whereSeparator: \.isNewline).map { Data($0.utf8) }
precondition(frames.count == 4)
_ = NSApplication.shared
let host = mount()
var emitted: [Data] = []
var expected: [Data] = []
host.onIntent = { emitted.append($0) }
var previous: [NSButton] = []

for (index, frame) in frames.enumerated() {
    let revision = index + 1
    let pending = revision > 2 ? 1 : 0
    precondition(expected.count - emitted.count == pending, "Unexpected pending count before update")
    precondition(host.updateSnapshot(frame), "Rejected revision \(revision)")
    precondition(expected.count - emitted.count == pending, "Decision delivered during update")
    checkText(host.root, revision: revision)
    let buttons = checkChoices(host.root, revision: revision)
    checkRetired(previous)
    settle()
    precondition(emitted == expected, "Incorrect queued or stale permission event")
    previous = buttons
    if revision == 1 {
        for button in buttons { button.performClick(nil) }
        continue
    }
    let action: String
    switch revision {
    case 2:
        action = "allow-once"
        buttons[1].performClick(nil)
    case 3:
        action = "allow"
        buttons[1].performClick(nil)
    default:
        action = "block"
        buttons[0].performClick(nil)
    }
    precondition(emitted == expected, "Decision delivered synchronously")
    expected.append(Data("1|\(window)|AAAAAAAA-BBBB-CCCC-DDDD-00000000001\(revision)|\(action)".utf8))
    precondition(buttons.allSatisfy { !$0.isEnabled }, "Choices still active after a decision")
    for button in buttons { button.performClick(nil) }
}
precondition(expected.count - emitted.count == 1, "Expected one queued decision before clear")
precondition(host.updateSnapshot(Data()), "Clear rejected")
precondition(expected.count - emitted.count == 1, "Decision delivered during clear")
precondition(controls(host.root, NSButton.self).isEmpty && controls(host.root, NSTextField.self).isEmpty)
checkRetired(previous)
settle()
precondition(emitted == expected, "Unexpected decisions after clearing")
precondition(host.close() == nil && !host.updateSnapshot(frames[0]))
print("PASS Permission AppKit text, Mac choices, scoped decisions and clear")
