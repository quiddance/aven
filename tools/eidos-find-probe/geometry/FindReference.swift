import AppKit
import AvenKit
import SwiftUI
@testable import AvenUI

// Run in a disposable guest. Use the actual PageFindBar and the unchanged
// QuickViewTestPage fixture and overlay arrangement from PageFindBarTests.
@main
struct FindReference {
    enum Failure: Error { case missingTab, activation, editor, selection, focusReturn, missingArtwork }

    @MainActor
    static func main() {
        guard CommandLine.arguments.dropFirst() == ["--guest-reference"] else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                let rows = try await measure()
                let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
                print(String(decoding: data, as: UTF8.self))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("FAIL Find reference: \(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
    }

    @MainActor
    static func measure() async throws -> [[String: Any]] {
        guard AvenIconCatalog.commands(for: "magnifyingglass") != nil else { throw Failure.missingArtwork }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let store = AvenStore(
            engine: nil, stateURL: dir.appendingPathComponent("workspace.json"), pasteboard: clipboard,
            monitorDownloadFiles: false)
        defer { store.shutdown() }
        store.navigate("https://example.test/find")
        guard let id = store.selectedTab?.id else { throw Failure.missingTab }
        let page = QuickViewTestPage(id.uuidString)
        store.pages[id] = page
        store.findQuery = "A🔎日本語"
        page.findActiveMatch = 1
        page.findMatchCount = 2
        var rows: [[String: Any]] = []
        for width: CGFloat in [360, 276] {
            rows.append(try await capture(width, store: store))
        }
        return rows
    }

    @MainActor
    static func capture(_ width: CGFloat, store: AvenStore) async throws -> [String: Any] {
        let outer = CGSize(width: width + 2 * PageFindBar.edgeInset, height: 100)
        let content = Color.black.frame(width: outer.width, height: outer.height)
            .overlay(alignment: .topTrailing) { PageFindBar(store: store) }
            .environment(\.colorScheme, .light)
        let root = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: outer), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = root
        defer { window.close() }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let deadline = ContinuousClock.now + .seconds(5)
        while !window.isKeyWindow || !NSApp.isActive
            || (window.firstResponder as? NSTextView)?.string != store.findQuery
        {
            if ContinuousClock.now >= deadline { throw window.isKeyWindow ? Failure.editor : Failure.activation }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let editor = window.firstResponder as? NSTextView else { throw Failure.editor }
        let top = PageFindBar.topInset(for: store)
        let panel = CGRect(
            x: PageFindBar.edgeInset, y: root.isFlipped ? top : outer.height - top - PageFindBar.height,
            width: width, height: PageFindBar.height)
        func coordinates(_ rect: CGRect) -> [CGFloat] {
            [
                rect.minX - panel.minX, root.isFlipped ? rect.minY - panel.minY : panel.maxY - rect.maxY, rect.width,
                rect.height,
            ]
        }
        func screenRect(_ rect: CGRect) -> [CGFloat] {
            coordinates(root.convert(window.convertFromScreen(rect), from: nil))
        }
        var report: [String: Any] = ["width": width]
        editor.selectAll(nil)
        let selection = editor.selectedRange()
        guard selection == NSRange(location: 0, length: store.findQuery.utf16.count) else { throw Failure.selection }
        report["selection"] = [selection.location, selection.length]
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        window.displayIfNeeded()
        report["editor"] = coordinates(root.convert(editor.bounds, from: editor))
        report["caret"] = screenRect(editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil))
        if let field = editor.delegate as? NSTextField {
            report["query"] = coordinates(root.convert(field.bounds, from: field))
        }
        var visited = Set<ObjectIdentifier>()
        func collect(_ node: AnyObject) {
            guard visited.insert(ObjectIdentifier(node)).inserted, let ax = node as? NSAccessibilityProtocol else {
                return
            }
            let names = [
                "Match 1 of 2": "count", "Find Previous": "previous", "Find Next": "next", "Close Find": "close",
            ]
            if ax.accessibilityRole() == .textField {
                report["queryAX"] = screenRect(ax.accessibilityFrame())
            } else if let key = names[ax.accessibilityLabel() ?? ""] {
                report[key + "AX"] = screenRect(ax.accessibilityFrame())
            }
            for child in NSAccessibility.unignoredChildren(from: ax.accessibilityChildren() ?? []) {
                collect(child as AnyObject)
            }
        }
        collect(window)
        guard window.makeFirstResponder(nil) else { throw Failure.focusReturn }
        for _ in 0..<3 {
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        }
        guard window.firstResponder !== editor else { throw Failure.focusReturn }
        window.displayIfNeeded()
        for (key, value) in try findInk(root, panel: panel) { report[key] = value }
        return report
    }
}
