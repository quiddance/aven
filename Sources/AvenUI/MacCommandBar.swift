import AvenBrowser
import AvenKit
import SwiftUI

struct MacCommandBar: View {
    @ObservedObject var store: AvenStore

    var body: some View {
        CommandBar(
            context: .init(
                space: store.space, profile: store.commandProfileID, selectedTab: store.selectedTab,
                visibleTabIDs: store.visibleTabIDs, isPrivate: store.isPrivate,
                editingCurrent: store.commandBarEditsCurrentTab, addingSplit: store.commandBarAddsSplit,
                providers: store.profilePreferences(store.commandProfileID).searchProviders,
                archive: store.workspace.archivedTabs ?? []),
            resolve: { NavigationInput.resolve($0) },
            suggestionURL: { query, profile in store.engine?.suggestionURL(for: query, profile: profile.uuidString) },
            history: { try await store.commandBarHistory(matching: $0, profileID: $1) },
            consume: { submission in
                switch submission {
                case .none: break
                case .navigate(let text, let split): store.navigate(text, addingSplit: split)
                case .search(let text, let provider, let split):
                    store.search(text, provider: provider, addingSplit: split)
                case .selectTab(let id, let split):
                    if split { store.addTabToSplit(id) } else { store.selectTab(id) }
                    store.commandBarPresented = false
                }
                return nil
            },
            dismiss: { store.commandBarPresented = false },
            icon: { item, fallback, query in AnyView(icon(item, fallback: fallback, query: query)) },
            badge: { provider, clear in AnyView(SearchProviderBadge(provider: provider, store: store, remove: clear)) })
    }

    @ViewBuilder private func icon(_ item: CommandBarResult, fallback: String, query: String) -> some View {
        switch item {
        case .tab(let tab), .closed(let tab): TabFavicon(tab: tab, store: store)
        case .history(let match): WebsiteFavicon(url: match.url, store: store)
        case .provider(let provider):
            if let url = provider.faviconURL {
                WebsiteFavicon(url: url, store: store, fallback: fallback)
            } else {
                Image(systemName: fallback)
            }
        case .navigation:
            if case .page(let url) = NavigationInput.resolve(query) {
                WebsiteFavicon(url: url, store: store)
            } else {
                Image(systemName: fallback)
            }
        case .suggestion: Image(systemName: fallback)
        }
    }
}
