import Foundation

extension Workspace {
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
