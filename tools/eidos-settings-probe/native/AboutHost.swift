import AppKit
import EidosHost

@main
@MainActor
enum AboutHost {
    static let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"

    static func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child in
            if let item = child as? T { return [item] }
            return controls(child, type)
        }
    }

    static func check(_ root: NSView, expected: [String]) -> [NSTextField] {
        precondition(root.window == nil && !NSApp.isActive && NSApp.keyWindow == nil)
        precondition(controls(root, NSButton.self).isEmpty, "Unexpected About button")
        let labels = controls(root, NSTextField.self)
        precondition(labels.map(\.stringValue) == expected, "Unexpected About text")
        for (index, field) in labels.enumerated() {
            precondition(field.isSelectable && !field.isEditable && field.isEnabled)
            precondition(field.alignment == .center && field.font?.pointSize == 13)
            precondition(field.textColor == (index == 1 ? NSColor.secondaryLabelColor : NSColor.labelColor))
            precondition(!field.isHiddenOrHasHiddenAncestor && !field.bounds.isEmpty)
        }
        return labels
    }

    static func main() {
        precondition(CommandLine.arguments.count == 1)
        let app = NSApplication.shared
        precondition(app.activationPolicy() == .prohibited && !app.isActive && app.keyWindow == nil)
        let pointer = Data(window.utf8).withUnsafeBytes { buffer in
            aven_about_probe_create(
                EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count), 1)
        }
        guard let pointer else { fatalError("About factory failed") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { _ in preconditionFailure("Unexpected About intent") }
        host.lifecycle(0)
        host.resize(CGSize(width: 560, height: 500))
        let copyright = "Copyright © 2026 Quiddance, LLC. All rights reserved."
        _ = check(host.root, expected: [])
        precondition(host.updateSnapshot(Data("1".utf8)))
        let first = check(host.root, expected: ["Version 1.2.3", "Chromium Engine Version 155.1", copyright])
        precondition(host.updateSnapshot(Data("2".utf8)))
        let second = check(
            host.root,
            expected: [
                "Version Development", "Chromium Engine Not Running · Interface Preview", copyright,
            ])
        precondition(first.allSatisfy { !$0.isDescendant(of: host.root) })
        precondition(host.updateSnapshot(Data()))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        _ = check(host.root, expected: [])
        precondition(second.allSatisfy { !$0.isDescendant(of: host.root) })
        precondition(host.close() == nil && !host.updateSnapshot(Data("1".utf8)))
        print("PASS About AppKit selectable versions, secondary engine, replacement and clear")
    }
}
