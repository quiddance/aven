import AvenCore
import Foundation
import XCTest

@testable import AvenKit

@MainActor
final class ProfileStartupTests: XCTestCase {
    private final class Engine: TestEngine {
        var subscriptions: [String] = []

        override func observeDownloads(forProfiles profileIDs: [String]) {
            subscriptions += profileIDs
        }
    }

    func testRestorePrioritizesSelectionAndRechecksAccess() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        workspace.version = 2
        let initial = workspace.profiles[0].id
        let second = AvenProfile(name: "Other")
        let third = AvenProfile(name: "Later")
        let locked = AvenProfile(name: "Protected")
        workspace.profiles += [second, third, locked]
        let other = AvenSpace(name: "Other", profileID: second.id)
        var protected = AvenSpace(name: "Protected", profileID: locked.id)
        protected.protection = .init(method: .deviceOwner)
        workspace.spaces += [other, AvenSpace(name: "Later", profileID: third.id), protected]
        try workspace.save(to: url)
        let engine = Engine()
        var settings: [String] = []
        engine.profileSettingsHandler = { id, _ in
            settings.append(id)
            return [:]
        }
        let store = AvenStore(engine: engine, stateURL: url, monitorDownloadFiles: false)
        defer { store.shutdown() }
        let accessible = [initial, second.id, third.id].map(\.uuidString)
        XCTAssertEqual(Set(engine.subscriptions), Set(accessible))
        XCTAssertEqual(settings, [initial.uuidString])
        store.selectSpace(other.id)
        store.selectSpace(other.id)
        XCTAssertEqual(settings, [initial, second.id].map(\.uuidString))
        try await Task.sleep(for: .milliseconds(3300))
        XCTAssertEqual(settings, accessible)
        XCTAssertTrue(store.pages.isEmpty)
        store.shutdown()
        store.observeProfileIfNeeded(locked.id)
        XCTAssertEqual(engine.subscriptions.count, 3)
    }
}
