import AppKit
import EidosHost

// Windowless synthetic consumer for the isolated AppKit guest only.
func mount(_ window: String) -> EidosHost {
    let app = Data(window.utf8).withUnsafeBytes { buffer in
        aven_desktop_probe_create(EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count))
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
        tab = lookup("Regular, Active")
        result = lookup("New Document")
        next = lookup("find.next")
        field = lookup("find.query")
        count = lookup("find.count")
        precondition(field.stringValue == "seed" && result.isAccessibilitySelected())
        precondition(tab.isEnabled && result.isEnabled && next.isEnabled)
    }
    func activate() {
        tab.performClick(nil)
        result.performClick(nil)
        next.performClick(nil)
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

precondition(CommandLine.arguments.count == 3)
let frames = try lines(CommandLine.arguments[1], count: 3)
let expected = try lines(CommandLine.arguments[2], count: 6)
let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000"
let other = "AAAAAAAA-BBBB-CCCC-DDDD-000000000099"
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
panel.activate()
// The previous callbacks can still arrive after a refresh. Their original scope must survive.
precondition(a.updateSnapshot(Data(frames[1].utf8)))
let fresh = Panel(a)
precondition(fresh.field === panel.field && fresh.result === panel.result && fresh.tab === panel.tab)
precondition(fresh.count.stringValue == "2 of 2" && sibling.count.stringValue == "1 of 2")
settle()
precondition(first == expected.prefix(3).map { Data($0.utf8) } && second.isEmpty)
fresh.activate()
settle()
precondition(first == expected.map { Data($0.utf8) })
precondition(!a.updateSnapshot(Data(frames[0].utf8)))
precondition(a.updateSnapshot(Data(frames[2].utf8)))
precondition(!controls(a.root).contains { $0 === fresh.field || $0 === fresh.result || $0 === fresh.tab })
precondition(a.close() == nil && !a.updateSnapshot(Data(frames[1].utf8)))
sibling.activate()
settle()
precondition(second == expected.prefix(3).map(peer))
sibling.next.performClick(nil)
precondition(b.close() == nil)
settle()
precondition(first.count == 6 && second.count == 3)
print("PASS Desktop AppKit roots, sidebar, Find, command results, scoped intents and retirement")
