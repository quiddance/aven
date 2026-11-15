import Foundation

extension Workspace {
    package mutating func applyMobileStartupSelection() {
        guard preferences?.restoreSession == false else { return }
        webKitNavigation = nil
        for index in spaces.indices {
            spaces[index].selectedTabID = nil
        }
    }

    package mutating func archiveUnloadedTabs(now: Date, loaded: Set<UUID>) -> Bool {
        let candidates = archivableTabs(now: now, isSelected: { _ in false }, hasProtectedMedia: loaded.contains)
        guard !candidates.isEmpty else { return false }
        for tab in candidates {
            _ = finishClosing(tab, selectNext: false)
        }
        return true
    }

    package mutating func clearArchivedTabs(profile: UUID? = nil) {
        let retained = profile.map { profile in (archivedTabs ?? []).filter { $0.profileID != profile } } ?? []
        archivedTabs = retained.isEmpty ? nil : retained
        pruneSavedNavigation()
    }
}

extension ProfilePreferences {
    package func validatedProvider(_ name: String, address: String, editing id: UUID?) -> SearchProvider? {
        guard let provider = SearchProvider(id: id ?? UUID(), name: name, queryURL: address),
            provider.queryURL.prefix(while: { $0 != "#" }).contains("{query}"),
            !hasSearchProvider(named: provider.name, excluding: id)
        else { return nil }
        return provider
    }

}

package enum NewDocumentProvider: String, CaseIterable {
    case docs = "Google Docs", notion = "Notion", sheets = "Google Sheets", slides = "Google Slides"

    package var address: String {
        switch self {
        case .docs: "https://docs.new"
        case .notion: "https://notion.new"
        case .sheets: "https://sheets.new"
        case .slides: "https://slides.new"
        }
    }
}
