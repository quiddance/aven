import AvenKit
import SwiftUI
import UniformTypeIdentifiers

private extension UTType {
    static let avenFolder = UTType(exportedAs: "app.aven.pinned-folder")
}

struct FolderDrag: Codable, Transferable {
    let owner: UUID
    let space: UUID
    let folder: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .avenFolder).visibility(.ownProcess)
    }

    @MainActor
    func apply(to store: AvenStore, in target: UUID, under parent: UUID?) -> Bool {
        guard owner == store.folderDragOwner, space == target else { return false }
        return store.moveFolder(folder, under: parent, inSpace: space)
    }
}

struct FolderDestination: ViewModifier {
    let store: AvenStore
    let space: UUID
    let parent: UUID?
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .background {
                if targeted { RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.16)) }
            }
            .dropDestination(for: FolderDrag.self) { items, _ in
                guard items.count == 1, let item = items.first else { return false }
                return item.apply(to: store, in: space, under: parent)
            } isTargeted: {
                targeted = $0
            }
    }
}

struct FolderOrganization: ViewModifier {
    let store: AvenStore
    let space: AvenSpace
    let folder: AvenFolder
    let editing: Bool
    let dismiss: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.isFocusEffectEnabled) private var inheritedFocusEffect

    @ViewBuilder func body(content: Content) -> some View {
        if folder.live != nil || editing || store.isPrivate {
            content
        } else {
            content
                // Restore the enclosing policy inside the header for controls such as Share Folder.
                .environment(\.isFocusEffectEnabled, inheritedFocusEffect)
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .background(.tint.opacity(focused ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 11))
                .onKeyPress(.return) {
                    dismiss()
                    store.toggleFolder(folder.id, inSpace: space.id)
                    return .handled
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                    guard key.modifiers == .option else { return .ignored }
                    let move = space.folderIndentation(folder.id, indent: key.key == .rightArrow)
                    guard let move else { return .ignored }
                    dismiss()
                    store.moveFolder(folder.id, under: move.parent, inSpace: space.id)
                    return .handled
                }
                .draggable(FolderDrag(owner: store.folderDragOwner, space: space.id, folder: folder.id)) {
                    Label(folder.name, avenSymbol: "folder").padding(6).onAppear(perform: dismiss)
                }
                .modifier(FolderDestination(store: store, space: space.id, parent: folder.id))
        }
    }
}

struct FolderActions: View {
    let store: AvenStore
    let space: AvenSpace
    let folder: AvenFolder
    let create: () -> Void

    var body: some View {
        let tree = FolderTree(pathsIn: space)
        let destinations = tree.destinations(for: folder.id)
        Button("New Subfolder", action: create)
            .disabled(!tree.canContain(folder.id))
        #if AVEN_FOLIO_SHARING
            if folder.live == nil && !store.isPrivate && space.protection == nil {
                Button("Share Folder…") { CollectionSharing.share(.folder(folder.id), in: space.id, store: store) }
            }
        #endif
        Menu("Move Folder to") {
            if folder.parentID != nil {
                Button("Top Level") { store.moveFolder(folder.id, under: nil, inSpace: space.id) }
                Divider()
            }
            ForEach(space.folders.filter { destinations.contains($0.id) }) { target in
                Button(tree.label(target.id)) {
                    store.moveFolder(folder.id, under: target.id, inSpace: space.id)
                }
            }
        }
        .disabled(folder.parentID == nil && destinations.isEmpty)
    }
}
