import AppKit
import AvenKit
import SwiftUI

struct SplitDivider: Identifiable {
    enum ID: Hashable { case primary, secondary, top, bottom, left, right }
    enum Axis { case horizontal, vertical }
    let id: ID
    let axis: Axis
    let frame: CGRect
    let fraction: WritableKeyPath<SplitSizing, Double>
    let length: CGFloat
    let range: ClosedRange<Double>
    var midpoint = 0.5

    var title: String {
        switch id {
        case .top: "Resize top pages"
        case .bottom: "Resize bottom pages"
        case .left: "Resize left pages"
        case .right: "Resize right pages"
        default: axis == .horizontal ? "Resize pages horizontally" : "Resize pages vertically"
        }
    }
}

extension SplitLayout {
    func dividers(in bounds: CGRect, sizing: SplitSizing? = nil) -> [SplitDivider] {
        let sizes = sizing.flatMap { $0.isValid(for: self) ? $0 : nil } ?? .defaults(for: self)
        let panes = frames(in: bounds, sizing: sizes)
        func divider(
            _ id: SplitDivider.ID, _ a: CGRect, _ b: CGRect, _ axis: SplitDivider.Axis,
            _ fraction: WritableKeyPath<SplitSizing, Double>
        ) -> SplitDivider {
            let horizontal = axis == .horizontal
            let frame =
                horizontal
                ? CGRect(x: a.maxX, y: a.minY, width: max(0, b.minX - a.maxX), height: a.height)
                : CGRect(x: a.minX, y: a.maxY, width: a.width, height: max(0, b.minY - a.maxY))
            let length = max(1, horizontal ? a.width + b.width : a.height + b.height)
            let minimum = min(horizontal ? 160.0 : 120.0, length / 2) / length
            return SplitDivider(
                id: id, axis: axis, frame: frame, fraction: fraction, length: length,
                range: minimum...(1 - minimum))
        }
        switch self {
        case .sideBySide, .stacked:
            return [divider(.primary, panes[0], panes[1], self == .sideBySide ? .horizontal : .vertical, \.primary)]
        case .columns:
            let length = max(1, panes.reduce(0) { $0 + $1.width })
            let minimum = min(160, length / 3) / length
            let first = divider(.primary, panes[0], panes[1], .horizontal, \.primary)
            let second = divider(.secondary, panes[1], panes[2], .horizontal, \.secondary)
            return [
                SplitDivider(
                    id: .primary, axis: .horizontal, frame: first.frame, fraction: \.primary,
                    length: length, range: minimum...max(minimum, sizes.secondary - minimum),
                    midpoint: sizes.secondary / 2),
                SplitDivider(
                    id: .secondary, axis: .horizontal, frame: second.frame, fraction: \.secondary,
                    length: length, range: min(1 - minimum, sizes.primary + minimum)...(1 - minimum),
                    midpoint: (sizes.primary + 1) / 2),
            ]
        case .leadingColumn:
            return [
                divider(.primary, panes[0], panes[1].union(panes[2]), .horizontal, \.primary),
                divider(.secondary, panes[1], panes[2], .vertical, \.secondary),
            ]
        case .trailingColumn:
            return [
                divider(.primary, panes[0].union(panes[1]), panes[2], .horizontal, \.primary),
                divider(.secondary, panes[0], panes[1], .vertical, \.secondary),
            ]
        case .topRow:
            return [
                divider(.primary, panes[0], panes[1].union(panes[2]), .vertical, \.primary),
                divider(.secondary, panes[1], panes[2], .horizontal, \.secondary),
            ]
        case .bottomRow:
            return [
                divider(.primary, panes[0].union(panes[1]), panes[2], .vertical, \.primary),
                divider(.secondary, panes[0], panes[1], .horizontal, \.secondary),
            ]
        case .grid:
            let top = divider(.top, panes[0], panes[1], .horizontal, \.secondary)
            let bottom = divider(.bottom, panes[2], panes[3], .horizontal, \.tertiary)
            let left = divider(.left, panes[0], panes[2], .vertical, \.secondary)
            let right = divider(.right, panes[1], panes[3], .vertical, \.tertiary)
            switch sizes.gridAxis {
            case .rows:
                return [
                    top, bottom,
                    divider(
                        .primary, panes[0].union(panes[1]), panes[2].union(panes[3]),
                        .vertical, \.primary),
                ]
            case .columns:
                return [
                    left, right,
                    divider(
                        .primary, panes[0].union(panes[2]), panes[1].union(panes[3]),
                        .horizontal, \.primary),
                ]
            case nil: return [top, bottom, left, right]
            }
        }
    }
}

struct SplitResizeSession {
    let split: AvenSplit
    let divider: SplitDivider
    var sizing: SplitSizing
    private let initial: Double
    private(set) var snapped: Bool

    init(split: AvenSplit, divider: SplitDivider) {
        self.split = split
        self.divider = divider
        sizing = split.sizing ?? .defaults(for: split.layout)
        if split.layout == .grid, sizing.gridAxis == nil {
            sizing.gridAxis = divider.axis == .horizontal ? .rows : .columns
        }
        initial = sizing[keyPath: divider.fraction]
        snapped = abs(initial - divider.midpoint) * divider.length <= 8
    }

    mutating func update(translation: CGFloat) -> Bool {
        guard translation.isFinite else { return false }
        let proposed = initial + translation / divider.length
        let wasSnapped = snapped
        snapped =
            divider.range.contains(divider.midpoint)
            && abs(proposed - divider.midpoint) * divider.length <= (snapped ? 12 : 8)
        sizing[keyPath: divider.fraction] =
            snapped
            ? divider.midpoint : min(divider.range.upperBound, max(divider.range.lowerBound, proposed))
        return snapped && !wasSnapped
    }
}

struct SplitResizeHandle: View {
    let split: AvenSplit
    let divider: SplitDivider
    let value: Double
    let changed: (CGFloat) -> Void
    let finished: (Bool) -> Void
    let adjusted: (CGFloat) -> Void
    @State private var hovered = false
    @State private var cursorActive = false
    @State private var cancelled = false
    @GestureState private var dragging = false
    @FocusState private var focused: Bool

    var body: some View {
        Rectangle().fill(.clear).contentShape(Rectangle())
            .overlay {
                Capsule().fill(.primary.opacity(hovered || dragging || focused ? 0.8 : 0.5))
                    .frame(
                        width: divider.axis == .horizontal ? 2 : min(28, divider.frame.width),
                        height: divider.axis == .horizontal ? min(28, divider.frame.height) : 2
                    )
                    .allowsHitTesting(false)
            }
            .onHover(perform: hover)
            .focusable().focusEffectDisabled().focused($focused)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { event in
                        guard !cancelled else { return }
                        focused = true
                        changed(divider.axis == .horizontal ? event.translation.width : event.translation.height)
                    }
                    .onEnded { _ in
                        if !cancelled { finished(false) }
                        cancelled = false
                    }
            )
            .onChange(of: dragging) { _, active in
                cursor(hovered || active)
                if !active { cancelled = false; finished(true) }
            }
            .onExitCommand(perform: cancel)
            .onChange(of: divider.length) { cancel() }
            .onChange(of: split) { cancel() }
            .onMoveCommand { direction in
                switch (divider.axis, direction) {
                case (.horizontal, .left), (.vertical, .up): adjusted(-20)
                case (.horizontal, .right), (.vertical, .down): adjusted(20)
                default: break
                }
            }
            .accessibilityLabel(divider.title)
            .accessibilityValue("\(Int((value * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in adjusted(direction == .increment ? 20 : -20) }
            .help("Drag to resize. Snaps to equal sizes.")
            .onDisappear {
                cursor(false); finished(true)
            }
    }

    private func cancel() {
        if dragging { cancelled = true }
        finished(true)
    }

    private func hover(_ inside: Bool) {
        hovered = inside
        cursor(inside || dragging)
    }

    private func cursor(_ inside: Bool) {
        guard inside != cursorActive else { return }
        cursorActive = inside
        if inside {
            (divider.axis == .horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
        } else {
            NSCursor.pop()
        }
    }
}
