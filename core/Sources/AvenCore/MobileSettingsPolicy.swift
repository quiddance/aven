import Foundation

extension Workspace {
    package mutating func archiveUnloadedTabs(now: Date, loaded: Set<UUID>) -> Bool {
        let candidates = archivableTabs(now: now, isSelected: { _ in false }, hasProtectedMedia: loaded.contains)
        guard !candidates.isEmpty else { return false }
        for tab in candidates {
            _ = finishClosing(tab, selectNext: false)
        }
        return true
    }

    package mutating func clearArchivedTabs(profile: UUID? = nil) {
        clearArchivedTabs(in: profile.map { [$0] } ?? Set(profiles.map(\.id)))
        if archivedTabs?.isEmpty == true { archivedTabs = nil }
    }

    package mutating func clearArchivedTabs(in accessibleProfiles: Set<UUID>) {
        archivedTabs?.removeAll { accessibleProfiles.contains($0.profileID) }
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
