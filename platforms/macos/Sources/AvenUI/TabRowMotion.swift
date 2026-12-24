import AvenKit
import SwiftUI

typealias TabStackOrder = SidebarRows

/// Keep the final list mounted. The lazy stack can discard a deleted view
/// immediately, so paint its inert label separately until it fades away.
@Observable
final class TabRowTransition {
    struct Snapshot: Equatable {
        let space: AvenSpace
        let order: TabStackOrder
        let tabs: [UUID: AvenTab]
        let enabled: Bool

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.space.id == rhs.space.id && lhs.space.profileID == rhs.space.profileID
                && lhs.enabled == rhs.enabled && lhs.order.regular == rhs.order.regular
        }
    }

    struct Position {
        var offset: CGFloat = 0
        var opacity: Double = 1
    }

    static let duration = 0.24
    private static let pitch: CGFloat = 37 + ConnectedTabBackground.spacing
    let id = UUID()
    let previous: Snapshot
    let departures: [TabStackItem]
    private let starts: [TabStackItem: Position]
    var progress = 0.0

    init?(from old: Snapshot, to new: Snapshot, interrupting prior: TabRowTransition?) {
        let before = old.order.regular
        let after = new.order.regular
        guard old.enabled, new.enabled, old.space.id == new.space.id, old.space.profileID == new.space.profileID,
            before.count != after.count
        else { return nil }
        previous = old
        let indices = Dictionary(before.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let remaining = Set(after)
        let removed = before.filter { !remaining.contains($0) }
        // A pin or split can change the projection without opening or closing a tab.
        for case .tab(let id) in removed where new.tabs[id] != nil { return nil }
        // Never materialize an entire archived Space just to animate a batch close.
        departures = removed.count == 1 ? removed : []
        var positions = [TabStackItem: Position]()
        for (index, item) in after.enumerated() {
            if let origin = indices[item] {
                var start = prior?.position(item) ?? Position()
                start.offset += CGFloat(origin - index) * Self.pitch
                if start.offset != 0 || start.opacity < 1 { positions[item] = start }
            } else {
                if case .tab(let id) = item, old.tabs[id] != nil { return nil }
                positions[item] = Position(offset: -7, opacity: 0)
            }
        }
        for item in departures {
            var start = prior?.position(item) ?? Position()
            start.offset += CGFloat(indices[item] ?? 0) * Self.pitch
            positions[item] = start
        }
        starts = positions
    }

    private static func ease(_ fraction: Double) -> Double {
        let t = min(1, max(0, fraction))
        return t * t * (3 - 2 * t)
    }

    func position(_ item: TabStackItem) -> Position {
        guard let start = starts[item] else { return Position() }
        if departures.contains(item) {
            let exit = Self.ease(progress / 0.55)
            return Position(offset: start.offset - 7 * exit, opacity: start.opacity * (1 - exit))
        }
        let fade = Self.ease((progress - 0.3) / 0.7)
        return Position(
            offset: start.offset * (1 - Self.ease(progress)),
            opacity: start.opacity + (1 - start.opacity) * fade)
    }
}

// Observe the clock only inside the modifiers of mounted, moving rows.
private struct TabRowPresentation: ViewModifier {
    let item: TabStackItem
    let motion: TabRowTransition?

    func body(content: Content) -> some View {
        let position = motion?.position(item) ?? TabRowTransition.Position()
        // Keep descendant hover animations in row-local coordinates. Otherwise the
        // hovered label can interpolate the stack's new origin as well as our offset.
        content.geometryGroup().opacity(position.opacity).offset(y: position.offset)
    }
}

struct TabRowsMoving: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct RegularTabRows<Row: View, Exit: View>: View {
    let snapshot: TabRowTransition.Snapshot
    @ViewBuilder let row: (UUID) -> Row
    @ViewBuilder let departing: (UUID, TabRowTransition.Snapshot) -> Exit
    @State private var motion: TabRowTransition?

    var body: some View {
        let current =
            snapshot.enabled && snapshot.space.id == motion?.previous.space.id
                && snapshot.space.profileID == motion?.previous.space.profileID ? motion : nil
        LazyVStack(spacing: ConnectedTabBackground.spacing) {
            ForEach(snapshot.order.regular, id: \.self) { item in
                if case .tab(let id) = item {
                    ZStack { row(id) }
                        .modifier(ConnectedTabBackground(connection: snapshot.order.connections[id]))
                        .modifier(TabRowPresentation(item: item, motion: current))
                }
            }
        }
        .overlay(alignment: .top) {
            if let current {
                ForEach(current.departures, id: \.self) { item in
                    if case .tab(let id) = item {
                        departing(id, current.previous)
                            .modifier(ConnectedTabBackground(connection: current.previous.order.connections[id]))
                            .modifier(TabRowPresentation(item: item, motion: current))
                            .environment(\.quickViewCoordinator, nil)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .preference(key: TabRowsMoving.self, value: current != nil)
        .onChange(of: snapshot) { old, new in
            motion = TabRowTransition(from: old, to: new, interrupting: motion)
        }
        .task(id: motion?.id) {
            guard let id = motion?.id else { return }
            let start = CACurrentMediaTime()
            while !Task.isCancelled && motion?.id == id {
                let t = (CACurrentMediaTime() - start) / TabRowTransition.duration
                if t >= 1 { motion = nil; break }
                motion?.progress = t
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }
}

struct TabRowMotion: ViewModifier {
    let item: TabStackItem
    @Environment(\.sidebarTracksRowBounds) private var tracksRowBounds
    func body(content: Content) -> some View {
        content
            .anchorPreference(key: SidebarRowBounds.self, value: .bounds) { tracksRowBounds ? [.row(item): $0] : [:] }
    }
}
