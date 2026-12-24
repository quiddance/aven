import AvenCore
import Foundation

// Candidate and current are 0 for none, 1 for hover, 2 for click, 3 for a priority panel.
// Native callers retain the pointer ID, ownership token and focus target.
@c(aven_core_popover_policy)
public func desktopPopoverPolicy(_ candidate: Int32, _ current: Int32, _ composing: Int32) -> Int32 {
    guard (1...3).contains(candidate), (0...3).contains(current), (0...1).contains(composing) else { return 0 }
    func panel(_ value: Int32) -> AnchoredPopover {
        AnchoredPopover(hover: value == 1, priority: value == 3 ? 1 : 0)
    }
    let next = panel(candidate)
    var flags: Int32 = next.takesPrecedence(over: current == 0 ? nil : panel(current)) ? 1 : 0
    if next.consumesOutsidePress { flags |= 2 }
    if AnchoredPopover.handlesEscape(composing: composing != 0) { flags |= 4 }
    return flags
}

// Window and anchor use local, unscaled coordinates. The caller supplies the
// measured panel size. On success the first four slots contain x, y, width, height.
@c(aven_core_popover_frame)
public func desktopPopoverFrame(_ direction: Int32, _ values: UnsafeMutablePointer<Double>?, _ count: Int32) -> Int32 {
    guard let edge = AnchoredPopover.Edge(rawValue: direction), let values, count == 8,
        (0..<8).allSatisfy({ values[$0].isFinite && abs(values[$0]) <= Double(Int32.max) })
    else { return 0 }
    let window = CGRect(x: 0, y: 0, width: values[0], height: values[1])
    let anchor = CGRect(x: values[2], y: values[3], width: values[4], height: values[5])
    let size = CGSize(width: values[6], height: values[7])
    let inset = AnchoredPopover.margin
    guard values[0] > 2 * inset, values[1] > 2 * inset, values[4] > 0, values[5] > 0,
        size.width > 0, size.height > 0, !window.intersection(anchor).isEmpty
    else { return 0 }
    let result = AnchoredPopover.frame(size: size, anchor: anchor, edge: edge, in: window.insetBy(dx: inset, dy: inset))
    values[0] = result.minX
    values[1] = result.minY
    values[2] = result.width
    values[3] = result.height
    return 1
}
