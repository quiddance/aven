import Foundation

public struct BrowserMigrationOptions: Equatable, Sendable {
    public var blockAds = ContentBlockingPreferences().blockAds
    public var blockTrackers = ContentBlockingPreferences().blockTrackers
    public var searchEngine: SearchEngine = .duckDuckGo
    public init() {}
}

extension Workspace {
    package var needsOnboardingIntro: Bool { onboardingPending == true && onboardingIntroSeen != true }

    package mutating func finishOnboarding() {
        onboardingPending = nil
        onboardingIntroSeen = nil
    }

    /// Callers validate access to every destination before saving this copy.
    package mutating func applyMigrationOptions(_ options: BrowserMigrationOptions, profiles targets: Set<UUID>) {
        var global = preferences ?? BrowserPreferences()
        global.contentBlocking.blockAds = options.blockAds
        global.contentBlocking.blockTrackers = options.blockTrackers
        preferences = global
        for index in profiles.indices where targets.contains(profiles[index].id) {
            var settings = profiles[index].preferences ?? ProfilePreferences()
            settings.searchEngine = options.searchEngine
            profiles[index].preferences = settings
        }
    }
}
