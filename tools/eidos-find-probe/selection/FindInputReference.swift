import AppKit
import SwiftUI
import Combine
import AvenKit
@testable import AvenUI
func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("FAIL SwiftUI input: \(reason)\n".utf8))
    exit(1)
}

// Record only recognized synthetic values and event boundaries.
private func label(_ text: String) -> String {
    switch text {
    case "sample": "seed"
    case "direct": "direct"
    case "sampleに": "appended"
    case "にほん", "zhong": "draft"
    case "日本", "中": "committed"
    case "": "empty"
    default: "other"
    }
}

final class FindWindow: NSWindow {
    var releases = 0
    var downs: [Bool] = []
    var report: ((String) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        guard (event.type == .keyDown || event.type == .keyUp), [36, 53].contains(event.keyCode)
        else { return super.sendEvent(event) }
        if event.type == .keyDown {
            guard let editor = firstResponder as? NSTextView else { fail("key missed editor") }
            downs.append(editor.hasMarkedText())
        } else {
            releases += 1
        }
        super.sendEvent(event)
        report?(event.type == .keyUp ? "up" : event.isARepeat ? "repeat" : "down")
    }
}

@MainActor
func waitFor(_ name: String, _ ready: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !ready() {
        if ContinuousClock.now >= deadline { fail("timeout waiting for \(name)") }
        try? await Task.sleep(for: .milliseconds(10))
    }
    // Let queued native notifications and any duplicate intents drain.
    for _ in 0..<3 {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}

@MainActor
final class Reference {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let clipboard = NSPasteboard.withUniqueName()
    let store: AvenStore
    let page: QuickViewTestPage
    let window: FindWindow
    init(_ sample: String) {
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false) } catch {
            fail("fixture folder")
        }
        store = AvenStore(
            engine: nil, stateURL: dir.appendingPathComponent("workspace.json"),
            pasteboard: clipboard, monitorDownloadFiles: false)
        store.navigate("https://example.test/find")
        guard let id = store.selectedTab?.id else { fail("tab") }
        page = QuickViewTestPage(id.uuidString)
        store.pages[id] = page
        store.findQuery = sample
        page.findActiveMatch = 1
        page.findMatchCount = 2
        let root = NSHostingView(
            rootView: Color.black.frame(width: 384, height: 100)
                .overlay(alignment: .topTrailing) { [store] in PageFindBar(store: store) }.environment(
                    \.colorScheme, .light))
        window = FindWindow(
            contentRect: CGRect(x: 0, y: 0, width: 384, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = root
        window.center()
    }
    func close() {
        window.close()
        store.shutdown()
        clipboard.releaseGlobally()
        try? FileManager.default.removeItem(at: dir)
    }
}

private enum Scenario: String, CaseIterable {
    case plainEscape, markedEscape, direct, japanese, chinese
}

@MainActor
private func check(peer: Reference, scenario: Scenario) async {
    let fixture = Reference("sample")
    defer { fixture.close() }
    let window = fixture.window
    let store = fixture.store
    let page = fixture.page
    var changes = [String]()
    let observation = store.$findQuery.dropFirst().sink { changes.append(label($0)) }
    defer { observation.cancel() }
    var requests = 0
    var stops = 0
    func sample(_ phase: String) {
        let editor = window.firstResponder as? NSTextView
        let calls = page.findRequests.dropFirst(requests).map { text, forward, next in
            label(text) + (forward ? ".forward" : ".backward") + (next ? ".next" : ".start")
        }
        let selection = editor.map { NSStringFromRange($0.selectedRange()) } ?? "none"
        let mark = editor.flatMap { $0.hasMarkedText() ? NSStringFromRange($0.markedRange()) : nil } ?? "none"
        print(
            scenario.rawValue, phase, "store", label(store.findQuery), "editor",
            editor.map { label($0.string) } ?? "none",
            "selection", selection, "mark", mark, "writes", changes, "requests", calls, "stops",
            page.stoppedFind - stops)
        requests = page.findRequests.count
        stops = page.stoppedFind
        changes.removeAll()
    }
    window.report = sample
    defer { window.report = nil }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    await waitFor("key window") { NSApp.isActive && window.isKeyWindow }
    sample("mounted")
    store.performCommand(.find)
    sample("find-command")
    await waitFor("focus") { (window.firstResponder as? NSTextView)?.string == "sample" }
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    try? await Task.sleep(for: .milliseconds(120))
    guard let editor = window.firstResponder as? NSTextView, !editor.hasMarkedText(), editor.string == "sample"
    else { fail("setup") }
    sample("focused")

    func key(escape: Bool = false, shift: Bool = false, held: Bool = false) async {
        let marked = editor.hasMarkedText()
        let next = window.releases + 1
        let chars = escape ? "\u{1B}" : "\r"
        window.downs.removeAll()
        print(scenario.rawValue, escape ? "Escape" : shift ? "Shift+Return" : "Return", "held", held)
        for index in 0...(held ? 2 : 1) {
            let type: NSEvent.EventType = index == (held ? 2 : 1) ? .keyUp : .keyDown
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: shift ? .shift : [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: chars,
                    charactersIgnoringModifiers: chars,
                    isARepeat: held && index == 1, keyCode: escape ? 53 : 36)
            else { fail("construct event") }
            NSApp.postEvent(event, atStart: false)
        }
        await waitFor("key release") { window.releases == next }
        sample("drained")
        guard window.downs == Array(repeating: marked, count: held ? 2 : 1), window.firstResponder === editor
        else { fail("key delivery or focus") }
    }

    switch scenario {
    case .plainEscape, .markedEscape:
        let marked = scenario == .markedEscape
        if marked {
            editor.setMarkedText(
                "に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 6, length: 0))
            sample("marked-inline")
            await waitFor("Escape preedit") { editor.hasMarkedText() }
            sample("marked-drained")
            guard editor.string == "sampleに", editor.markedRange() == NSRange(location: 6, length: 1)
            else { fail("Escape preedit") }
        }
        await key(escape: true)
        guard editor.hasMarkedText() == marked, editor.string == (marked ? "sampleに" : "sample"),
            editor.selectedRange() == (marked ? NSRange(location: 7, length: 0) : NSRange(location: 0, length: 6)),
            !marked || editor.markedRange() == NSRange(location: 6, length: 1), store.findQuery == "sample"
        else { fail("standalone Escape control changed") }
    case .direct, .japanese, .chinese:
        let (draft, commit) = scenario == .japanese ? ("にほん", "日本") : ("zhong", "中")
        let text = scenario == .direct ? "direct" : commit
        var replacement = NSRange(location: 0, length: 6)
        if scenario != .direct {
            editor.setMarkedText(
                draft, selectedRange: NSRange(location: draft.utf16.count, length: 0), replacementRange: replacement)
            sample("marked-inline")
            await waitFor("preedit") { editor.hasMarkedText() }
            sample("marked-drained")
            replacement = editor.markedRange()
            guard editor.string == draft, replacement == NSRange(location: 0, length: draft.utf16.count)
            else { fail("marked replacement") }
        }
        editor.insertText(text, replacementRange: replacement)
        sample("insert-inline")
        await waitFor("insert") { !editor.hasMarkedText() && editor.string == text }
        sample("insert-drained")
        await key()
        await key(shift: true)
        if scenario == .direct {
            await key(held: true)
            await key(shift: true, held: true)
        }
    }
    try? await Task.sleep(for: .milliseconds(120))
    sample("settled")
    guard window.isKeyWindow, peer.window.downs.isEmpty, peer.window.releases == 0, !peer.window.isKeyWindow,
        peer.store.findQuery == "peer", peer.page.findActiveMatch == 1, peer.page.findMatchCount == 2,
        peer.page.findRequests.isEmpty
    else { fail("peer isolation") }
}

@main @MainActor
struct FindInputReference {
    static func main() {
        guard CommandLine.arguments.dropFirst() == ["--guest-input-reference"] else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task {
            NSApp.appearance = NSAppearance(named: .aqua)
            let peer = Reference("peer")
            peer.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            await waitFor("initial peer key") { NSApp.isActive && peer.window.isKeyWindow }
            peer.window.contentView?.layoutSubtreeIfNeeded()
            peer.window.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(120))
            for scenario in Scenario.allCases { await check(peer: peer, scenario: scenario) }
            peer.close()
            print("PASS measured five SwiftUI input scenarios")
            exit(0)
        }
        app.run()
    }
}
