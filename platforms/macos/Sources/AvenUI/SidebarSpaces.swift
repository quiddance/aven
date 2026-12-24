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

private struct PreparingSpace: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    var preparingSpace: UUID? {
        get { self[PreparingSpace.self] }
        set { self[PreparingSpace.self] = newValue }
    }
}

struct SidebarSpaces<Pane: View>: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var swipeSession: SidebarSwipeSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.preparingSpace) private var preparingSpace
    @State private var displayed: UUID
    @State private var slide: SidebarSpaceSlide?
    @State private var moving: UUID?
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
        if let preparingSpace, let next = spaces.first(where: { $0.id == preparingSpace && $0.protection == nil }) {
            return [next]
        }
        if swipeSession.nativeDestination != nil { return [store.space] }
        guard let slide else { return [spaces.first { $0.id == displayed } ?? store.space] }
        return [slide.outgoing, slide.incoming].map { snapshot in
            spaces.first { $0.id == snapshot.id } ?? snapshot
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let entering = slide?.incomingOffset(width: width) ?? 0
            let started = moving == slide?.id
            ZStack {
                ForEach(panes) { space in
                    let selected = space.id == store.presentationWorkspace.selectedSpaceID
                    let interactive =
                        selected && space.id == displayed && store.librarySection == nil && slide == nil
                        && swipeSession.swipe == nil && swipeSession.nativeDestination == nil
                    pane(space)
                        .frame(width: width, height: geometry.size.height)
                        .backgroundPreferenceValue(TabRowsMoving.self) { moving in
                            // Never reuse a frozen frame of a departing tab on a later Space switch.
                            SpacePaneMarker(id: space.id, single: !moving && slide == nil && swipeSession.swipe == nil)
                        }
                        .allowsHitTesting(interactive)
                        .accessibilityHidden(!selected)
                        .environment(\.sidebarDropEnabled, dropEnabled && interactive)
                        .geometryGroup()
                        .modifier(
                            SidebarSwipeOffset(
                                progress: swipeSession.progress, swipe: swipeSession.swipe,
                                space: space.id, width: width)
                        )
                        .offset(
                            x: reduceMotion
                                ? 0 : (space.id == slide?.incoming.id ? entering : 0) - (started ? entering : 0)
                        )
                        .transition(.identity)
                }
            }
            // Include corner badges in the clip without moving the Space contents.
            .padding(.top, 8)
            .clipped()
            .padding(.top, -8)
            .transaction { if swipeSession.swipe != nil { $0.disablesAnimations = true } }
        }
        .task(id: slide?.id) {
            guard let slide else { return }
            // Let the incoming list lay out at the edge before starting its motion.
            await Task.yield()
            guard !Task.isCancelled, self.slide?.id == slide.id else { return }
            animate(slide)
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
        if swipeSession.nativeDestination != nil {
            displayed = selection
            slide = nil
            return
        }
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
        slide = next
    }

    private func animate(_ next: SidebarSpaceSlide) {
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.24), completionCriteria: .removed) {
            moving = next.id
        } completion: {
            guard slide?.id == next.id else { return }
            displayed = next.incoming.id
            slide = nil
            swipeSession.selectionAnimating = false
            showSelection()
        }
    }
}

struct SidebarSwipeOffset: ViewModifier {
    @ObservedObject var progress: SidebarSwipeProgress
    let swipe: SidebarSwipe?
    let space: UUID
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let offset = reduceMotion ? 0 : swipe?.offset(for: space, width: width, amount: progress.amount) ?? 0
        content.offset(x: offset)
            .transaction { if let swipe, swipe.librarySection == nil { $0.disablesAnimations = true } }
    }
}

/// Drive the same width and opacity properties during a swipe and a button transition.
/// Keep sample observation below AvenView so a gesture does not rebuild the browser.
struct DrawerTransition: ViewModifier {
    enum Layer {
        case panel, reservation, sidebar, drawer, page
    }

    @ObservedObject var progress: SidebarSwipeProgress
    let swipe: SidebarSwipe?
    let section: LibrarySection?
    let layer: Layer
    let sidebarWidth: CGFloat
    let drawerWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let fraction =
            swipe?.drawerFraction(amount: progress.amount, reduceMotion: reduceMotion)
            ?? (section == nil ? 0 : 1)
        switch layer {
        case .panel:
            content.frame(width: sidebarWidth + (drawerWidth - sidebarWidth) * fraction)
        case .reservation:
            // A covered page keeps its browser viewport. Only Media shares
            // the visible content area with the live page.
            content.frame(width: section == .media ? drawerWidth * fraction : 0)
        case .sidebar:
            content.opacity(1 - fraction)
        case .drawer:
            content.opacity(fraction)
        case .page:
            content.opacity(section == .media ? 1 : 1 - fraction)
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
