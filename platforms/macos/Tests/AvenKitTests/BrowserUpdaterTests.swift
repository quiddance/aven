import Foundation
import XCTest

@testable import AvenKit

final class BrowserUpdaterTests: XCTestCase {
    @MainActor
    func testShutdownReceiptUsesStagedNotesAndIsConsumedByInstalledVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try makeBundle(version: "1.0.0", in: root)
        let installed = try makeBundle(version: "1.1.0", in: root)
        let updater = try XCTUnwrap(BrowserUpdater(bundle: old, supportDirectory: root))
        let replacement = try XCTUnwrap(BrowserUpdater(bundle: installed, supportDirectory: root))
        let checked = try await updater.check()
        let offer = try XCTUnwrap(checked)
        let staged = try await updater.prepare(offer)
        let expected = BrowserReleaseNotes(version: "1.1.0", markdown: "# Staged release")
        XCTAssertEqual(staged.release, expected)
        XCTAssertTrue(staged.isAvailable)

        try updater.recordReleaseForShutdown(staged)
        XCTAssertNil(updater.takeInstalledRelease())
        XCTAssertNil(replacement.takeInstalledRelease())

        try updater.recordReleaseForShutdown(staged)
        try staged.commitForShutdown()
        XCTAssertFalse(staged.isAvailable)
        XCTAssertEqual(replacement.takeInstalledRelease(), expected)
        XCTAssertNil(replacement.takeInstalledRelease())
    }

    @MainActor
    func testStableDoesNotConsumeNightlyReceipts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let stable = try makeBundle(version: "1.1.0", in: root)
        let daily = try makeBundle(version: "1.0.0", in: root, identifier: "dev.aven.browser.nightly")
        XCTAssertEqual(BrowserDistribution.name(stable), "Aven")
        XCTAssertEqual(BrowserDistribution.name(daily), "Aven Nightly")
        let updater = try XCTUnwrap(BrowserUpdater(bundle: daily, supportDirectory: root))
        let other = try XCTUnwrap(BrowserUpdater(bundle: stable, supportDirectory: root))
        let checked = try await updater.check()
        let staged = try await updater.prepare(XCTUnwrap(checked))
        defer { staged.cancel() }
        try updater.recordReleaseForShutdown(staged)
        XCTAssertNil(other.takeInstalledRelease())
        let receipt = root.appendingPathComponent("Aven Nightly/Updates/PendingRelease.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: receipt.path))
    }

    private func makeBundle(version: String, in root: URL, identifier: String = "dev.aven.updater-test") throws
        -> Bundle
    {
        let url = root.appendingPathComponent("Aven-\(version).app")
        let contents = url.appendingPathComponent("Contents")
        let helper = contents.appendingPathComponent("Helpers/aven-updater")
        let settings = contents.appendingPathComponent("Resources/AvenUpdate.json")
        for parent in [helper, settings].map({ $0.deletingLastPathComponent() }) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        let plist = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        try Data("{}".utf8).write(to: settings)
        let script = """
            #!/bin/sh
            if [ "$1" = check ]; then
                echo '{"type":"available","version":"1.1.0","notes":"Previous notes","size":64}'
            else
                echo '{"type":"ready","version":"1.1.0","notes":"# Staged release","expiresAt":4102444800}'
                IFS= read -r approval
                test "$approval" = install
            fi
            """
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        return try XCTUnwrap(Bundle(url: url))
    }
}
