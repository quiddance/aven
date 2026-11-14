#if os(iOS)
    import AvenCore
    import SwiftUI
    import UniformTypeIdentifiers

    @MainActor
    struct TouchTabDrag {
        struct Session {
            let tab: UUID
            let token = UUID()

            var provider: NSItemProvider {
                let provider = NSItemProvider()
                let data = Data(token.uuidString.utf8)
                provider.registerDataRepresentation(
                    forTypeIdentifier: TouchTabDrag.type.identifier, visibility: .ownProcess
                ) { finish in
                    finish(data, nil)
                    return nil
                }
                return provider
            }
        }

        struct Cue: Equatable {
            let surface: UUID
            let placement: WorkspacePlacement
            let edge: VerticalEdge?
        }

        nonisolated static let type = UTType(exportedAs: "dev.aven.browser.workspace-tab")
        let tracking = TouchDragTracking()
        var session: Session?
        var cue: Cue?
        var acceptedDropToken: UUID?

        mutating func start(_ id: UUID) -> NSItemProvider {
            let next = Session(tab: id)
            session = next
            cue = nil
            acceptedDropToken = nil
            return next.provider
        }
    }

    struct TouchDragGrip: UIViewRepresentable {
        let title: String
        let item: () -> NSItemProvider
        let tracking: TouchDragTracking
        let finish: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator(item, tracking: tracking, finish: finish) }

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            let image = UIImageView(image: UIImage(systemName: "line.3.horizontal"))
            image.translatesAutoresizingMaskIntoConstraints = false
            image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            image.tintColor = .tertiaryLabel
            view.addSubview(image)
            NSLayoutConstraint.activate([
                image.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                image.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            ])
            let interaction = UIDragInteraction(delegate: context.coordinator)
            interaction.isEnabled = true
            view.addInteraction(interaction)
            view.isAccessibilityElement = true
            view.accessibilityTraits = .image
            return view
        }

        func updateUIView(_ view: UIView, context: Context) {
            context.coordinator.item = item
            context.coordinator.finish = finish
            view.accessibilityLabel = title
            view.accessibilityIdentifier = title
        }

        final class Coordinator: NSObject, UIDragInteractionDelegate {
            var item: () -> NSItemProvider
            let tracking: TouchDragTracking
            var finish: () -> Void

            init(_ item: @escaping () -> NSItemProvider, tracking: TouchDragTracking, finish: @escaping () -> Void) {
                self.item = item
                self.tracking = tracking
                self.finish = finish
            }

            func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession)
                -> [UIDragItem]
            {
                [UIDragItem(itemProvider: item())]
            }

            func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: any UIDragSession) {
                dragInteraction(interaction, sessionDidMove: session)
            }

            func dragInteraction(_ interaction: UIDragInteraction, sessionDidMove session: any UIDragSession) {
                guard let window = interaction.view?.window else { return }
                tracking.move(to: session.location(in: window), in: window)
            }

            func dragInteraction(
                _ interaction: UIDragInteraction, session: any UIDragSession, willEndWith operation: UIDropOperation
            ) {
                tracking.stop()
            }

            func dragInteraction(
                _ interaction: UIDragInteraction, session: any UIDragSession, didEndWith operation: UIDropOperation
            ) {
                finish()
            }

            func dragInteraction(
                _ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: any UIDragSession
            )
                -> Bool
            {
                true
            }

            func dragInteraction(
                _ interaction: UIDragInteraction, sessionAllowsMoveOperation session: any UIDragSession
            )
                -> Bool
            {
                true
            }
        }
    }

    struct TouchTabDrop: DropDelegate {
        let surface: UUID
        @Binding var drag: TouchTabDrag
        let resolve: (UUID, CGPoint) -> (WorkspacePlacement, VerticalEdge?)?
        let commit: (UUID, WorkspacePlacement) -> Void
        let feedback: (TouchTabDrag.Cue) -> Void

        func validateDrop(info: DropInfo) -> Bool { proposed(info) != nil }

        func dropEntered(info: DropInfo) { _ = update(info) }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            DropProposal(operation: update(info) ? .move : .forbidden)
        }

        func dropExited(info: DropInfo) {
            if drag.cue?.surface == surface { drag.cue = nil }
        }

        func performDrop(info: DropInfo) -> Bool {
            defer { if drag.cue?.surface == surface { drag.cue = nil } }
            guard let session = drag.session, let cue = proposed(info),
                let provider = info.itemProviders(for: [TouchTabDrag.type]).first
            else { return false }
            drag.acceptedDropToken = session.token
            provider.loadDataRepresentation(forTypeIdentifier: TouchTabDrag.type.identifier) { data, _ in
                DispatchQueue.main.async {
                    guard drag.session?.token == session.token else { return }
                    drag.session = nil
                    drag.cue = nil
                    drag.acceptedDropToken = nil
                    guard let data, String(decoding: data, as: UTF8.self) == session.token.uuidString else { return }
                    commit(session.tab, cue.placement)
                }
            }
            return true
        }

        private func proposed(_ info: DropInfo) -> TouchTabDrag.Cue? {
            guard let id = drag.session?.tab, let (target, edge) = resolve(id, info.location) else { return nil }
            return TouchTabDrag.Cue(surface: surface, placement: target, edge: edge)
        }

        private func update(_ info: DropInfo) -> Bool {
            let next = proposed(info)
            if drag.cue != next {
                drag.cue = next
                if let next { feedback(next) }
            }
            return next != nil
        }
    }

    struct TouchTabTarget: ViewModifier {
        @State private var surface = UUID()
        @Environment(\.sidebarDropEnabled) private var dropEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Binding var drag: TouchTabDrag
        let resolve: (UUID, CGPoint) -> (WorkspacePlacement, VerticalEdge?)?
        let commit: (UUID, WorkspacePlacement) -> Void
        let haptics: Bool

        private var cue: TouchTabDrag.Cue? { drag.cue?.surface == surface ? drag.cue : nil }

        func body(content: Content) -> some View {
            content
                .contentShape(Rectangle())
                .overlay {
                    if cue?.edge == nil, let cue {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.tint.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [3, 4]))
                            .background(.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(alignment: .trailing) {
                                if cue.placement.groupWith != nil {
                                    Image(systemName: "folder.badge.plus")
                                        .foregroundStyle(.tint)
                                        .padding(.trailing, 12)
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: cue?.edge == .bottom ? .bottom : .top) {
                    if cue?.edge != nil {
                        Capsule().fill(.tint).frame(height: 2).padding(.horizontal, 8)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.9), value: cue)
                .onDrop(
                    of: [TouchTabDrag.type],
                    delegate: TouchTabDrop(
                        surface: surface, drag: $drag,
                        resolve: { id, point in dropEnabled ? resolve(id, point) : nil },
                        commit: commit,
                        feedback: { _ in if haptics { UISelectionFeedbackGenerator().selectionChanged() } }))
        }
    }
#endif
