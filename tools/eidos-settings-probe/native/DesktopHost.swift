import AppKit
import EidosHost

// Windowless synthetic consumer for the isolated AppKit guest only.
func mount(_ window: String) -> EidosHost {
    let app = Data(window.utf8).withUnsafeBytes { buffer in
        let id = EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count)
        return withToolbar ? aven_desktop_toolbar_probe_create(id) : aven_desktop_probe_create(id)
    }
    guard let app else { fatalError("Desktop factory failed") }
    let host = EidosHost(application: app, registry: EidosNativeRegistry())
    host.lifecycle(0)
    host.resize(CGSize(width: 1200, height: 800))
    return host
}

func controls(_ root: NSView) -> [NSControl] {
    let children = root.subviews.flatMap(controls)
    guard let control = root as? NSControl else { return children }
    return [control] + children
}

struct Panel {
    let tab: NSButton
    let result: NSButton
    let next: NSButton
    let field: NSTextField
    let count: NSTextField
    let address: NSButton?
    let back: NSButton?

    init(_ host: EidosHost) {
        let items = controls(host.root)
        func lookup<T: NSControl>(_ title: String) -> T {
            let matches = items.compactMap { $0 as? T }.filter {
                $0.accessibilityIdentifier() == title || $0.accessibilityLabel() == title
            }
            guard matches.count == 1, let item = matches.first else {
                fatalError("Missing or duplicated desktop control: \(title)")
            }
            return item
        }
        address = withToolbar ? lookup("Address bar") : nil
        if withToolbar {
            let matches = items.compactMap { $0 as? NSButton }.filter { $0.title == "Back" }
            precondition(matches.count == 1)
            back = matches[0]
        } else {
            back = nil
        }
        if let address, let back {
            precondition(address.isEnabled && back.isEnabled)
            precondition(controls(address).compactMap { ($0 as? NSTextField)?.stringValue } == ["example.test"])
        }
        tab = lookup("Regular, Active")
        result = lookup("New Document")
        next = lookup("find.next")
        field = lookup("find.query")
        count = lookup("find.count")
        precondition(field.stringValue == "seed" && result.isAccessibilitySelected())
        precondition(tab.isEnabled && result.isEnabled && next.isEnabled)
    }
    func activate(backFirst: Bool = false) {
        tab.performClick(nil)
        result.performClick(nil)
        next.performClick(nil)
        if let address, let back {
            let pair = backFirst ? [back, address] : [address, back]
            for button in pair { button.performClick(nil) }
        }
    }
}

func settle() {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
}

func lines(_ path: String, count: Int) throws -> [String] {
    let values = try String(contentsOfFile: path, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
    precondition(values.count == count)
    return values
}

let withToolbar = CommandLine.arguments.count == 5 && CommandLine.arguments[3] == "--guest-toolbar"
if withToolbar {
    var model = [CChar](repeating: 0, count: 128)
    var size = model.count
    guard sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
    else { exit(2) }
} else {
    precondition(CommandLine.arguments.count == 3)
}
var frames = try lines(CommandLine.arguments[1], count: 3)
var expected = try lines(CommandLine.arguments[2], count: 6)
let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000"
let other = "AAAAAAAA-BBBB-CCCC-DDDD-000000000099"
if withToolbar {
    let toolbar = try lines(CommandLine.arguments[4], count: 6)
    let space = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
    for (index, action) in ["edit-current", "back"].enumerated() {
        let nested = toolbar[index].replacingOccurrences(of: #""window":""# + space, with: #""window":""# + window)
        frames[index] = frames[index].replacingOccurrences(
            of: #""content":{"#, with: #""content":{"toolbar":"# + nested + ",")
        let token = index == 0 ? "AAAAAAAA-BBBB-CCCC-DDDD-000000000011" : "AAAAAAAA-BBBB-CCCC-DDDD-000000000022"
        let event: [String: Any] = [
            "kind": "toolbar", "payload": "1|\(window)|\(token)|\(action)", "revision": index + 1,
            "space": space, "version": 1, "window": window,
        ]
        let bytes = try JSONSerialization.data(withJSONObject: event, options: .sortedKeys)
        expected.insert(String(decoding: bytes, as: UTF8.self), at: index * 4 + 3)
    }
}
let batch = withToolbar ? 4 : 3
func peer(_ text: String) -> Data {
    Data(text.replacingOccurrences(of: window, with: other).utf8)
}

_ = NSApplication.shared
let a = mount(window)
let b = mount(other)
var first: [Data] = []
var second: [Data] = []
a.onIntent = { first.append($0) }
b.onIntent = { second.append($0) }
precondition(!b.updateSnapshot(Data(frames[0].utf8)))
precondition(b.updateSnapshot(peer(frames[0])))
precondition(a.updateSnapshot(Data(frames[0].utf8)))
let panel = Panel(a)
let sibling = Panel(b)
precondition(panel.field !== sibling.field && panel.count.stringValue == "1 of 2")
if withToolbar { precondition(panel.address !== sibling.address && panel.back !== sibling.back) }
panel.activate()
// The previous callbacks can still arrive after a refresh. Their original scope must survive.
precondition(a.updateSnapshot(Data(frames[1].utf8)))
let fresh = Panel(a)
precondition(fresh.field === panel.field && fresh.result === panel.result && fresh.tab === panel.tab)
precondition(fresh.count.stringValue == "2 of 2" && sibling.count.stringValue == "1 of 2")
precondition(fresh.address === panel.address && fresh.back === panel.back)
settle()
precondition(first == expected.prefix(batch).map { Data($0.utf8) } && second.isEmpty)
fresh.activate(backFirst: true)
settle()
precondition(first == expected.map { Data($0.utf8) })
precondition(!a.updateSnapshot(Data(frames[0].utf8)))
precondition(a.updateSnapshot(Data(frames[2].utf8)))
precondition(!controls(a.root).contains { $0 === fresh.field || $0 === fresh.result || $0 === fresh.tab })
for button in [fresh.address, fresh.back].compactMap({ $0 }) {
    precondition(button.superview == nil && button.target == nil && button.action == nil)
    button.performClick(nil)
}
precondition(a.close() == nil && !a.updateSnapshot(Data(frames[1].utf8)))
sibling.activate()
settle()
precondition(second == expected.prefix(batch).map(peer))
sibling.next.performClick(nil)
precondition(b.close() == nil)
settle()
precondition(first.count == expected.count && second.count == batch)
print("PASS Desktop AppKit roots, sidebar, Find, command results, scoped intents and retirement")
