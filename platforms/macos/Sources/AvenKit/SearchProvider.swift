import AvenCore
import Foundation

public typealias SearchProvider = AvenCore.SearchProvider

extension AvenStore {
    public func commandBarTabs(matching query: String) -> [AvenTab] {
        CommandBarResult.openTabs(
            matching: query, in: space, excluding: selectedTab?.id,
            splitTabIDs: commandBarAddsSplit ? visibleTabIDs : [])
    }

    public func commandBarProviders(matching query: String) -> [SearchProvider] {
        CommandBarResult.providers(matching: query, from: profilePreferences(commandProfileID).searchProviders)
    }
}
