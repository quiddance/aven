import Foundation

package struct PreferenceEffects {
    package let transparencyChanged: Bool
    package let contentBlockingChanged: Bool
    package let automaticStyles: Bool?
}

extension Workspace {
    package mutating func updateBrowserPreferences(
        _ change: (inout BrowserPreferences) -> Void
    ) -> PreferenceEffects? {
        let previous = preferences ?? BrowserPreferences()
        var next = previous
        change(&next)
        guard BrowserPreferences.isValidGlanceArchiveHours(next.glanceArchiveHours),
            next.grain.isFinite, (0...1).contains(next.grain),
            Set(next.siteTransparencyRules.map(\.host)).count == next.siteTransparencyRules.count,
            next.siteTransparencyRules.allSatisfy({
                SiteTransparencyRule.normalizedHost($0.host) == $0.host && $0.hasValidContent
            }),
            Set(next.contentBlocking.exceptions.map(\.host)).count == next.contentBlocking.exceptions.count,
            next.contentBlocking.exceptions.allSatisfy({
                SiteBlockingException.normalizedHost($0.host) == $0.host && ($0.allowAds || $0.allowTrackers)
            }),
            AppIconPreset(rawValue: next.icon) != nil, next.savedIcon?.isValid != false,
            next.trafficRules.allSatisfy({ rule in
                !rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && spaces.contains(where: { $0.id == rule.spaceID })
            })
        else { return nil }
        let effects = PreferenceEffects(
            transparencyChanged: next.transparentWebContent != previous.transparentWebContent
                || next.siteTransparencyRules != previous.siteTransparencyRules,
            contentBlockingChanged: next.contentBlocking != previous.contentBlocking,
            automaticStyles: next.automaticSiteStyleUpdates == previous.automaticSiteStyleUpdates
                ? nil : next.automaticSiteStyleUpdates)
        if !next.restoreSession {
            tabNavigation = nil
            webKitNavigation = nil
        }
        preferences = next
        return effects
    }

    package mutating func updateProfilePreferences(
        _ id: UUID, _ change: (inout ProfilePreferences) -> Void
    ) -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        var next = profiles[index].preferences ?? ProfilePreferences()
        change(&next)
        guard [0, 12, 24, 168, 720].contains(next.archiveHours),
            let document = URL(string: next.newDocument), document.scheme == "https", document.host != nil
        else { return false }
        profiles[index].preferences = next
        return true
    }
}

package struct CanonicalProfilePreferences {
    private let searchEngine: SearchEngine?
    private let suggestions: Bool?

    package init(_ snapshot: [String: Any]) {
        searchEngine = (snapshot["searchKeyword"] as? String).flatMap { keyword in
            SearchEngine.allCases.first { $0.keyword == keyword || keyword.hasSuffix("." + $0.keyword) }
        }
        suggestions = snapshot["searchSuggestions"] as? Bool
    }

    package func apply(to preferences: inout ProfilePreferences) {
        if let searchEngine { preferences.searchEngine = searchEngine }
        if let suggestions { preferences.suggestions = suggestions }
    }
}
