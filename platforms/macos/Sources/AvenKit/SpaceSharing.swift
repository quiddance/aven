import Foundation
import AvenCore

extension AvenStore {
    public func spaceSharingText(_ id: UUID) -> String? {
        guard !isPrivate, !isSpaceLocked(id) else { return nil }
        return workspace.spaces.first { $0.id == id }?.webLinksText
    }

    public func copySpaceLinks(_ id: UUID) {
        guard let text = spaceSharingText(id) else { return }
        copyLink(text, confirmation: "Space links copied")
    }

    package func linkCollection(in id: UUID, scope: LinkCollection.Scope) -> LinkCollection? {
        guard !isShutDown, !isSpaceLocked(id),
            let space = workspace.spaces.first(where: { $0.id == id })
        else { return nil }
        return LinkCollection(space: space, scope: scope, isPrivate: isPrivate)
    }

    package func canPublish(_ collection: LinkCollection) -> Bool {
        linkCollection(in: collection.spaceID, scope: collection.scope) == collection
    }

    package func importCollection(_ document: CollectionDocument, into destination: UUID) -> Bool {
        let owner = engineOwner
        guard !isShutDown, !owner.isShutDown, hasSpaceSidebar, profileStorageAvailable,
            !isSpaceLocked(destination), !owner.isSpaceLocked(destination)
        else { return false }
        var draft = owner.workspace
        guard let id = draft.addCollection(document, to: destination, isPrivate: isPrivate) else { return false }
        do {
            try draft.save(to: owner.workspaceURL)
        } catch { return false }
        owner.workspace = draft
        owner.regularWindows?.save(from: owner)
        if document.kind == .space { selectSpace(id) }
        showToast("Added to Aven", symbol: "checkmark")
        return true
    }
}
