import AppKit
import EidosHost

// Synthetic, windowless AppKit consumer. Run only in the isolated guest.
func controls(in root: NSView) -> [NSControl] {
    let children = root.subviews.flatMap { controls(in: $0) }
    guard let control = root as? NSControl else { return children }
    return [control] + children
}

struct FindControls {
    let query: NSTextField
    let count: NSTextField
    let previous: NSButton
    let next: NSButton
    let close: NSButton

    init(_ host: EidosHost) {
        let all = controls(in: host.root)
        func lookup<T: NSControl>(_ id: String) -> T {
            let matches = all.filter { $0.accessibilityIdentifier() == id }
            guard matches.count == 1, let control = matches.first as? T else {
                fatalError("Missing, duplicated or mistyped control: \(id)")
            }
            return control
        }
        query = lookup("find.query")
        count = lookup("find.count")
        previous = lookup("find.previous")
        next = lookup("find.next")
        close = lookup("find.close")
    }

    func check(_ text: String, _ result: String, previous back: Bool, next forward: Bool, close dismiss: Bool) {
        precondition(query.stringValue == text && count.stringValue == result)
        precondition(previous.isEnabled == back && next.isEnabled == forward && close.isEnabled == dismiss)
    }
}

func settle() {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
}

func action(_ id: String) -> Data {
    Data(#"{"action":"find.\#(id)"}"#.utf8)
}

_ = NSApplication.shared
let first = EidosHost()
let second = EidosHost()
var primary: [Data] = []
var sibling: [Data] = []
first.onIntent = { primary.append($0) }
second.onIntent = { sibling.append($0) }
let wide = CGSize(width: 780, height: 64)
for host in [first, second] {
    host.lifecycle(0)
    host.resize(wide)
}

let bar = FindControls(first)
let other = FindControls(second)
precondition(bar.query !== other.query)
bar.check("", "", previous: false, next: false, close: false)
let start = Data(#"{"count":"1 of 2","previous":false,"next":true,"close":true,"replace_query":"sample"}"#.utf8)
let end = Data(#"{"count":"2 of 2","previous":true,"next":false,"close":true}"#.utf8)
precondition(first.updateSnapshot(start))
bar.check("sample", "1 of 2", previous: false, next: true, close: true)
other.check("", "", previous: false, next: false, close: false)
bar.next.performClick(nil)
precondition(first.updateSnapshot(end))
precondition(!first.updateSnapshot(Data("{}".utf8)))
bar.check("sample", "2 of 2", previous: true, next: false, close: true)

let narrow = CGSize(width: 600, height: 64)
let oldWidth = bar.query.frame.width
first.resize(narrow)
settle()
precondition(first.root.frame.size == narrow && second.root.frame.size == wide)
precondition(bar.query.frame.width > 0 && bar.query.frame.width < oldWidth)
let resized = FindControls(first)
precondition(resized.query === bar.query && resized.count === bar.count)
precondition(resized.previous === bar.previous && resized.next === bar.next && resized.close === bar.close)
bar.previous.performClick(nil)
bar.close.performClick(nil)
settle()
let expected = [action("next"), action("previous"), action("close")]
precondition(primary == expected && sibling.isEmpty)

// Retire the root before the next main-loop turn can deliver its queued intent.
bar.previous.performClick(nil)
precondition(first.close() == nil)
precondition(!first.updateSnapshot(start))
precondition(second.updateSnapshot(start))
other.next.performClick(nil)
settle()
precondition(primary == expected && sibling == [action("next")])
other.check("sample", "1 of 2", previous: false, next: true, close: true)
precondition(second.close() == nil)
print("PASS Find AppKit roots, snapshots, control identity, resize, action routing and pending close")
