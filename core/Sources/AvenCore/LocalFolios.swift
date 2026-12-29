import Foundation

// See macOS AvenKit/FolioLibrary.swift at 0bc887a6. Local documents have
// no page or durable tab, even when their editor shares a split with a page.
package enum FolioSearch {
    package static func prefix(_ query: String) -> String? {
        let parts = query.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let first = parts.first, ["folio", "folios"].contains(first.lowercased()) else { return nil }
        return parts.count == 1 ? "" : parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package static func matches(_ title: String, query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let search = prefix(text) ?? text
        return search.isEmpty || title.localizedCaseInsensitiveContains(search)
            || title.localizedCaseInsensitiveContains(text) || "folio".localizedCaseInsensitiveContains(text)
    }
}

extension LocalFolioLibrary {
    package func matchingFolios(_ query: String, split: Bool, visible: Set<UUID>) -> [Entry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard split || !text.isEmpty else { return [] }
        return entries.filter { entry in
            (!split || !visible.contains(entry.id)) && FolioSearch.matches(entry.name, query: text)
        }
    }
}

extension AvenSpace {
    /// The host checks access and selects the returned tab in the requesting window.
    /// A detached window must not adopt a tab owned by another window.
    package mutating func prepareFolioTab(
        _ entry: FolioFile, split: Bool, windowTabIDs: [UUID]? = nil, visible: [UUID]? = nil
    ) -> UUID? {
        let panes = visible ?? visibleTabIDs
        if split {
            guard let selectedTabID, panes.contains(selectedTabID), panes.count < SplitLayout.limit,
                panes.allSatisfy({ windowTabIDs?.contains($0) != false })
            else { return nil }
        }
        let existing = tabs.first { $0.folioID == entry.id && windowTabIDs?.contains($0.id) != false }
        guard let placeholder = URL(string: "about:blank") else { return nil }
        var next = self
        var tab = existing ?? AvenTab(url: placeholder, title: entry.name)
        if existing == nil {
            tab.folioID = entry.id
            next.tabs.append(tab)
        }
        if split && !panes.contains(tab.id) {
            let ids = panes + [tab.id]
            guard next.applySplit(ids, layout: .automatic(tileCount: ids.count), focus: tab.id, beside: nil)
            else { return nil }
        }
        self = next
        return tab.id
    }
}

extension Workspace {
    package func tabsForFolio(_ id: UUID) -> [AvenTab] {
        spaces.flatMap { $0.tabs.filter { $0.folioID == id } }
    }

    package mutating func renameFolioTabs(_ id: UUID, title: String) {
        for i in spaces.indices {
            for j in spaces[i].tabs.indices where spaces[i].tabs[j].folioID == id {
                spaces[i].tabs[j].title = title
            }
        }
    }

    /// Strip transient tabs, their split membership and window selections together.
    package func excludingLocalFolios() -> Self {
        var result = self
        let local = Set(spaces.flatMap(\.tabs).filter { $0.folioID != nil }.map(\.id))
        guard !local.isEmpty else { return self }
        for index in result.spaces.indices {
            for tab in spaces[index].tabs where local.contains(tab.id) {
                let remaining = result.spaces[index].removeSplitTab(tab.id)
                if result.spaces[index].selectedTabID == tab.id {
                    result.spaces[index].selectedTabID = remaining ?? spaces[index].tabs.last { $0.folioID == nil }?.id
                }
                result.tabNavigation?[tab.id] = nil
                result.webKitNavigation?[tab.id] = nil
            }
            result.spaces[index].tabs.removeAll { local.contains($0.id) }
            result.spaces[index].pinnedOrder?.removeAll { item in
                if case .tab(let id) = item { return local.contains(id) }
                return false
            }
        }
        result.regularWindowStates = regularWindowStates?.compactMap { state in
            var clean = state.updating(from: self, to: result)
            clean.tabIDs?.removeAll { local.contains($0) }
            return clean.tabIDs?.isEmpty == true ? nil : clean
        }
        return result
    }
}
