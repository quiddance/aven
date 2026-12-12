import AvenKit
import SwiftUI

struct SpacesManager: View {
    @ObservedObject var store: AvenStore
    let editSpace: (SpaceSheet, UUID) -> Void
    let editTab: (TabEdit, UUID) -> Void
    let remove: (AvenSpace) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(store.presentationWorkspace.spaceColumns) { column in
                    let space = column.space
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            SpaceIcon(symbol: space.symbol).font(.system(size: 13))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(space.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(column.profileName)
                                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button { editSpace(.edit, space.id) } label: { Image(avenSymbol: "pencil") }
                                .buttonStyle(AvenButtonStyle(layout: .icon(28))).foregroundStyle(.secondary)
                                .help("Edit \(space.name)").accessibilityLabel("Edit \(space.name)")
                        }.padding(.horizontal, 14).padding(.top, 12).frame(height: 50)
                            .contextMenu { SpaceActions(store: store, space: space, edit: editSpace, remove: remove) }
                        if store.isSpaceLocked(space.id) {
                            VStack(spacing: 12) {
                                Image(avenSymbol: "lock.fill").foregroundStyle(.secondary)
                                Text("Private Space Locked").font(.callout)
                                Button("Open to Unlock") { store.selectSpace(space.id); close() }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            EssentialsGrid(store: store, space: space, edit: { editTab($0, space.id) }, open: close).padding(.horizontal, 8)
                            TabList(store: store, space: space, manager: true, edit: { editTab($0, space.id) }, open: close)
                        }
                        HStack(spacing: 8) {
                            Button {
                                store.moveSpace(space.id, by: -1)
                            } label: {
                                Image(avenSymbol: "arrow.left")
                            }
                            .disabled(!column.canMoveLeft).help("Move \(space.name) Left")
                            .accessibilityLabel("Move \(space.name) Left")
                            Button {
                                store.moveSpace(space.id, by: 1)
                            } label: {
                                Image(avenSymbol: "arrow.right")
                            }
                            .disabled(!column.canMoveRight).help("Move \(space.name) Right")
                            .accessibilityLabel("Move \(space.name) Right")
                            Spacer()
                            SpaceMenu(store: store, space: space, edit: editSpace, remove: remove)
                        }.buttonStyle(AvenButtonStyle(layout: .icon(24))).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 10)
                    }.frame(width: 268).frame(maxHeight: .infinity)
                        .background(Color.primary.opacity(0.035).overlay(Color(spaceHex: space.themeColor).opacity(space.themeColor == nil ? 0 : 0.23)))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16).strokeBorder(
                                .primary.opacity(column.selected ? 0.12 : 0.035)))
                }
                Button { editSpace(.space, store.space.id) } label: {
                    Image(avenSymbol: "plus", size: 18).frame(width: 40, height: 40)
                        .background(.primary.opacity(0.08), in: Circle())
                }.buttonStyle(AvenButtonStyle(layout: .icon(40))).help("New Space").accessibilityLabel("New Space")
                    .frame(width: 64).frame(maxHeight: .infinity)
            }.padding(.horizontal, 12).padding(.bottom, 20)
        }.scrollIndicators(.hidden)
    }
    private func close() { store.spacesManagerPresented = false }
}
