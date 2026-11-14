#if os(iOS)
    import AvenCore
    import SwiftUI

    struct TouchSpaceManager<Options: View>: View {
        @ObservedObject var store: WebKitWorkspace
        @Binding var drag: TouchTabDrag
        let actions: WorkspaceSidebarActions
        let options: (AvenSpace) -> Options
        let edit: (UUID) -> Void
        let create: () -> Void
        let close: () -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.horizontalSizeClass) private var sizeClass

        var body: some View {
            NavigationStack {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(store.workspace.spaceColumns) { column in
                            let space = column.space
                            VStack(spacing: 6) {
                                HStack(spacing: 8) {
                                    SpaceIcon(symbol: space.symbol).font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(space.name).font(.headline).lineLimit(1)
                                        Text(column.profileName).font(.caption).foregroundStyle(.secondary)
                                    }.accessibilityElement(children: .combine)
                                    Spacer(minLength: 4)
                                    BrowserIconButton(symbol: "pencil", title: "Edit \(space.name)") { edit(space.id) }
                                }
                                .padding(.leading, 10)
                                TouchWorkspaceRows(
                                    store: store, space: space, manager: true, drag: $drag, actions: actions)
                                HStack {
                                    BrowserIconButton(
                                        symbol: "arrow.left", title: "Move \(space.name) Left",
                                        isDisabled: !column.canMoveLeft
                                    ) { reorder(space.id, by: -1) }
                                    BrowserIconButton(
                                        symbol: "arrow.right", title: "Move \(space.name) Right",
                                        isDisabled: !column.canMoveRight
                                    ) { reorder(space.id, by: 1) }
                                    Spacer()
                                    options(space)
                                }.padding(.horizontal, 4)
                            }
                            .padding(6)
                            .frame(width: sizeClass == .compact ? 280 : 300)
                            .background {
                                TouchSpaceBackdrop(
                                    theme: space.theme ?? .init(), tint: space.themeColor, isPrivate: false,
                                    preview: false
                                )
                                .opacity(0.7)
                            }
                            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
                            .clipShape(.rect(cornerRadius: 14))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(.primary.opacity(column.selected ? 0.15 : 0.06))
                                    .allowsHitTesting(false)
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("\(space.name) Space")
                            .accessibilityAddTraits(column.selected ? .isSelected : [])
                        }
                    }.padding(12)
                        .background { TouchDragScrollRegistration(axis: .horizontal, tracking: drag.tracking) }
                }
                .scrollBounceBehavior(.basedOnSize)
                .navigationTitle("Manage Spaces").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: close) }
                    ToolbarItem(placement: .primaryAction) { Button("New Space", systemImage: "plus", action: create) }
                }
            }
        }

        private func reorder(_ id: UUID, by step: Int) {
            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                store.moveSpace(id, by: step)
            }
        }
    }
#endif
