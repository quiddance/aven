import AppKit
import EidosHost

// Windowless guest probe. All clicks use the same native button and Eidos root.
struct Action: Decodable, Equatable {
    let action: String
    let generation: UInt64
    let revision: UInt64?

    enum CodingKeys: String, CodingKey {
        case action, generation
        case revision = "query_revision"
    }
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

var current: Action?
var stale: [Action] = []
var accepted: [Action] = []
host.onIntent = { bytes in
    guard let event = try? JSONDecoder().decode(Action.self, from: bytes), event.action == "find.next",
        let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
        Set(object.keys)
            == (event.revision == nil ? ["action", "generation"] : ["action", "generation", "query_revision"])
    else { fail("unexpected or unscoped event") }
    if event != current {
        stale.append(event)
        return
    }
    accepted.append(event)
}

func replace(_ binding: Action, query: String) {
    var state: [String: Any] = [
        "generation": binding.generation, "replace_query": query, "count": "1 of 2", "next": true, "previous": false,
        "close": true,
    ]
    if let revision = binding.revision { state["query_revision"] = revision }
    guard let data = try? JSONSerialization.data(withJSONObject: state), host.updateSnapshot(data),
        let button: NSButton = control("find.next", in: host.root), button === next,
        let editor: NSTextField = control("find.query", in: host.root), editor === field,
        field.stringValue == query, next.isEnabled
    else { fail("replacement did not retain controls and apply query") }
    current = binding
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

func checkTransition(from old: Action, to new: Action, query: String) {
    guard current == old else { fail("incorrect sending scope") }
    let priorStale = stale
    let priorAccepted = accepted
    next.performClick(nil)
    replace(new, query: query)
    guard stale == priorStale, accepted == priorAccepted else { fail("callback was not delayed across replacement") }
    drain()
    guard stale == priorStale + [old], accepted == priorAccepted else { fail("lost or retagged prior action") }
    next.performClick(nil)
    drain()
    guard stale == priorStale + [old], accepted == priorAccepted + [new] else { fail("incorrect current action") }
}

let first = Action(action: "find.next", generation: 1, revision: nil)
let second = Action(action: "find.next", generation: 2, revision: nil)
replace(first, query: "first")
checkTransition(from: first, to: second, query: "second")

// Adjacent integers beyond signed and floating-point precision must remain distinct.
let before = Action(action: "find.next", generation: UInt64.max - 1, revision: UInt64.max - 1)
let after = Action(action: "find.next", generation: UInt64.max - 1, revision: UInt64.max)
let rebound = Action(action: "find.next", generation: UInt64.max, revision: UInt64.max)
replace(before, query: "before")
checkTransition(from: before, to: after, query: "after")
checkTransition(from: after, to: rebound, query: "rebound")
guard host.root.window == nil, host.close() == nil else { fail("windowless teardown") }
print("PASS Find intent: rejected delayed generation 1, accepted generation 2")
print("PASS Find intent: delayed query and document changes retained exact UInt64 tags")
