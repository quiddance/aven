import AppKit
import EidosHost

// Windowless guest probe. Both clicks use the same native button and Eidos root.
struct Action: Decodable {
    let action: String
    let generation: UInt64
}

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("FAIL Find intent: \(reason)\n".utf8))
    exit(1)
}

func control<T: NSControl>(_ id: String, in view: NSView) -> T? {
    if view.accessibilityIdentifier() == id { return view as? T }
    for child in view.subviews {
        if let found: T = control(id, in: child) { return found }
    }
    return nil
}

guard CommandLine.arguments.dropFirst() == ["--guest-intent"] else { fail("requires --guest-intent in guest") }
_ = NSApplication.shared
let host = EidosHost()
host.lifecycle(0)
host.resize(CGSize(width: 780, height: 64))
guard let next: NSButton = control("find.next", in: host.root),
    let field: NSTextField = control("find.query", in: host.root)
else { fail("missing Find controls") }

var current: UInt64 = 0
var stale: [UInt64] = []
var accepted: [UInt64] = []
host.onIntent = { bytes in
    guard let event = try? JSONDecoder().decode(Action.self, from: bytes), event.action == "find.next" else {
        fail("unexpected or unscoped event")
    }
    if event.generation != current {
        stale.append(event.generation)
        return
    }
    accepted.append(event.generation)
}

func switchDocument(_ generation: UInt64, query: String) {
    let state: [String: Any] = [
        "generation": generation, "replace_query": query, "count": "1 of 2", "next": true, "previous": false,
        "close": true,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(data),
        field.stringValue == query, next.isEnabled
    else { fail("switch to generation \(generation)") }
    current = generation
}

func drain() {
    var finished = false
    DispatchQueue.main.async { finished = true }
    let deadline = ContinuousClock.now + .seconds(2)
    while !finished {
        if ContinuousClock.now >= deadline { fail("main queue did not drain") }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
}

switchDocument(1, query: "first")
next.performClick(nil)
switchDocument(2, query: "second")
guard stale.isEmpty, accepted.isEmpty else { fail("callback was not delayed across the switch") }
drain()
guard stale == [1], accepted.isEmpty else { fail("prior document intent was lost or routed as current") }
next.performClick(nil)
drain()
guard stale == [1], accepted == [2] else { fail("current action did not retain generation 2") }
guard host.root.window == nil, host.close() == nil else { fail("windowless teardown") }
print("PASS Find intent: rejected delayed generation 1, accepted generation 2")
