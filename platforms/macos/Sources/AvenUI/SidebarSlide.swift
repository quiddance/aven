import SwiftUI

/// Only hover uses the preparation interval. Direct reveals (including split drags)
/// can still insert the panel immediately with the caller's transition.
enum SidebarSlide: Equatable {
    case idle
    case preparing
    case departing(UUID)
    case reentering(UUID)

    var departure: UUID? {
        switch self {
        case .departing(let token), .reentering(let token): token
        default: nil
        }
    }

    mutating func prepare() {
        self = departure.map(Self.reentering) ?? .preparing
    }

    mutating func cancelPreparation() {
        if case .reentering(let token) = self { self = .departing(token) }
        if self == .preparing { self = .idle }
    }

    mutating func finish(_ token: UUID) {
        guard departure == token else { return }
        self = self == .reentering(token) ? .preparing : .idle
    }
}

struct SidebarSlideSurface: ViewModifier {
    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.1) : .timingCurve(0.22, 1, 0.36, 1, duration: 0.18)
    }

    private struct Request: Equatable {
        let shown: Bool
        let departure: UUID?
    }

    let shown: Bool
    let edge: Edge
    let width: CGFloat
    @Binding var phase: SidebarSlide
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presented: Bool

    init(shown: Bool, edge: Edge, width: CGFloat, phase: Binding<SidebarSlide>) {
        self.shown = shown
        self.edge = edge
        self.width = width
        _phase = phase
        _presented = State(initialValue: shown)
    }

    func body(content: Content) -> some View {
        let hiddenOffset = (edge == .leading ? -1 : 1) * (width + 32)
        let request = Request(shown: shown, departure: phase.departure)
        content
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .disabled(!shown)
            .environment(\.sidebarDropEnabled, shown)
            .geometryGroup()
            .opacity(reduceMotion && !presented ? 0 : 1)
            .offset(x: presented || reduceMotion ? 0 : hiddenOffset)
            .task(id: request) {
                // Commit availability and drop geometry before changing the surface transform.
                // The animation transaction only writes local presentation state.
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(Self.animation(reduceMotion: reduceMotion), completionCriteria: .removed) {
                    presented = request.shown
                } completion: {
                    if let token = request.departure { phase.finish(token) }
                }
            }
    }
}
