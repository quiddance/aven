import Foundation
import XCTest

@testable import AvenCore

final class DiagnosticReporterTests: XCTestCase {
    private final class Relay {
        var bodies = [String]()
        var completions = [(Bool) -> Void]()
        var cancelled = 0

        func receive(_ data: Data, complete: @escaping (Bool) -> Void) -> DiagnosticReporter.Cancel {
            bodies.append(String(decoding: data, as: UTF8.self))
            completions.append(complete)
            return { self.cancelled += 1 }
        }
    }

    private func fixture() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func open(_ root: URL, _ marker: String, _ relay: Relay? = nil) -> DiagnosticReporter {
        DiagnosticReporter(
            directory: root, platform: .windows, version: "1.2.3", osVersion: "10.0.0",
            installation: marker, deliver: relay.map { $0.receive })
    }

    func testSyntheticRelaySeesOnlyFixedFieldsAndCancelsInFlight() throws {
        let root = try fixture()
        let relay = Relay()
        let app = open(root, "private-name", relay)
        XCTAssertFalse(app.enabled)
        app.record(.workspaceRead)
        XCTAssertTrue(relay.bodies.isEmpty)
        app.completeSetup(sharing: true)
        XCTAssertEqual(app.entries.first?.status, .pending)
        XCTAssertEqual(
            relay.bodies,
            [
                #"{"code":"install","osVersion":"10.0.0","platform":"windows","version":"1.2.3"}"#
            ])
        relay.completions.first?(true)
        XCTAssertEqual(app.entries.first?.status, .accepted)
        app.crash(start: .distantPast, version: "1.2.3", osVersion: "10.0.0", code: .crashAbort)
        app.crash(
            start: Date(), version: "https://login.example/?key=credential", osVersion: "10.0.0", code: .crashAbort)
        app.crash(start: Date(), version: "1.2.3", osVersion: "10.0.0", code: .crashAbort)
        relay.completions.last?(false)
        XCTAssertEqual(app.entries.first?.status, .unknown)
        app.record(.workspaceWrite)
        XCTAssertEqual(relay.bodies.count, 3)
        XCTAssertFalse(relay.bodies.joined().contains("credential"))
        app.setEnabled(false)
        relay.completions.last?(true)
        XCTAssertEqual(relay.cancelled, 1)
        XCTAssertEqual(app.entries.map(\.status), [.unknown, .unknown, .accepted])
        XCTAssertFalse(open(root, "private-name", relay).enabled)
        XCTAssertEqual(relay.bodies.count, 3)
    }

    func testInstallationMarkersSurviveClearAndDeclinedCopiesAreNotBackfilled() throws {
        let root = try fixture()
        let relay = Relay()
        let app = open(root, "first", relay)
        app.completeSetup(sharing: false)
        XCTAssertFalse(open(root, "declined", relay).enabled)
        let next = open(root, "second", relay)
        next.setEnabled(true)
        XCTAssertTrue(relay.bodies.isEmpty)
        let reinstall = open(root, "replacement", relay)
        XCTAssertEqual(relay.bodies.count, 1)
        XCTAssertTrue(relay.bodies.first?.contains("release_install") == true)
        reinstall.clearLog()
        relay.completions.last?(true)
        XCTAssertTrue(reinstall.entries.isEmpty)
        for marker in ["replacement", "first", "second", "declined"] {
            XCTAssertTrue(open(root, marker, relay).enabled)
        }
        XCTAssertEqual(relay.bodies.count, 1)
    }

    func testDefaultOffCopyIsNotCountedWhenReopenedAfterOptingInOnAnotherCopy() throws {
        let root = try fixture()
        let first = open(root, "A")
        XCTAssertFalse(first.enabled)
        XCTAssertTrue(first.entries.isEmpty)
        let second = open(root, "B")
        XCTAssertFalse(second.enabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("reports.json").path))
        second.setEnabled(true)
        for copy in ["A", "B", "A"] {
            let reopened = open(root, copy)
            XCTAssertTrue(reopened.enabled)
            XCTAssertTrue(reopened.entries.isEmpty)
        }
        let replacement = open(root, "C")
        XCTAssertEqual(replacement.entries.count, 1)
        XCTAssertEqual(replacement.entries.first?.status, .local)
        XCTAssertTrue(replacement.entries.first?.json.contains("release_install") == true)
        XCTAssertEqual(open(root, "C").entries.count, 1)
    }

    func testMalformedLogRecoversWithoutRevokingConsentOrRecountingAnyCopy() throws {
        let root = try fixture()
        let log = root.appendingPathComponent("reports.json")
        let app = open(root, "A")
        app.setEnabled(true)
        let grant = try XCTUnwrap(app.consent)
        XCTAssertEqual(open(root, "B").entries.count, 1)
        try Data("invalid log".utf8).write(to: log)
        let repaired = open(root, "C")
        XCTAssertEqual(repaired.consent, grant)
        XCTAssertNotNil(repaired.warning)
        XCTAssertTrue(repaired.entries.isEmpty)
        let firstRestart = open(root, "A")
        XCTAssertEqual(firstRestart.consent, grant)
        XCTAssertNil(firstRestart.warning)
        XCTAssertTrue(firstRestart.entries.isEmpty)
        firstRestart.record(.workspaceRead)
        for copy in ["B", "C"] {
            let restarted = open(root, copy)
            XCTAssertEqual(restarted.consent, grant)
            XCTAssertNil(restarted.warning)
            XCTAssertEqual(restarted.entries.map(\.json), firstRestart.entries.map(\.json))
        }
    }

    func testUnsafeLogPathIsNotOverwrittenAndKeepsSavedChoiceAndMarkers() throws {
        let root = try fixture()
        let log = root.appendingPathComponent("reports.json")
        let app = open(root, "A")
        app.setEnabled(true)
        let grant = try XCTUnwrap(app.consent)
        try FileManager.default.createDirectory(at: log, withIntermediateDirectories: false)
        let paused = open(root, "B")
        XCTAssertFalse(paused.enabled)
        XCTAssertTrue(paused.needsRevocation)
        XCTAssertNotNil(paused.warning)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: log.path), [])
        try FileManager.default.removeItem(at: log)
        for copy in ["A", "B"] {
            let restored = open(root, copy)
            XCTAssertEqual(restored.consent, grant)
            XCTAssertTrue(restored.entries.isEmpty)
        }
    }

    func testUnreadableHistoryStaysPausedAfterRevocationUntilRestart() throws {
        for initiallyEnabled in [false, true] {
            let root = try fixture()
            let log = root.appendingPathComponent("reports.json")
            let backup = root.appendingPathComponent("backup")
            let app = open(root, "A")
            app.setEnabled(true)
            app.record(.workspaceWrite)
            XCTAssertEqual(app.entries.count, 1)
            if !initiallyEnabled { app.setEnabled(false) }
            let original = try Data(contentsOf: log)
            try FileManager.default.moveItem(at: log, to: backup)
            try FileManager.default.createDirectory(at: log, withIntermediateDirectories: false)
            let paused = open(root, "A")
            XCTAssertEqual(paused.needsRevocation, initiallyEnabled)
            try FileManager.default.removeItem(at: log)
            try FileManager.default.moveItem(at: backup, to: log)
            paused.setEnabled(false)
            XCTAssertFalse(paused.needsRevocation)
            paused.setEnabled(true)
            paused.record(.workspaceRead)
            paused.clearLog()
            XCTAssertFalse(paused.enabled)
            XCTAssertNotNil(paused.warning)
            XCTAssertEqual(try Data(contentsOf: log), original)
            let restarted = open(root, "A")
            XCTAssertFalse(restarted.enabled)
            XCTAssertEqual(restarted.entries.map(\.id), app.entries.map(\.id))
            restarted.setEnabled(true)
            XCTAssertTrue(restarted.enabled)
        }
    }

    func testFailedWriteRevokesImmediatelyAndRequiresRetry() throws {
        let root = try fixture()
        let relay = Relay()
        let app = open(root, "copy", relay)
        app.completeSetup(sharing: true)
        let file = root.appendingPathComponent("enabled")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        app.setEnabled(false)
        XCTAssertEqual(relay.cancelled, 1)
        XCTAssertTrue(app.needsRevocation)
        XCTAssertNotNil(app.warning)
        app.setEnabled(true)
        app.record(.workspaceRead)
        XCTAssertFalse(app.enabled)
        XCTAssertEqual(relay.bodies.count, 1)
        try FileManager.default.removeItem(at: file)
        app.setEnabled(false)
        XCTAssertFalse(app.needsRevocation)
        XCTAssertFalse(open(root, "copy", relay).enabled)
    }

    func testLogFailureCannotContactRelayAndRecoveryKeepsConsent() throws {
        let root = try fixture()
        let relay = Relay()
        let app = open(root, "copy", relay)
        app.setEnabled(true)
        let log = root.appendingPathComponent("reports.json")
        try FileManager.default.createDirectory(at: log, withIntermediateDirectories: false)
        app.record(.workspaceWrite)
        XCTAssertTrue(relay.bodies.isEmpty)
        XCTAssertNotNil(app.warning)
        try FileManager.default.removeItem(at: log)
        app.record(.workspaceRead)
        XCTAssertNil(app.warning)
        XCTAssertTrue(app.enabled)
        XCTAssertEqual(relay.bodies.count, 1)
        let restored = open(root, "copy", relay)
        XCTAssertEqual(restored.entries.first?.status, .unknown)
        XCTAssertEqual(relay.bodies.count, 1)
    }

    func testLinkedLocalStateCannotGrantOrOverwriteAnotherDirectory() throws {
        let root = try fixture()
        let other = try fixture()
        open(other, "original").setEnabled(true)
        let file = other.appendingPathComponent("enabled")
        let original = try Data(contentsOf: file)
        let linked = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: other)
        let app = open(linked, "replacement")
        XCTAssertFalse(app.enabled)
        XCTAssertTrue(app.needsRevocation)
        app.setEnabled(false)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testLocalChoiceCanNeverAuthorizeNetworkOrDisplayInjectedFields() throws {
        let root = try fixture()
        let relay = Relay()
        let app = open(root, "copy")
        app.setEnabled(true)
        XCTAssertFalse(open(root, "replacement", relay).enabled)
        XCTAssertTrue(relay.bodies.isEmpty)
        let local = open(root, "copy")
        local.setEnabled(true)
        local.record(.workspaceWrite)
        XCTAssertEqual(local.entries.first?.status, .local)
        let url = root.appendingPathComponent("reports.json")
        let log = try String(contentsOf: url, encoding: .utf8)
        try Data(log.replacingOccurrences(of: "workspace_write", with: "credential").utf8).write(to: url)
        let reopened = open(root, "replacement")
        XCTAssertTrue(reopened.enabled)
        XCTAssertTrue(reopened.entries.isEmpty)
        XCTAssertNotNil(reopened.warning)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("credential"))
        let restored = open(root, "copy")
        XCTAssertTrue(restored.enabled)
        XCTAssertTrue(restored.entries.isEmpty)
        XCTAssertNil(restored.warning)
    }
}
