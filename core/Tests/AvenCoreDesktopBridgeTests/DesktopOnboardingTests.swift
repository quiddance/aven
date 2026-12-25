import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopOnboardingTests: XCTestCase {
    private func fixture(pending: Bool = true, _ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        var state = Workspace()
        if pending { state.onboardingPending = true }
        let other = AvenProfile(name: "Other")
        state.profiles.append(other)
        state.spaces.append(AvenSpace(name: "Work", profileID: other.id))
        try JSONEncoder().encode(state).write(to: file)
        try body(file)
    }

    func testOnlyNewFilesStartSetup() throws {
        try fixture(pending: false) { file in
            let legacy = try WorkspaceFile(path: file.path)
            XCTAssertNil(try legacy.load(onboarding: true).onboardingPending)
            let fresh = try WorkspaceFile(path: file.appendingPathExtension("new").path)
            XCTAssertTrue(try fresh.load(onboarding: true).needsOnboardingIntro)
            XCTAssertTrue(try fresh.load(onboarding: false).needsOnboardingIntro)
            let other = try WorkspaceFile(path: file.appendingPathExtension("other").path)
            XCTAssertNil(try other.load(onboarding: false).onboardingPending)
        }
    }

    func testInterruptedSetupResumesWithoutIntroAndSkipDoesNotSaveChoices() throws {
        try fixture { file in
            do {
                let owner = try DesktopWorkspace(path: file.path)
                var setup = DesktopOnboarding()
                try setup.transition(.begin, in: owner)
                XCTAssertEqual(setup.page, .intro)
                XCTAssertThrowsError(try setup.transition(.begin, in: owner))
                try setup.transition(.next, in: owner)
                try setup.transition(.next, in: owner)
                XCTAssertEqual(setup.page, .blocking)
            }
            let owner = try DesktopWorkspace(path: file.path)
            var setup = DesktopOnboarding()
            try setup.transition(.begin, in: owner)
            XCTAssertEqual(setup.page, .bookmarks)
            try setup.transition(.next, in: owner)
            try setup.transition(.next, in: owner)
            try setup.transition(.back, in: owner)
            XCTAssertEqual(setup.page, .blocking)
            try setup.transition(.skip, in: owner)
            let state = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertNil(state.onboardingPending)
            XCTAssertNil(state.onboardingIntroSeen)
            XCTAssertNil(state.preferences)
            XCTAssertThrowsError(try setup.transition(.begin, in: owner))
        }
    }

    func testSaveIsScopedAndNativeFailureAllowsRetryWithoutRepeatingImport() throws {
        try fixture { file in
            let owner = try DesktopWorkspace(path: file.path)
            var setup = DesktopOnboarding()
            try setup.transition(.begin, in: owner)
            let before = try XCTUnwrap(owner.rawSnapshot)
            for _ in 0..<4 { try setup.transition(.next, in: owner) }
            XCTAssertEqual(setup.page, .search)
            XCTAssertEqual(owner.rawSnapshot, before)
            var options = BrowserMigrationOptions()
            options.blockAds = false
            options.searchEngine = .bing
            try setup.transition(.save, in: owner, options: options)
            XCTAssertThrowsError(try setup.transition(.save, in: owner, options: options))
            try setup.transition(.failed, in: owner)
            XCTAssertEqual(setup.page, .search)
            XCTAssertEqual(owner.rawSnapshot?.onboardingPending, true)
            try setup.transition(.save, in: owner, options: options)
            try setup.transition(.applied, in: owner)
            XCTAssertEqual(setup.page, .ready)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertNil(saved.onboardingPending)
            XCTAssertEqual(saved.preferences?.contentBlocking.blockAds, false)
            XCTAssertEqual(saved.preferences?.contentBlocking.blockTrackers, true)
            XCTAssertEqual(saved.profiles[0].preferences?.searchEngine, .bing)
            XCTAssertEqual(saved.profiles[1], before.profiles[1])
            try setup.transition(.tour, in: owner)
            try setup.transition(.back, in: owner)
            XCTAssertEqual(setup.page, .ready)
            try setup.transition(.dismiss, in: owner)
            XCTAssertEqual(owner.rawSnapshot, saved)
        }
    }

    func testLegacyWorkspaceReplayIsReadOnlyAndBridgeRejectsStaleAction() throws {
        try fixture(pending: false) { file in
            let owner = try DesktopWorkspace(path: file.path)
            let before = try Data(contentsOf: file)
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            func send(_ action: DesktopOnboarding.Action, _ page: DesktopOnboarding.Page) -> Int32 {
                desktopOnboarding(handle, action.rawValue, page.rawValue, 0, 0, nil, nil, nil)
            }
            XCTAssertEqual(send(.probe, .closed), 0)
            XCTAssertEqual(send(.begin, .closed), -1)
            XCTAssertEqual(send(.replay, .closed), DesktopOnboarding.Page.spaces.rawValue)
            XCTAssertEqual(send(.next, .closed), -1)
            XCTAssertEqual(send(.skip, .spaces), -1)
            for page in [DesktopOnboarding.Page.spaces, .pins, .commandBar, .splits, .glance] {
                XCTAssertEqual(owner.onboarding.page, page)
                XCTAssertGreaterThanOrEqual(send(.next, page), 0)
            }
            XCTAssertEqual(owner.onboarding.page, .closed)
            XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }

    func testFailedWriteCanDismissWithoutClearingPending() throws {
        try fixture { file in
            let owner = try DesktopWorkspace(path: file.path)
            var setup = DesktopOnboarding()
            try setup.transition(.begin, in: owner)
            try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("backup"))
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            XCTAssertThrowsError(try setup.transition(.skip, in: owner))
            XCTAssertEqual(setup.page, .intro)
            try setup.transition(.dismiss, in: owner)
            XCTAssertEqual(owner.rawSnapshot?.onboardingPending, true)
        }
    }
}
