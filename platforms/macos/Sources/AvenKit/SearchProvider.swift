import AvenCore
import Foundation

public typealias SearchProvider = AvenCore.SearchProvider

extension AvenStore {
    public func commandBarTabs(matching query: String) -> [AvenTab] {
        // A title or URL change can add or remove a match while the bar is open.
        let current = space
        for tab in current.tabs {
            _ = pageLoad(for: tab.id)?.title
            _ = pageLoad(for: tab.id)?.url
        }
        return CommandBarResult.openTabs(
            matching: query, in: current, excluding: selectedTab?.id,
            splitTabIDs: commandBarAddsSplit ? visibleTabIDs : [])
    }

    public func commandBarProviders(matching query: String) -> [SearchProvider] {
        CommandBarResult.providers(matching: query, from: profilePreferences(commandProfileID).searchProviders)
    }
}
