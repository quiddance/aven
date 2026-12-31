import AppKit
import EidosHost

// Windowless fixture. Intents stay in memory and never reach a workspace.
@main
@MainActor
enum ArchiveHost {
    static let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"

    static func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child in
            if let item = child as? T { return [item] }
            return controls(child, type)
        }
    }

    static func rows(_ root: NSView, restoring: Bool) -> [NSButton] {
        let expected = [
            ("東京", "archive.invalid · recent", true),
            ("Internal", "settings · earlier · Unavailable", false),
            ("Archived Tab", "archive.invalid · earlier", true),
        ]
        let buttons = controls(root, NSButton.self)
        precondition(buttons.count == expected.count)
        var previous: NSRect?
        for (button, row) in zip(buttons, expected) {
            let (title, detail, available) = row
            precondition(button.isEnabled == (available && !restoring))
            precondition(button.accessibilityLabel() == "Restore \(title), \(detail)")
            let fields = controls(button, NSTextField.self)
            precondition(fields.map(\.stringValue) == [title, detail])
            precondition(fields.allSatisfy { !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty })
            let frame = button.convert(button.bounds, to: root)
            precondition(!frame.isEmpty && root.bounds.contains(frame))
            if let previous {
                precondition(root.isFlipped ? frame.minY >= previous.maxY : frame.maxY <= previous.minY)
            }
            previous = frame
        }
        return buttons
    }

    static func retired(_ buttons: [NSButton]) {
        for button in buttons {
            precondition(button.superview == nil && button.target == nil && button.action == nil)
            button.performClick(nil)
        }
    }

    static func check(_ root: NSView, empty: Bool = false) {
        precondition(root.window == nil && !NSApp.isActive && NSApp.keyWindow == nil)
        precondition(controls(root, NSButton.self).isEmpty)
        let text = controls(root, NSTextField.self)
        precondition(text.map(\.stringValue) == (empty ? ["No Archived Tabs"] : []))
        precondition(text.allSatisfy { !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty })
    }

    static func run(index: Int, record: String) {
        let pointer = Data(session.utf8).withUnsafeBytes { buffer in
            aven_archive_probe_create(
                EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count), 1)
        }
        guard let pointer else { fatalError("Archive factory failed") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        var emitted: [Data] = []
        host.onIntent = { emitted.append($0) }
        host.lifecycle(0)
        host.resize(CGSize(width: 480, height: 600))
        check(host.root)
        precondition(host.updateSnapshot(Data("1".utf8)))
        let first = rows(host.root, restoring: false)
        first[1].performClick(nil)
        precondition(first[index].isEnabled && emitted.isEmpty)
        first[index].performClick(nil)
        precondition(emitted.isEmpty && first.allSatisfy { !$0.isEnabled })
        for button in first { button.performClick(nil) }

        precondition(host.updateSnapshot(Data("2".utf8)) && emitted.isEmpty)
        let restoring = rows(host.root, restoring: true)
        precondition(zip(first, restoring).allSatisfy { $0 === $1 })
        for button in restoring { button.performClick(nil) }
        precondition(host.updateSnapshot(Data("3".utf8)) && emitted.isEmpty)
        check(host.root, empty: true)
        retired(restoring)
        precondition(host.updateSnapshot(Data()) && emitted.isEmpty)
        check(host.root)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        precondition(emitted == [Data("1|\(session)|1|\(record)".utf8)])
        precondition(host.close() == nil && !host.updateSnapshot(Data("1".utf8)))
    }

    static func main() {
        precondition(CommandLine.arguments.count == 1)
        let app = NSApplication.shared
        precondition(app.activationPolicy() == .prohibited && !app.isActive && app.keyWindow == nil)
        run(index: 0, record: "AAAAAAAA-BBBB-CCCC-DDDD-000000000004")
        run(index: 2, record: "AAAAAAAA-BBBB-CCCC-DDDD-000000000002")
        print("PASS Archive AppKit rows, single-use restore intents, empty state and clear")
    }
}
