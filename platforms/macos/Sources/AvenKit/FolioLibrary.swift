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
        let tabs = workspace.spaces.flatMap(\.tabs).filter { $0.folioID == id }
        for tab in tabs {
            // Other windows keep their own selection. Hand them the surviving
            // split pane before publishing the removal of their selected tab.
            if let windows = regularWindows, let location = workspace.tabLocation(tab.id),
                let split = workspace.spaces[location.space].split(containing: tab.id),
                let neighbor = split.tabIDs.first(where: { $0 != tab.id })
            {
                windows.replaceSelection(tab.id, with: neighbor, outside: self)
            }
            finishClosing(tab, refresh: false)
        }
        if !tabs.isEmpty {
            refreshWindowPages()
            persist(deferWrite: true)
        }
    }

    package static func folioSearch(_ query: String) -> String? {
        let parts = query.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let first = parts.first, ["folio", "folios"].contains(first.lowercased()) else { return nil }
        return parts.count == 1 ? "" : parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package func matchingFolios(_ query: String, split: Bool) -> [FolioLibrary.Entry] {
        guard let folios, !isPrivate, !isSpaceLocked(space.id) else { return [] }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard split || !text.isEmpty else { return [] }
        let search = Self.folioSearch(text) ?? text
        let visible = Set(visibleTabIDs.compactMap { tab($0)?.folioID })
        return folios.entries.filter { entry in
            (!split || !visible.contains(entry.id))
                && (search.isEmpty || entry.name.localizedCaseInsensitiveContains(search)
                    || entry.name.localizedCaseInsensitiveContains(text)
                    || "folio".localizedCaseInsensitiveContains(text))
        }
    }

    @discardableResult
    package func openFolio(_ id: UUID, split: Bool) -> Bool {
        guard !isPrivate, let entry = folios?.entry(id), !isSpaceLocked(space.id),
            !split || canAddSplit, let placeholder = URL(string: "about:blank")
        else { return false }
        let target: UUID
        if let existing = space.tabs.first(where: { $0.folioID == id && windowTabIDs?.contains($0.id) != false }) {
            target = existing.id
        } else {
            var tab = AvenTab(url: placeholder, title: entry.name)
            tab.folioID = id
            workspace.spaces[spaceIndex].tabs.append(tab)
            target = tab.id
        }
        librarySection = nil
        commandBarPresented = false
        if split { addTabToSplit(target) } else { selectTab(target) }
        return true
    }

    package func renameFolio(_ id: UUID, title: String) {
        guard let folios, !isPrivate else { return }
        folios.update(id, title: title)
        guard let name = folios.entry(id)?.name else { return }
        applyWorkspace { workspace in
            for i in workspace.spaces.indices {
                for j in workspace.spaces[i].tabs.indices where workspace.spaces[i].tabs[j].folioID == id {
                    workspace.spaces[i].tabs[j].title = name
                }
            }
        }
    }
}
