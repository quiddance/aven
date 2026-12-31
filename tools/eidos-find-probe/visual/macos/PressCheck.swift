import AppKit

/// Guest-only AppKit tracking check. cacheDisplay can omit the layer fill even when the cell highlights.
@MainActor
final class PressCheck {
    enum Target: String {
        case next = "find.next"
        case close = "find.close"

        var label: String { self == .close ? "Close Find" : "Find Next" }
    }

    private let target: Target
    private let window: NSWindow
    private let root: NSView
    private let panel: CGRect
    private let button: NSButton
    private let enabled: Bool
    private var actions = [String]()
    private var fill: Int { Int(((button.layer?.backgroundColor?.alpha ?? 0) * 255).rounded()) }

    init(window: NSWindow, root: NSView, panel: CGRect, button: NSButton, enabled: Bool, target: Target = .next) {
        self.target = target
        self.window = window
        self.root = root
        self.panel = panel
        self.button = button
        self.enabled = enabled
    }

    func receive(_ data: Data) {
        let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        actions.append(payload?["action"] as? String ?? "unexpected")
    }

    private func event(_ type: NSEvent.EventType, outside: Bool = false) throws -> NSEvent {
        let center: CGPoint
        if target == .close {
            let rect = button.convert(button.bounds, to: root)
            guard !button.isHiddenOrHasHiddenAncestor, button.visibleRect.contains(button.bounds),
                panel.contains(rect)
            else {
                log("Close bounds \(rect) visible \(button.visibleRect) panel \(panel)")
                throw Issue.image
            }
            center = CGPoint(x: rect.midX, y: rect.midY)
        } else {
            center = CGPoint(x: panel.maxX - 57, y: panel.midY)
        }
        let point = outside ? CGPoint(x: panel.midX, y: panel.midY) : center
        let location = root.convert(point, to: nil)
        guard NSApp.isActive, NSApp.keyWindow === window, window.isKeyWindow, window.isVisible,
            window.contentView === root, button.window === window, button.isDescendant(of: root),
            button.isEnabled == enabled, button.accessibilityIdentifier() == target.rawValue,
            button.accessibilityLabel() == target.label, button.layer != nil,
            root.visibleRect.contains(panel), panel.contains(point),
            button.bounds.contains(button.convert(point, from: root)) == !outside,
            let parent = root.superview, let hit = root.hitTest(root.convert(point, to: parent)),
            hit.window === window, hit === root || hit.isDescendant(of: root),
            outside || hit === button || hit.isDescendant(of: button),
            NSWindow.windowNumber(at: window.convertPoint(toScreen: location), belowWindowWithWindowNumber: 0)
                == window.windowNumber,
            let event = NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: type == .mouseMoved ? 0 : 1,
                pressure: type == .leftMouseDown || type == .leftMouseDragged ? 1 : 0),
            event.window === window
        else { throw Issue.activation }
        return event
    }

    private enum Gesture: String {
        case click, cancel, returnInside
    }

    private func track(_ gesture: Gesture) async throws {
        let before = actions
        let activate = enabled && gesture != .cancel
        let expected = activate ? before + [target.rawValue] : before
        // Sample each position before dispatching the next drag or release into AppKit's tracking loop.
        let positions = gesture == .click ? [false] : gesture == .cancel ? [false, true] : [false, true, false]
        var index = 0
        var observed = true
        let timer = Timer(timeInterval: 0.08, repeats: true) { [self] timer in
            MainActor.assumeIsolated {
                let outside = positions[index]
                let pressed = enabled && !outside
                log(
                    "\(gesture.rawValue) enabled=\(enabled) outside=\(outside) highlighted=\(button.isHighlighted) alpha=\(fill)"
                )
                if button.isHighlighted != pressed || fill != (pressed ? 36 : 0) || actions != before {
                    observed = false
                }
                index += 1
                let release = index == positions.count
                if release { timer.invalidate() }
                guard
                    let next = try? event(
                        release ? .leftMouseUp : .leftMouseDragged,
                        outside: release ? outside : positions[index])
                else {
                    log("Lost owned \(target.label) target during tracking")
                    exit(1)
                }
                NSApp.postEvent(next, atStart: true)
            }
        }
        timer.fireDate = Date(timeIntervalSinceNow: 0.08)
        defer { timer.invalidate() }
        let down = try event(.leftMouseDown)
        RunLoop.main.add(timer, forMode: .eventTracking)
        RunLoop.main.add(timer, forMode: .common)
        // A blocked tracking loop cannot service a main-thread timeout.
        let label = target.label
        let watchdog = DispatchWorkItem {
            FileHandle.standardError.write(Data("\(label) tracking timed out\n".utf8))
            exit(1)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
        defer { watchdog.cancel() }
        window.sendEvent(down)
        if index < positions.count {
            // Disabled controls can return without tracking. An early enabled return is a failure.
            timer.invalidate()
            observed = !enabled && !button.isHighlighted && fill == 0 && actions == before
            window.sendEvent(try event(.leftMouseUp, outside: index > 0 && positions[index]))
        }
        // Drain the host's deferred flush and then its deferred intent delivery.
        for _ in 0..<2 {
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
        log("\(gesture.rawValue) enabled=\(enabled) released alpha=\(fill) actions=\(actions.count)")
        guard !button.isHighlighted, fill == 0 || (activate && fill == 20), actions == expected
        else { throw Issue.submission }
        guard observed else { throw Issue.image }
    }

    func run() async throws {
        guard !button.isHighlighted, actions.isEmpty else { throw Issue.state }
        try await track(.click)
        if target == .close { return }
        if enabled {
            try await track(.cancel)
            try await track(.returnInside)
        }

        // Independent receiver diagnostic. Local moves do not establish physical cursor tracking.
        guard
            button.trackingAreas.contains(where: {
                ($0.owner as? NSButton) === button && $0.options.contains(.mouseMoved)
            })
        else { throw Issue.state }
        for outside in [false, true] {
            button.mouseMoved(with: try event(.mouseMoved, outside: outside))
            log("Direct movement outside=\(outside) hover alpha=\(fill)")
            guard fill == (enabled && !outside ? 20 : 0) else { throw Issue.image }
        }
        guard actions == (enabled ? ["find.next", "find.next"] : []) else { throw Issue.submission }
    }
}
