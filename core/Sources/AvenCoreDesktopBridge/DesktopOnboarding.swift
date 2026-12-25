import AvenCore
import Foundation

// The primary workspace owns setup. Replay uses only the tour and never writes.
struct DesktopOnboarding {
    enum Action: Int32 {
        case probe, begin, next, back, save, applied, failed, skip, tour, replay, dismiss
    }

    enum Page: Int32 {
        case closed, intro, bookmarks, blocking, defaultBrowser, search, saving, ready
        case spaces, pins, commandBar, splits, glance
    }

    private var flow = OnboardingFlow()
    private var progress = OnboardingProgress()
    private var replay = false
    private(set) var profile: UUID?
    private(set) var page = Page.closed

    private var tourPage: Page {
        switch progress.step {
        case .tour(.spaces): .spaces
        case .tour(.pins): .pins
        case .tour(.commandBar): .commandBar
        case .tour(.splits): .splits
        case .tour(.glance): .glance
        case .finish: .closed
        case .migration: replay ? .closed : .ready
        }
    }

    private var preferencePage: Page {
        switch flow.step {
        case .source, .review: .bookmarks
        case .blocking: .blocking
        case .defaultBrowser: .defaultBrowser
        case .search: .search
        }
    }

    mutating func transition(
        _ action: Action, in owner: DesktopWorkspace, options: BrowserMigrationOptions? = nil
    ) throws {
        guard let state = owner.rawSnapshot else { throw WorkspaceStatus.invalid }
        switch (action, page) {
        case (.begin, .closed):
            guard Self.pending(state),
                let space = state.spaces.first(where: { $0.id == state.selectedSpaceID }),
                space.protection == nil, owner.profileIsAccessible(space.profileID)
            else { throw WorkspaceStatus.unsupported }
            if state.needsOnboardingIntro {
                try owner.mutate { $0.onboardingIntroSeen = true }
            }
            profile = space.profileID
            page = state.needsOnboardingIntro ? .intro : .bookmarks
        case (.next, .intro): page = .bookmarks
        case (.next, .bookmarks):
            guard flow.beginPreferences(importOnly: false) else { throw WorkspaceStatus.invalid }
            page = preferencePage
        case (.next, .blocking), (.next, .defaultBrowser):
            _ = flow.advanceSetup(from: flow.step)
            page = preferencePage
        case (.back, .blocking), (.back, .defaultBrowser), (.back, .search):
            flow.backSetup(from: flow.step, hasImportResult: false)
            page = preferencePage
        case (.save, .search):
            guard let profile, let options, Self.pending(state), owner.profileIsAccessible(profile),
                state.profiles.contains(where: { $0.id == profile }),
                state.spaces.contains(where: { $0.profileID == profile && $0.protection == nil })
            else { throw WorkspaceStatus.unsupported }
            try owner.mutate { $0.applyMigrationOptions(options, profiles: [profile]) }
            page = .saving
        case (.failed, .saving): page = .search
        case (.applied, .saving):
            try owner.mutate { $0.finishOnboarding() }
            flow.preferencesSaved()
            page = .ready
        case (.skip, .intro), (.skip, .bookmarks), (.skip, .blocking), (.skip, .defaultBrowser), (.skip, .search):
            try owner.mutate { $0.finishOnboarding() }
            page = .closed
        case (.tour, .ready), (.replay, .closed):
            replay = action == .replay
            _ = progress.advance()
            page = tourPage
        case (.next, _) where page == tourPage && page != .closed:
            _ = progress.advance()
            page = tourPage
        case (.back, _) where page == tourPage && page != .closed:
            progress.back()
            page = tourPage
        case (.dismiss, _): page = .closed
        default: throw WorkspaceStatus.invalid
        }
        if page == .closed { self = DesktopOnboarding() }
    }

    static func pending(_ state: Workspace) -> Bool {
        BrowserStartup.destination(
            engineAvailable: true, previewUpdate: false, onboardingPending: state.onboardingPending == true,
            startupError: false, smoke: false) == .onboarding
    }
}

public typealias DesktopOnboardingVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, Int32, Int32, UnsafePointer<CChar>,
        UnsafePointer<CChar>
    ) -> Void

@c(aven_core_workspace_onboarding)
public func desktopOnboarding(
    _ handle: UnsafeMutableRawPointer?, _ command: Int32, _ expected: Int32, _ ads: Int32, _ trackers: Int32,
    _ keyword: UnsafePointer<CChar>?, _ sink: UnsafeMutableRawPointer?, _ visit: DesktopOnboardingVisitor?
) -> Int32 {
    guard let handle, let action = DesktopOnboarding.Action(rawValue: command) else { return -1 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard !owner.visiting, let state = owner.rawSnapshot else { return -1 }
    if action == .probe { return DesktopOnboarding.pending(state) ? 1 : 0 }
    var setup = owner.onboarding
    guard setup.page.rawValue == expected else { return -1 }
    var options = BrowserMigrationOptions()
    if action == .save {
        guard let keyword, let value = String(validatingCString: keyword),
            let engine = SearchEngine.allCases.first(where: { $0.keyword == value }),
            (0...1).contains(ads), (0...1).contains(trackers)
        else { return -1 }
        options.blockAds = ads != 0
        options.blockTrackers = trackers != 0
        options.searchEngine = engine
    }
    do {
        try setup.transition(action, in: owner, options: options)
    } catch {
        return -1
    }
    owner.onboarding = setup
    if let visit, let profile = setup.profile {
        owner.visiting = true
        defer { owner.visiting = false }
        let blocking = (state.preferences ?? BrowserPreferences()).contentBlocking
        for engine in SearchEngine.allCases {
            profile.uuidString.withCString { id in
                engine.displayName.withCString { name in
                    engine.keyword.withCString { key in
                        visit(sink, id, blocking.blockAds ? 1 : 0, blocking.blockTrackers ? 1 : 0, name, key)
                    }
                }
            }
        }
    }
    return setup.page.rawValue
}
