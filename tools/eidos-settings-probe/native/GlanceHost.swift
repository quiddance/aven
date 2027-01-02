import AppKit
import EidosHost

/// Guest-only, windowless Glance header. No browser, live workspace or popup.
@main
@MainActor
private enum GlanceHost {
    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-glance"],
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
    }

    private static func hidden(_ root: NSView) {
        precondition(root.window == nil && NSApp.activationPolicy() == .prohibited)
        precondition(!NSApp.isActive && NSApp.keyWindow == nil && !NSApp.windows.contains(where: \.isVisible))
    }

    private static func controls<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child in
            if let item = child as? T { return [item] }
            return controls(child, type)
        }
    }

    private static func cleared(_ root: NSView, retired: [NSButton] = []) {
        hidden(root)
        precondition(controls(root, NSButton.self).isEmpty, "Glance actions remained mounted")
        precondition(controls(root, NSTextField.self).allSatisfy { $0.stringValue.isEmpty })
        for button in retired {
            precondition(!button.isDescendant(of: root) && button.target == nil && button.action == nil)
        }
    }

    private static func check(_ root: NSView, step: Int) -> [NSButton] {
        hidden(root)
        precondition(root.bounds.size == CGSize(width: step == 1 ? 860 : 620, height: 60))
        let buttons = controls(root, NSButton.self)
        precondition(buttons.count == 3)
        func button(_ name: String, enabled: Bool) -> NSButton {
            let matches = buttons.filter { button in
                // Inspect the title separately so an incorrect image description
                // cannot prevent the remaining interaction checks from running.
                if name == "Choose Space" { return button.title == name }
                return button.accessibilityLabel() == name
            }
            guard matches.count == 1, let match = matches.first, match.isEnabled == enabled,
                match.action != nil, match.target != nil
            else {
                let states = buttons.map {
                    "\($0.title) / \($0.accessibilityLabel() ?? "-") / \($0.isEnabled) / \($0.action != nil) / \($0.target != nil)"
                }
                fatalError("Incorrect Glance control \(name) at step \(step): \(states)")
            }
            return match
        }
        let address = button("Address bar", enabled: step != 2)
        let primary = button("Open in Work", enabled: step == 2)
        let chooser = button("Choose Space", enabled: step != 3)
        let hint = step == 2 ? "Connection is not secure" : ""
        precondition((address.accessibilityHelp() ?? "") == hint && (address.cell?.accessibilityHelp() ?? "") == hint)
        let profile = controls(root, NSTextField.self).filter { $0.stringValue == "Team" }
        precondition(profile.count == 1)
        let host = controls(address, NSTextField.self)
        precondition(host.map(\.stringValue) == ["glance.invalid"])
        let captions = controls(primary, NSTextField.self)
        precondition(captions.map(\.stringValue) == ["Open in Work", "⌘O"])
        func rect(_ view: NSView) -> NSRect {
            let frame = view.convert(view.bounds, to: root)
            precondition(
                !view.isHiddenOrHasHiddenAncestor && !frame.isEmpty && root.bounds.contains(frame),
                "Clipped Glance control at step \(step)")
            return frame
        }
        let fields: [NSView] = [profile[0], address, primary, chooser]
        let frames = fields.map { rect($0) }
        precondition(
            zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX && $0.minY < $1.maxY && $0.maxY > $1.minY })
        precondition(rect(address).contains(rect(host[0])))
        precondition(captions.allSatisfy { rect(primary).contains(rect($0)) })
        return [address, primary, chooser]
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.activationPolicy() == .prohibited && !app.isActive && app.keyWindow == nil)
        guard let pointer = aven_glance_probe_create(1) else { fatalError("Glance factory failed") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        var pending: [Data] = []
        host.onIntent = { pending.append($0) }
        host.lifecycle(0)
        host.resize(CGSize(width: 860, height: 60))
        let root = host.root
        func settle(_ expected: [String] = []) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            hidden(root)
            precondition(pending == expected.map { Data($0.utf8) }, "Unexpected Glance intent")
            pending.removeAll()
        }
        var incorrectNames: [Int] = []
        func show(_ step: Int) -> [NSButton] {
            hidden(root)
            precondition(host.updateSnapshot(Data(String(step).utf8)))
            root.layoutSubtreeIfNeeded()
            let buttons = check(root, step: step)
            let menu = buttons[2]
            if menu.accessibilityLabel() != "Choose Space" { incorrectNames.append(step) }
            return buttons
        }
        cleared(root)
        let first = show(1)
        guard let target = first[0].target, let selector = first[0].action else { fatalError("No address target") }
        first[1].performClick(nil)
        settle()
        first[0].performClick(nil)
        settle(["edit"])
        cleared(root, retired: first)

        host.resize(CGSize(width: 620, height: 60))
        let second = show(2)
        // Deliver the original target and selector as if an old click were still queued.
        precondition(app.sendAction(selector, to: target, from: first[0]))
        second[0].performClick(nil)
        settle()
        second[1].performClick(nil)
        settle(["promote"])
        cleared(root, retired: second)

        let third = show(3)
        third[1].performClick(nil)
        settle()
        precondition(host.updateSnapshot(Data("4".utf8)))
        cleared(root, retired: third)
        third[0].performClick(nil)
        settle()
        precondition(host.close() == nil && pending.isEmpty)
        hidden(root)
        precondition(
            incorrectNames.isEmpty, "After all interactions, incorrect Choose Space label at steps \(incorrectNames)")
        print("PASS: hidden AppKit Glance header")
    }
}
