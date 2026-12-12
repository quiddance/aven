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
    @ObservedObject var swipeSession: SidebarSwipeSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: UUID
    @State private var slide: SidebarSpaceSlide?
    private let pane: (AvenSpace) -> Pane

    init(store: AvenStore, swipeSession: SidebarSwipeSession, @ViewBuilder pane: @escaping (AvenSpace) -> Pane) {
        self.store = store
        self.swipeSession = swipeSession
        self.pane = pane
        _displayed = State(initialValue: store.presentationWorkspace.selectedSpaceID)
    }

    private var panes: [AvenSpace] {
        let spaces = store.presentationWorkspace.spaces
        if let swipe = swipeSession.swipe, !reduceMotion {
            return swipe.panes.compactMap { id in spaces.first { $0.id == id } }
        }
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
                    let selected = space.id == store.presentationWorkspace.selectedSpaceID
                    let interactive = selected && slide == nil && swipeSession.swipe == nil
                    pane(space)
                        .frame(width: width, height: geometry.size.height)
                        .allowsHitTesting(interactive)
                        .accessibilityHidden(!selected)
                        .environment(\.sidebarDropEnabled, interactive)
                        .modifier(
                            SidebarSwipeOffset(
                                progress: swipeSession.progress, swipe: swipeSession.swipe,
                                layer: .space(space.id), width: width)
                        )
                        .offset(
                            x: reduceMotion
                                ? 0
                                : (space.id == slide?.outgoing.id ? -entering : 0)
                        )
                        .transition(.asymmetric(insertion: .offset(x: entering), removal: .identity))
                }
            }
            // Include corner badges in the clip without moving the Space contents.
            .padding(.top, 8)
            .clipped()
            .padding(.top, -8)
            .transaction { if swipeSession.swipe != nil { $0.disablesAnimations = true } }
        }
        .onChange(of: store.presentationWorkspace.selectedSpaceID) { showSelection() }
        .onChange(of: store.presentationWorkspace.spaces.map(\.id)) { cancelSwipe() }
        .onChange(of: swipeSession.swipe?.finished) {
            if swipeSession.swipe?.finished == true { cancelSwipe() }
        }
        .onChange(of: reduceMotion) { if reduceMotion { showSelection() } }
        .onDisappear {
            // A departing browser pane must not cancel a newer swipe that started in the drawer.
            if swipeSession.swipe?.librarySection == nil { cancelSwipe() }
        }
    }

    private func cancelSwipe() {
        swipeSession.cancel()
        swipeSession.selectionAnimating = false
        slide = nil
        displayed = store.presentationWorkspace.selectedSpaceID
    }

    private func showSelection() {
        let selection = store.presentationWorkspace.selectedSpaceID
        if let swipe = swipeSession.swipe, !swipe.finished, swipe.committedSpace == selection {
            displayed = selection
            return
        }
        if swipeSession.swipe?.finished == true {
            cancelSwipe()
            return
        }
        swipeSession.cancel()
        if reduceMotion {
            swipeSession.selectionAnimating = false
            slide = nil
            displayed = selection
            return
        }
        // Finish the current slide, then go straight to the latest selection.
        guard slide == nil, displayed != selection else { return }
        guard let next = SidebarSpaceSlide(from: displayed, to: selection, in: store.presentationWorkspace.spaces)
        else {
            displayed = selection
            return
        }
        swipeSession.selectionAnimating = true
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.24), completionCriteria: .removed) {
            slide = next
        } completion: {
            guard slide?.id == next.id else { return }
            displayed = selection
            slide = nil
            swipeSession.selectionAnimating = false
            showSelection()
        }
    }
}

enum SidebarSwipeLayer {
    case space(UUID), browser, drawer
}

struct SidebarSwipeOffset: ViewModifier {
    @ObservedObject var progress: SidebarSwipeProgress
    let swipe: SidebarSwipe?
    let layer: SidebarSwipeLayer
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var offset: CGFloat {
        guard let swipe, !reduceMotion else { return 0 }
        switch layer {
        case .space(let id): return swipe.offset(for: id, width: width, amount: progress.amount)
        case .browser: return swipe.panelOffset(drawer: false, width: width, amount: progress.amount)
        case .drawer: return swipe.panelOffset(drawer: true, width: width, amount: progress.amount)
        }
    }

    func body(content: Content) -> some View {
        content.offset(x: offset)
            .transaction { if let swipe, swipe.librarySection == nil { $0.disablesAnimations = true } }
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
