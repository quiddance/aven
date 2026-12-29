import AvenCore
import Foundation

#if canImport(CAvenFolio)
    import CAvenFolio
#endif

package typealias FolioLibrary = LocalFolioLibrary

extension LocalFolioLibrary {
    convenience init(workspace: URL) {
        self.init(workspace: workspace) { data in
            #if canImport(CAvenFolio)
                guard !data.isEmpty,
                    let handle = data.withUnsafeBytes({
                        aven_folio_open($0.bindMemory(to: UInt8.self).baseAddress, $0.count)
                    })
                else { return false }
                aven_folio_close(handle)
                return true
            #else
                // Builds without the editor can only inspect the shared envelope.
                return true
            #endif
        }
    }
}

extension AvenStore {
    package func trashFolio(_ id: UUID) throws {
        guard let folios, !isPrivate, !isSpaceLocked(space.id) else { throw CocoaError(.fileWriteNoPermission) }
        // First secure the current revision. A failed write leaves every pane open for retry.
        try folios.moveToTrash(id)
        if selectedFolioID == id { selectedFolioID = nil }
        regularWindows?.clearFolioSelection(id)
        let tabs = workspace.tabsForFolio(id)
        for tab in tabs {
            finishClosing(tab, refresh: false)
        }
        if !tabs.isEmpty {
            refreshWindowPages()
            persist(deferWrite: true)
        }
    }

    package static func folioSearch(_ query: String) -> String? {
        FolioSearch.prefix(query)
    }

    package func matchingFolios(_ query: String, split: Bool) -> [FolioLibrary.Entry] {
        guard let folios, !isPrivate, !isSpaceLocked(space.id) else { return [] }
        let visible = Set(visibleTabIDs.compactMap { tab($0)?.folioID })
        return folios.matchingFolios(query, split: split, visible: visible)
    }

    @discardableResult
    package func openFolio(_ id: UUID, split: Bool) -> Bool {
        guard !isPrivate, let entry = folios?.entry(id), !isSpaceLocked(space.id), !split || canAddSplit
        else { return false }
        let index = spaceIndex
        let scope = space.tabs.map(\.id)
        let panes = visibleTabIDs
        let target = applyWorkspace { workspace in
            workspace.spaces[index].prepareFolioTab(entry, split: split, windowTabIDs: scope, visible: panes)
        }
        guard let target else { return false }
        librarySection = nil
        commandBarPresented = false
        selectTab(target)
        return true
    }

    package func renameFolio(_ id: UUID, title: String) {
        guard let folios, !isPrivate else { return }
        folios.update(id, title: title)
        guard let name = folios.entry(id)?.name else { return }
        applyWorkspace { $0.renameFolioTabs(id, title: name) }
    }
}
