import Foundation

extension Workspace {
    /// Rebuild with fresh identities. No navigation, replacing existing items, or importing profile state.
    package mutating func addCollection(_ document: CollectionDocument, to destination: UUID, isPrivate: Bool) -> UUID?
    {
        guard !isPrivate, document.isValid, let target = spaces.first(where: { $0.id == destination }),
            target.protection == nil, protectedSpace(forProfile: target.profileID) == nil
        else { return nil }
        var draft = self
        let id: UUID
        if document.kind == .space {
            guard let created = draft.addSpace(name: document.title, profileID: target.profileID, isPrivate: false)
            else { return nil }
            id = created
        } else {
            id = destination
        }
        guard let index = draft.spaces.firstIndex(where: { $0.id == id }),
            draft.spaces[index].appendCollection(document)
        else { return nil }
        self = draft
        return id
    }
}

extension AvenSpace {
    fileprivate mutating func appendCollection(_ document: CollectionDocument) -> Bool {
        var roots = orderedRootItems
        var nested = orderedNestedItems
        var parents = [Int: UUID]()
        var root: UUID?
        if document.kind == .folder {
            let folder = AvenFolder(name: document.title)
            folders.append(folder)
            roots.append(.folder(folder.id))
            root = folder.id
        }
        var imported = [AvenTab]()
        for item in document.items {
            guard let url = URL(string: item.address) else { return false }
            var parent = root
            for key in item.path {
                if parents[key] == nil {
                    var folder = AvenFolder(name: document.folders[key])
                    folder.parentID = parent
                    folders.append(folder)
                    parents[key] = folder.id
                    if parent == nil { roots.append(.folder(folder.id)) } else { nested.append(.folder(folder.id)) }
                }
                parent = parents[key]
            }
            var tab = AvenTab(url: url, title: item.title, pinned: parent != nil || item.pinned)
            tab.folderID = parent
            if parent != nil { nested.append(.tab(tab.id)) } else if tab.pinned { roots.append(.tab(tab.id)) }
            imported.append(tab)
        }
        tabs += imported
        pinnedOrder = roots
        nestedOrder = nested
        for (start, item) in document.items.enumerated() {
            guard let layout = item.split else { continue }
            let ids = imported[start..<(start + layout.tileCount)].map(\.id)
            splits.append(AvenSplit(tabIDs: ids, layout: layout, anchor: imported[start].id))
        }
        return hasValidFolderTree
    }
}
