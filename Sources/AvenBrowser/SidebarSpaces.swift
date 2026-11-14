import AvenCore
import SwiftUI

package struct SidebarSpaceSlide {
    let id = UUID()
    package let outgoing: AvenSpace
    package let incoming: AvenSpace
    private let direction: CGFloat

    package init?(from source: UUID, to destination: UUID, in spaces: [AvenSpace]) {
        guard source != destination, let from = spaces.firstIndex(where: { $0.id == source }),
            let to = spaces.firstIndex(where: { $0.id == destination })
        else { return nil }
        outgoing = spaces[from]
        incoming = spaces[to]
        direction = to > from ? 1 : -1
    }

    package func incomingOffset(width: CGFloat) -> CGFloat { direction * width }
}

package struct SidebarSpaces<Pane: View>: View {
    private let readWorkspace: () -> Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: UUID
    @State private var slide: SidebarSpaceSlide?
    private let pane: (AvenSpace) -> Pane

    package init(workspace: @escaping () -> Workspace, @ViewBuilder pane: @escaping (AvenSpace) -> Pane) {
        readWorkspace = workspace
        self.pane = pane
        _displayed = State(initialValue: workspace().selectedSpaceID)
    }

    private func panes(in workspace: Workspace) -> [AvenSpace] {
        let spaces = workspace.spaces
        guard let slide else {
            return (spaces.first { $0.id == displayed } ?? spaces.first { $0.id == workspace.selectedSpaceID })
                .map { [$0] } ?? []
        }
        return [slide.outgoing, slide.incoming].map { snapshot in
            spaces.first { $0.id == snapshot.id } ?? snapshot
        }
    }

    package var body: some View {
        let workspace = readWorkspace()
        let selection = workspace.selectedSpaceID
        GeometryReader { geometry in
            let width = geometry.size.width
            let entering = slide?.incomingOffset(width: width) ?? 0
            ZStack {
                ForEach(panes(in: workspace)) { space in
                    let selected = space.id == selection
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
        .onChange(of: selection) { showSelection() }
        .onChange(of: reduceMotion) { if reduceMotion { showSelection() } }
    }

    private func showSelection() {
        let workspace = readWorkspace()
        let selection = workspace.selectedSpaceID
        if reduceMotion {
            slide = nil
            displayed = selection
            return
        }
        // Finish the current slide, then go straight to the latest selection.
        guard slide == nil, displayed != selection else { return }
        guard let next = SidebarSpaceSlide(from: displayed, to: selection, in: workspace.spaces) else {
            displayed = selection
            return
        }
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.24), completionCriteria: .removed) {
            slide = next
        } completion: {
            guard slide?.id == next.id else { return }
            displayed = next.incoming.id
            slide = nil
            showSelection()
        }
    }
}

private struct SidebarDropEnabled: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    package var sidebarDropEnabled: Bool {
        get { self[SidebarDropEnabled.self] }
        set { self[SidebarDropEnabled.self] = newValue }
    }
}
