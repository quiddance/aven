import AvenCore
import Foundation
import XCTest

@testable import AvenKit

final class DiaBrowserImportTests: XCTestCase {
    private let extensionID = String(repeating: "a", count: 32)

    private func scratch() throws -> URL {
        let base =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let root = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func fixture(_ root: URL, profiles: [String] = ["Default"]) throws -> URL {
        let source = root.appendingPathComponent("Application Support/Dia/User Data")
        for id in profiles {
            let directory = source.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for file in ["History", "Login Data", "Cookies"] {
                try Data([1]).write(to: directory.appendingPathComponent(file))
            }
            let preferences: [String: Any] = [
                "extensions": [
                    "settings": [
                        extensionID: [
                            "manifest": ["name": "Fixture extension"], "from_webstore": true, "location": 1,
                        ]
                    ]
                ]
            ]
            try JSONSerialization.data(withJSONObject: preferences).write(
                to: directory.appendingPathComponent("Secure Preferences"))
        }
        let export = root.appendingPathComponent("dia.md")
        try Data(
            "# Home\n## Favorites\n- https://example.test/home\n## Tabs\n### Group\n- https://example.test/group\n# Work\n## Tabs\n- https://example.test/work\n"
                .utf8
        ).write(to: export)
        return export
    }

    func testProtectedDiaCanReviewAnExportBeforeSelectingTheDataFolder() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let export = try fixture(root)
        func plan(_ folder: URL?) throws -> LocalBrowserImport {
            try XCTUnwrap(
                LocalBrowserImport.discover(
                    source: .dia, includeProfileData: true, diaExport: export, selectedFolder: folder,
                    requiresSelection: true, library: root))
        }
        let exportOnly = try plan(nil)
        XCTAssertEqual(exportOnly.categories, [.spaces])
        XCTAssertEqual(exportOnly.preview().spaces.count, 2)
        XCTAssertTrue(exportOnly.preview().spaces.allSatisfy { $0.profileID.hasPrefix("Unassigned Dia ") })
        let parent = try plan(root.appendingPathComponent("Application Support/Dia"))
        XCTAssertTrue(parent.usesSelectedFolder)
        XCTAssertTrue(parent.categories.contains(.history))
        let rejected = try plan(root.appendingPathComponent("Application Support"))
        XCTAssertFalse(rejected.usesSelectedFolder)
        XCTAssertEqual(rejected.categories, [.spaces])
        XCTAssertEqual(rejected.preview().spaces.count, 2)
        let combined = try plan(root.appendingPathComponent("Application Support/Dia/User Data"))
        XCTAssertTrue(combined.usesSelectedFolder)
        XCTAssertTrue(combined.categories.contains(.history))
        XCTAssertEqual(Set(combined.preview().spaces.map(\.profileID)), ["Default"])
    }

    @MainActor
    func testSharedProfileOrganizationAndExtensionsAreAdditiveAndProfileBound() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let export = try fixture(root)
        let bytes = try Data(contentsOf: export)
        let plan = LocalBrowserImport(source: .dia, library: root, includeProfileData: true, diaExport: export)
        let source = try XCTUnwrap(plan.chrome)
        XCTAssertEqual(source.keychainService, "Dia Safe Storage")
        XCTAssertEqual(plan.categories, [.spaces, .history, .passwords, .cookies, .extensions])
        XCTAssertEqual(plan.defaultCategories, [.spaces, .history])
        let preview = plan.preview()
        XCTAssertEqual(preview.spaces.map(\.name), ["Home", "Work"])
        XCTAssertEqual(Set(preview.spaces.map(\.profileID)), ["Default"])
        XCTAssertEqual(preview.extensions.count, 1)
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        var progress = BrowserImportProgress(
            source: plan, categories: [.spaces, .extensions], extensions: ["Default/\(extensionID)"])
        let report = await store.importArc(
            source, categories: [.spaces, .extensions], extensions: ["Default/\(extensionID)"],
            progress: { progress.receive($0) })
        XCTAssertFalse(report.hasFailures)
        XCTAssertEqual(report.profilesCreated, 1)
        XCTAssertEqual(
            Set(report.destinationProfiles), Set(store.workspace.profiles.dropFirst(before.profiles.count).map(\.id)))
        XCTAssertTrue(progress.rows.allSatisfy(\.complete))
        XCTAssertFalse(progress.rows.contains { $0.id == .setup })
        let spaces = Array(store.workspace.spaces.dropFirst(before.spaces.count))
        XCTAssertEqual(spaces.map(\.name), ["Home", "Work"])
        XCTAssertEqual(Set(spaces.map(\.profileID)).count, 1)
        XCTAssertEqual(engine.extensionImports.first?.profile, spaces.first?.profileID.uuidString)
        XCTAssertEqual(store.workspace.selectedSpaceID, before.selectedSpaceID)
        XCTAssertEqual(Array(store.workspace.spaces.prefix(before.spaces.count)), before.spaces)
        XCTAssertEqual(try Data(contentsOf: export), bytes)
        XCTAssertEqual(try Workspace.load(from: store.workspaceURL).spaces, store.workspace.spaces)
    }

    @MainActor
    func testReviewedPinsStayInTheChosenSpaceAfterReload() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let export = try fixture(root)
        let link = "https://example.test/visit?source=review#top"
        let bytes = Data("# Home\n## Tabs\n- \(link)\n- \(link)\n# Work\n## Tabs\n- \(link)\n".utf8)
        try bytes.write(to: export)
        let plan = LocalBrowserImport(source: .dia, library: root, includeProfileData: true, diaExport: export)
        let source = try XCTUnwrap(plan.chrome)
        let choices = try XCTUnwrap(plan.preview().diaPinReview?.entries)
        XCTAssertEqual(choices.count, 3)
        XCTAssertEqual(plan.preview().diaPinReview?.entries.map(\.id), choices.map(\.id))
        let store = AvenStore(engine: TestEngine(), stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        let ids = Set([choices[1].id])
        let cancelled = await store.importArc(source, categories: [], diaPins: ids)
        XCTAssertTrue(cancelled.rows.isEmpty)
        XCTAssertEqual(store.workspace.spaces, before.spaces)
        let report = await store.importArc(source, categories: [.spaces], diaPins: ids)
        XCTAssertFalse(report.hasFailures)
        let restored = try Workspace.load(from: store.workspaceURL)
        XCTAssertEqual(restored.selectedSpaceID, before.selectedSpaceID)
        XCTAssertEqual(Array(restored.spaces.prefix(before.spaces.count)), before.spaces)
        let added = Array(restored.spaces.dropFirst(before.spaces.count))
        XCTAssertEqual(added.map(\.name), ["Home", "Work"])
        XCTAssertEqual(added.map { $0.tabs.map(\.pinned) }, [[false, true], [false]])
        XCTAssertEqual(added.first?.tabs.last?.pinnedURL?.absoluteString, link)
        XCTAssertEqual(Set(added.map(\.profileID)).count, 1)
        XCTAssertEqual(plan.preview().spaces.map(\.pins), [0, 0])
        XCTAssertEqual(try Data(contentsOf: export), bytes)
    }

    func testMultipleStoresDoNotGuessExportBindingsAndBadExportKeepsOtherDataAvailable() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let export = try fixture(root, profiles: ["Default", "Profile 2"])
        let plan = LocalBrowserImport(source: .dia, library: root, includeProfileData: true, diaExport: export)
        XCTAssertTrue(plan.preview().spaces.allSatisfy { $0.profileID.hasPrefix("Unassigned Dia ") })
        XCTAssertEqual(plan.chrome?.profiles.count, 4)
        try Data("invalid export".utf8).write(to: export)
        let invalid = LocalBrowserImport(source: .dia, library: root, includeProfileData: true, diaExport: export)
        XCTAssertFalse(invalid.categories.contains(.spaces))
        XCTAssertTrue(invalid.categories.contains(.history))
        XCTAssertFalse(invalid.preview().issues.isEmpty)
        let link = root.appendingPathComponent("linked.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: export)
        XCTAssertFalse(
            LocalBrowserImport(source: .dia, library: root, includeProfileData: true, diaExport: link).categories
                .contains(.spaces))
    }

    func testInstalledDiaPreviewWhenExplicitlyRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["AVEN_DIA_EXPORT"] else {
            throw XCTSkip("Requires an explicitly selected local Dia export")
        }
        let file = URL(fileURLWithPath: path)
        let before = try Data(contentsOf: file)
        let plan = LocalBrowserImport(source: .dia, includeProfileData: true, diaExport: file)
        let preview = plan.preview()
        XCTAssertEqual(preview.spaces.count, 4)
        XCTAssertEqual(Set(preview.spaces.map(\.profileID)), ["Default"])
        XCTAssertTrue(plan.categories.contains(.spaces))
        XCTAssertEqual(try Data(contentsOf: file), before)
        if let output = ProcessInfo.processInfo.environment["AVEN_DIA_PREVIEW_RECEIPT"] {
            let summary: [String: Any] = [
                "spaces": preview.spaces.count,
                "tabs": preview.spaces.reduce(0) { $0 + $1.tabs + $1.pins + $1.essentials },
                "sourceProfiles": Set(preview.spaces.map(\.profileID)).count, "extensions": preview.extensions.count,
                "skipped": preview.skippedOrganizationItems, "sourceExportUnchanged": true, "applied": false,
            ]
            try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: output))
        }
    }
}
