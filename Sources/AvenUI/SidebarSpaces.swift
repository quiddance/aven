import AvenKit
import SwiftUI

struct SidebarSpaceSlide {
    let id = UUID()
    let outgoing: AvenSpace
    let incoming: AvenSpace
    private let direction: CGFloat

    init?(from source: UUID, to destination: UUID, in spaces: [AvenSpace]) {
        guard source != destination, let from = spaces.firstIndex(where: { $0.id == source }),
            let to = spaces.firstIndex(where: { $0.id == destination })
        else { return nil }
        outgoing = spaces[from]
        incoming = spaces[to]
        direction = to > from ? 1 : -1
    }

    func incomingOffset(width: CGFloat) -> CGFloat { direction * width }
}

struct SidebarSpaces<Pane: View>: View {
    @ObservedObject var store: AvenStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: UUID
    @State private var slide: SidebarSpaceSlide?
    private let pane: (AvenSpace) -> Pane

    init(store: AvenStore, @ViewBuilder pane: @escaping (AvenSpace) -> Pane) {
        self.store = store
        self.pane = pane
        _displayed = State(initialValue: store.workspace.selectedSpaceID)
    }

    private var panes: [AvenSpace] {
        let spaces = store.workspace.spaces
        guard let slide else { return [spaces.first { $0.id == displayed } ?? store.space] }
        return [slide.outgoing, slide.incoming].map { snapshot in
            spaces.first { $0.id == snapshot.id } ?? snapshot
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let entering = slide?.incomingOffset(width: width) ?? 0
            ZStack {
                ForEach(panes) { space in
                    let selected = space.id == store.workspace.selectedSpaceID
                    let interactive = selected && slide == nil
                    pane(space)
                        .frame(width: width, height: geometry.size.height)
                        .allowsHitTesting(interactive)
                        .accessibilityHidden(!selected)
                        .environment(\.sidebarDropEnabled, interactive)
                        .offset(x: space.id == slide?.outgoing.id ? -entering : 0)
                        .transition(.asymmetric(insertion: .offset(x: entering), removal: .identity))
                }
            }
            .clipped()
        }
        .onChange(of: store.workspace.selectedSpaceID) { showSelection() }
        .onChange(of: reduceMotion) { if reduceMotion { showSelection() } }
    }

    private func showSelection() {
        let selection = store.workspace.selectedSpaceID
        if reduceMotion {
            slide = nil
            displayed = selection
            return
        }
        // Finish the current slide, then go straight to the latest selection.
        guard slide == nil, displayed != selection else { return }
        guard let next = SidebarSpaceSlide(from: displayed, to: selection, in: store.workspace.spaces) else {
            displayed = selection
            return
        }
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.24), completionCriteria: .removed) {
            slide = next
        } completion: {
            guard slide?.id == next.id else { return }
            displayed = selection
            slide = nil
            showSelection()
        }
    }
}

private struct SidebarDropEnabled: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var sidebarDropEnabled: Bool {
        get { self[SidebarDropEnabled.self] }
        set { self[SidebarDropEnabled.self] = newValue }
    }
}
