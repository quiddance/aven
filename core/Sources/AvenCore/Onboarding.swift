import Foundation

package struct BrowserStartup {
    package enum Destination: Equatable { case browser, onboarding, updatePreview }

    package struct ExternalOpen: Equatable {
        package let url: URL
        package let modifiers: UInt

        package init(url: URL, modifiers: UInt) {
            self.url = url
            self.modifiers = modifiers
        }
    }

    package private(set) var showingOnboarding = false
    private var pending = [ExternalOpen]()

    package init() {}

    package static func destination(
        engineAvailable: Bool, previewUpdate: Bool, onboardingPending: Bool, startupError: Bool, smoke: Bool
    ) -> Destination {
        if !engineAvailable && previewUpdate { return .updatePreview }
        return onboardingPending && !startupError && !smoke ? .onboarding : .browser
    }

    package mutating func presentOnboarding() { showingOnboarding = true }

    package mutating func deferExternalOpen(_ open: ExternalOpen) -> Bool {
        guard showingOnboarding else { return false }
        pending.append(open)
        return true
    }

    package mutating func finishOnboarding() -> [ExternalOpen] {
        showingOnboarding = false
        defer { pending.removeAll() }
        return pending
    }
}

package enum OnboardingFeature: CaseIterable {
    case spaces, pins, commandBar, splits, glance
}

package struct OnboardingProgress {
    package enum Step {
        case migration, tour(OnboardingFeature), finish
    }

    package static let steps: [Step] = [.migration] + OnboardingFeature.allCases.map(Step.tour) + [.finish]
    package private(set) var index = 0
    package var step: Step { Self.steps[index] }
    package var canGoBack: Bool { index > 0 }
    package var isLast: Bool { index == Self.steps.count - 1 }

    package init() {}

    package mutating func back() {
        if canGoBack { index -= 1 }
    }

    package mutating func advance() -> Bool {
        if isLast { return true }
        index += 1
        return false
    }
}

package enum ImportCategory: String, CaseIterable, Identifiable, Sendable {
    case links = "Bookmarks", history = "History", passwords = "Passwords", cookies = "Cookies"

    package var id: Self { self }
}

package struct ImportDestination: Equatable, Sendable {
    package let space: UUID?
    package let profile: UUID

    package init(space: UUID?, profile: UUID) {
        self.space = space
        self.profile = profile
    }
}

package struct ImportActivity {
    package enum Kind: Equatable, Sendable { case reading, applying(ImportDestination) }

    package struct Request: Equatable, Sendable {
        private let id = UUID()
        package let kind: Kind
    }

    package struct Approval: Equatable, Sendable {
        private let id = UUID()
        package let selection: BrowserImportSelection
        package let service: String
    }

    package private(set) var approval: Approval?
    package private(set) var current: Request?
    package var reading: Bool { current?.kind == .reading }
    package var applying: Bool { current != nil && !reading }

    package init() {}

    package mutating func begin(_ kind: Kind) -> Request? {
        guard current == nil, approval == nil else { return nil }
        let request = Request(kind: kind)
        current = request
        return request
    }

    package mutating func finish(_ request: Request) -> Bool {
        guard current == request else { return false }
        current = nil
        return true
    }

    package mutating func dismiss() {
        current = nil
        approval = nil
    }

    /// A pending decision blocks application, including a second press of the review button.
    package mutating func review(_ selection: BrowserImportSelection) -> [BrowserImportCategory]? {
        guard current == nil, approval == nil, !selection.categories.isEmpty else { return nil }
        if let service = selection.service, !selection.protectedCategories.isEmpty {
            approval = Approval(selection: selection, service: service)
            return nil
        }
        return selection.categories
    }

    package enum Decision { case back, skip, include }

    /// Returning nil keeps the user in review. An empty list skips the import entirely.
    package mutating func resolve(
        _ expected: Approval, decision: Decision, currentSelection: BrowserImportSelection
    ) -> [BrowserImportCategory]? {
        guard approval == expected else { return nil }
        approval = nil
        guard expected.selection == currentSelection else { return nil }
        switch decision {
        case .back: return nil
        case .skip: return currentSelection.remaining
        case .include: return currentSelection.categories
        }
    }
}

package enum ImportPreview {
    case counted(Int), passwords, restore

    package func canApply(restoreScheduled: Bool) -> Bool {
        switch self {
        case .counted(let count): count > 0
        case .passwords: true
        case .restore: !restoreScheduled
        }
    }
}

package struct RestorePreview {
    package let spaces: Int
    package let profiles: Int
    package let tabs: Int
    package let archived: Int
    package let matching: Int
    package let sampleSpaces: [String]

    package init(backup: Workspace, existing: Workspace) {
        spaces = backup.spaces.count
        profiles = backup.profiles.count
        tabs = backup.spaces.reduce(0) { $0 + $1.tabs.count }
        archived = (backup.archivedTabs?.count ?? 0) + (backup.glances?.count ?? 0)
        let existingProfiles = Set(existing.profiles.map(\.id))
        matching = backup.profiles.filter { existingProfiles.contains($0.id) }.count
        sampleSpaces = backup.spaces.prefix(5).map(\.name)
    }
}

package enum ImportOutcome {
    case imported(String), restoreScheduled

    package var message: String {
        switch self {
        case .imported(let report): report
        case .restoreScheduled: "Restore scheduled. Quit and reopen Aven when you’re ready."
        }
    }
}
