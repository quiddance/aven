package enum BrowserMigrationStep: Int, Sendable {
    case source, review, blocking, defaultBrowser, search
}

package struct OnboardingFlow: Sendable {
    package init() {}
    package private(set) var step = BrowserMigrationStep.source
    private var returnStep = BrowserMigrationStep.search

    package mutating func showReview() -> Bool {
        guard step == .source else { return false }
        step = .review
        return true
    }

    package mutating func backFromReview() -> Bool {
        guard step == .review else { return false }
        step = .source
        return true
    }

    package mutating func beginPreferences(importOnly: Bool) -> Bool {
        guard !importOnly, step == .source || step == .review else { return false }
        step = .blocking
        return true
    }

    package mutating func advanceSetup(from expected: BrowserMigrationStep) -> Bool {
        guard step == expected else { return false }
        switch step {
        case .blocking: step = .defaultBrowser
        case .defaultBrowser: step = .search
        case .search: return true
        default: break
        }
        return false
    }

    package mutating func backSetup(from expected: BrowserMigrationStep, hasImportResult: Bool) {
        guard step == expected else { return }
        switch step {
        case .blocking: step = hasImportResult ? .review : .source
        case .defaultBrowser: step = .blocking
        case .search: step = .defaultBrowser
        default: break
        }
    }

    package mutating func preferencesSaved() {
        guard step == .search else { return }
        returnStep = .search
        step = .source
    }

    package mutating func skipPreferences() {
        guard step == .blocking || step == .defaultBrowser || step == .search else { return }
        returnStep = step
        step = .source
    }

    package mutating func backFromTour() { step = returnStep }
}
