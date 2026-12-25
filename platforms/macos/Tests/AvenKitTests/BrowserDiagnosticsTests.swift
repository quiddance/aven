import AvenCore
import XCTest

@testable import AvenKit

@MainActor
final class BrowserDiagnosticsTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func settled(_ diagnostics: BrowserDiagnostics) async {
        for _ in 0..<100 {
            if diagnostics.entries.allSatisfy({ $0.status != .pending }) { return }
            await Task.yield()
        }
        XCTFail("Pending diagnostics")
    }

    func testNoTrafficBeforeChoiceAndAtMostOneCountPerCopy() async throws {
        let root = try fixture()
        var sent = [String]()
        let transport: BrowserDiagnostics.Send = { url, data in
            XCTAssertEqual(url.absoluteString, "https://aven.space/api/browser-diagnostics/v1/dev")
            sent.append(String(decoding: data, as: UTF8.self))
            return true
        }
        let dev = BrowserDiagnostics(
            root: root, environment: .dev, version: "1.0.0", osVersion: "15.2.0", send: transport)
        dev.record(.workspaceRead)
        dev.crash(start: Date(), version: "1.0.0", osVersion: "14.7.2", code: .crashOther)
        XCTAssertFalse(dev.enabled)
        XCTAssertTrue(dev.entries.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        dev.completeSetup(sharing: true)
        await settled(dev)
        XCTAssertEqual(sent, [#"{"code":"install","osVersion":"15.2.0","platform":"macos","version":"1.0.0"}"#])
        XCTAssertEqual(dev.entries.map(\.json), sent)
        XCTAssertEqual(dev.entries.first?.status, .accepted)
        let update = BrowserDiagnostics(
            root: root, environment: .dev, version: "1.0.1", osVersion: "15.2.0", send: transport)
        XCTAssertTrue(update.enabled)
        await settled(update)
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(
            sent.last, #"{"code":"release_install","osVersion":"15.2.0","platform":"macos","version":"1.0.1"}"#)
        XCTAssertEqual(update.entries.reversed().map(\.json), sent)
        let prod = BrowserDiagnostics(
            root: root, environment: .production, version: "1.0.0", osVersion: "15.2.0", send: transport)
        XCTAssertFalse(prod.enabled)
        XCTAssertTrue(prod.entries.isEmpty)
        update.clearLog()
        update.setEnabled(false)
        update.record(.bridgeMismatch)
        let reopened = BrowserDiagnostics(
            root: root, environment: .dev, version: "1.0.1", osVersion: "15.2.0", send: transport)
        XCTAssertFalse(reopened.enabled)
        reopened.setEnabled(true)
        await settled(reopened)
        XCTAssertTrue(reopened.entries.isEmpty)
        let rollback = BrowserDiagnostics(
            root: root, environment: .dev, version: "1.0.0", osVersion: "15.3.0", send: transport)
        await settled(rollback)
        XCTAssertTrue(rollback.entries.isEmpty)
        XCTAssertEqual(sent.count, 2)
    }

    func testNoBackfillWhenDisabledAndNoDuplicateAfterOSUpdate() async throws {
        let root = try fixture()
        var sent = [String]()
        func app(_ version: String, _ os: String) -> BrowserDiagnostics {
            BrowserDiagnostics(root: root, environment: .production, version: version, osVersion: os) { _, body in
                sent.append(String(decoding: body, as: UTF8.self))
                return false
            }
        }
        let first = app("1.0.0", "15.1.0")
        first.completeSetup(sharing: true)
        await settled(first)
        let upgradedOS = app("1.0.0", "15.2.0")
        await settled(upgradedOS)
        XCTAssertEqual(sent.count, 1)
        upgradedOS.setEnabled(false)
        let skipped = app("1.1.0", "15.2.0")
        XCTAssertFalse(skipped.enabled)
        let current = app("1.2.0", "15.2.0")
        XCTAssertEqual(sent.count, 1)
        current.setEnabled(true)
        current.record(.releaseInstall)
        await settled(current)
        XCTAssertEqual(sent.count, 1, "Enabling updates must not retroactively count the installed copy")
        let next = app("1.3.0", "15.2.0")
        await settled(next)
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(
            sent.last, #"{"code":"release_install","osVersion":"15.2.0","platform":"macos","version":"1.3.0"}"#)
        let relaunched = app("1.3.0", "15.2.0")
        await settled(relaunched)
        XCTAssertEqual(sent.count, 2)
    }

    func testRealFileReplacementsCountAsUpdatesEvenAtTheSameVersion() async throws {
        let root = try fixture()
        let executable = root.appendingPathComponent("private-fixture-name")
        let previous = root.appendingPathComponent("old-copy")
        let fm = FileManager.default
        var sent = [String]()
        func app(_ version: String, _ file: URL) -> BrowserDiagnostics {
            BrowserDiagnostics(
                root: root, environment: .dev, version: version, osVersion: "15.2.0", executable: file
            ) { _, data in
                sent.append(String(decoding: data, as: UTF8.self))
                return true
            }
        }
        try Data("test executable".utf8).write(to: executable)
        let first = app("1.0.0", executable)
        first.completeSetup(sharing: true)
        await settled(first)
        first.clearLog()
        try fm.moveItem(at: executable, to: previous)
        await settled(app("1.0.0", previous))
        try fm.copyItem(at: previous, to: executable)
        await settled(app("1.0.0", executable))
        await settled(app("1.0.0", executable))
        await settled(app("1.0.0", previous))
        await settled(app("2.0.0", executable))
        try Data("replacement".utf8).write(to: executable, options: .atomic)
        await settled(app("1.0.0", executable))
        XCTAssertEqual(
            sent,
            [
                #"{"code":"install","osVersion":"15.2.0","platform":"macos","version":"1.0.0"}"#,
                #"{"code":"release_install","osVersion":"15.2.0","platform":"macos","version":"1.0.0"}"#,
                #"{"code":"release_install","osVersion":"15.2.0","platform":"macos","version":"2.0.0"}"#,
                #"{"code":"release_install","osVersion":"15.2.0","platform":"macos","version":"1.0.0"}"#,
            ])
        let marker = try String(contentsOf: root.appendingPathComponent("dev/enabled"), encoding: .utf8)
        XCTAssertFalse(marker.contains("private-fixture-name"))
    }

    func testDeclinedFirstInstallStaysDeclinedWhenUpdatesAreAllowed() async throws {
        let root = try fixture()
        let executable = root.appendingPathComponent("fixture")
        var codes = [String]()
        func app() -> BrowserDiagnostics {
            BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0", executable: executable) { _, data in
                let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                codes.append(body?["code"] as? String ?? "")
                return true
            }
        }
        try Data().write(to: executable)
        let first = app()
        first.completeSetup(sharing: false)
        first.setEnabled(true)
        await settled(first)
        await settled(app())
        XCTAssertTrue(codes.isEmpty)
        try Data().write(to: executable, options: .atomic)
        await settled(app())
        XCTAssertEqual(codes, ["release_install"])
    }

    func testOldStackConsentMustBeRenewedAndLifetimeMarkerSurvives() async throws {
        let root = try fixture()
        let directory = root.appendingPathComponent("dev")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let oldConsent = try JSONSerialization.data(withJSONObject: ["schema": 2, "granted": 1])
        try oldConsent.write(to: directory.appendingPathComponent("enabled"))
        let log: [String: Any] = [
            "installAttempted": true,
            "entries": [
                [
                    "id": UUID().uuidString, "date": 1, "status": "Unconfirmed",
                    "json": #"{"code":"install","platform":"macos","version":"1.0.0"}"#,
                ]
            ],
        ]
        try JSONSerialization.data(withJSONObject: log).write(to: directory.appendingPathComponent("reports.json"))
        var reports = [String]()
        let send: BrowserDiagnostics.Send = { _, data in
            reports.append(String(decoding: data, as: UTF8.self))
            return true
        }
        let previous = BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0", send: send)
        XCTAssertFalse(previous.enabled)
        XCTAssertNotNil(previous.warning)
        let retained = try XCTUnwrap(previous.entries.first)
        previous.setEnabled(true)
        await settled(previous)
        XCTAssertTrue(reports.isEmpty)
        let update = BrowserDiagnostics(root: root, environment: .dev, version: "1.1.0", send: send)
        await settled(update)
        XCTAssertEqual(reports.count, 1)
        XCTAssertTrue(reports.first?.contains("release_install") == true)
        XCTAssertEqual(update.entries.last?.id, retained.id)
        let reopened = BrowserDiagnostics(root: root, environment: .dev, version: "1.1.0", send: send)
        XCTAssertEqual(reopened.entries.last?.id, retained.id)
        XCTAssertEqual(reopened.entries.count, 2)
    }

    func testOSNormalizationStripsLabelsAndRejectsUnknownText() {
        XCTAssertEqual(DiagnosticOS.crashVersion("macOS 15.3.2 (24D81)"), "15.3.2")
        XCTAssertEqual(DiagnosticOS.crashVersion("Version 26.4 (Build 25E1)"), "26.4.0")
        XCTAssertEqual(DiagnosticOS.crashVersion("14.0"), "14.0.0")
        for raw in ["14.4 /Users/name", "15.2.0-private", "macOS 15.2.0 (user@example.org)", "MacBook 15.2.0", ""] {
            XCTAssertNil(DiagnosticOS.crashVersion(raw))
        }
    }

    func testStacklessFaultsOnDifferentVersionsAreNotSuppressed() async throws {
        let service = BrowserDiagnostics(root: try fixture(), environment: .dev, version: "1.0.1") { _, _ in true }
        service.completeSetup(sharing: true)
        for (app, os) in [("1.0.0", "14.7.2"), ("1.0.1", "14.7.2"), ("1.0.1", "15.2.0"), ("1.0.1", "15.2.0")] {
            service.crash(start: Date(), version: app, osVersion: os, code: .crashBus)
        }
        await settled(service)
        XCTAssertEqual(service.entries.count, 4)
    }

    func testCrashConsentBoundaryAndErrorSuppression() async throws {
        let root = try fixture()
        var bodies = [String]()
        let service = BrowserDiagnostics(root: root, environment: .production, version: "1.0.0") { url, body in
            XCTAssertEqual(url.absoluteString, "https://aven.space/api/browser-diagnostics/v1/production")
            bodies.append(String(decoding: body, as: UTF8.self))
            return false
        }
        service.completeSetup(sharing: true)
        await settled(service)
        let previousConsent = Date()
        service.setEnabled(false)
        service.setEnabled(true)
        service.crash(start: .distantPast, version: "1.0.0", osVersion: "14.7.2", code: .crashAbort)
        service.crash(start: previousConsent, version: "1.0.0", osVersion: "14.7.2", code: .crashAbort)
        service.crash(start: Date(), version: "secret", osVersion: "14.7.2", code: .crashMemory)
        service.crash(
            start: Date(), version: "0.9.0", osVersion: "14.7.2",
            code: try XCTUnwrap(DiagnosticCrashes.code(signal: SIGSEGV)))
        service.record(.workspaceWrite)
        service.record(.workspaceWrite)
        await settled(service)
        XCTAssertEqual(bodies.count, 3)
        XCTAssertTrue(
            bodies.contains(#"{"code":"crash_memory","osVersion":"14.7.2","platform":"macos","version":"0.9.0"}"#))
        XCTAssertEqual(Set(service.entries.map(\.json)), Set(bodies))
        XCTAssertTrue(service.entries.allSatisfy { $0.status == .unknown })
        XCTAssertEqual(DiagnosticCrashes.code(signal: nil), .crashOther)
        XCTAssertEqual(DiagnosticCrashes.code(signal: SIGTRAP), .crashTrap)
    }

    func testDisableCancelsQueuedReportsAndClearDoesNotResetConsent() async throws {
        let service = BrowserDiagnostics(root: try fixture(), environment: .dev, version: "1.2.3") { _, _ in
            XCTFail("Must not send after revocation")
            return true
        }
        service.completeSetup(sharing: true)
        service.record(.workspaceWrite)
        service.setEnabled(false)
        await Task.yield()
        XCTAssertFalse(service.enabled)
        XCTAssertFalse(service.entries.contains { $0.status == .pending })
        service.clearLog()
        XCTAssertFalse(service.enabled)
        XCTAssertTrue(service.entries.isEmpty)
    }

    func testLogMustBeWritableBeforeSending() async throws {
        let root = try fixture()
        let service = BrowserDiagnostics(root: root, environment: .dev, version: "1.2.3") { _, _ in
            XCTFail("Unlogged report")
            return false
        }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("dev/reports.json"), withIntermediateDirectories: true)
        service.completeSetup(sharing: true)
        service.record(.bridgeMismatch)
        await Task.yield()
        XCTAssertTrue(service.entries.isEmpty)
        XCTAssertNotNil(service.warning)
        let reopened = BrowserDiagnostics(root: root, environment: .dev, version: "1.2.3") { _, _ in
            XCTFail("Corrupt log must pause reporting")
            return false
        }
        XCTAssertFalse(reopened.enabled)
        XCTAssertNotNil(reopened.warning)
    }

    func testFaultsCarryOnlyFixedStageCodesEvenWithSensitiveErrorContext() async throws {
        let root = try fixture()
        let context = DecodingError.Context(codingPath: [], debugDescription: "https://private.example/secret")
        let encoding = EncodingError.Context(codingPath: [], debugDescription: "/Users/private")
        let io = NSError(domain: "sensitive", code: 123, userInfo: [NSFilePathErrorKey: "/Users/private"])
        let service = BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0", osVersion: "15.2.0") { _, _ in
            true
        }
        service.completeSetup(sharing: true)
        await settled(service)
        service.record(.loadFailure(DecodingError.dataCorrupted(context)))
        service.record(.saveFailure(EncodingError.invalidValue("secret", encoding)))
        service.record(.loadFailure(WorkspaceError.invalid))
        service.record(.saveFailure(WorkspaceError.invalid))
        service.record(.loadFailure(io))
        service.record(.saveFailure(io))
        service.record(.bridgeMismatch)
        await settled(service)
        let expected = [
            "install", "workspace_decode", "workspace_encode", "workspace_load_invalid", "workspace_save_invalid",
            "workspace_read", "workspace_write", "bridge_mismatch",
        ]
        XCTAssertEqual(
            service.entries.reversed().map(\.json),
            expected.map {
                #"{"code":"\#($0)","osVersion":"15.2.0","platform":"macos","version":"1.0.0"}"#
            })
        let log = try String(contentsOf: root.appendingPathComponent("dev/reports.json"), encoding: .utf8)
        for secret in ["private", "secret", "sensitive"] { XCTAssertFalse(log.contains(secret)) }
    }

    func testCrashAndErrorLimitsSurviveRelaunchAndUnconfirmedDelivery() async throws {
        let root = try fixture()
        var now = Date()
        var calls = 0
        func reporter() -> BrowserDiagnostics {
            BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0", now: { now }) { _, _ in
                calls += 1
                return false
            }
        }
        let initial = reporter()
        initial.completeSetup(sharing: true)
        initial.record(.workspaceDecode)
        initial.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashBus)
        await settled(initial)
        XCTAssertEqual(calls, 3)
        now.addTimeInterval(86399)
        let restarted = reporter()
        for _ in 0..<100 {
            restarted.record(.workspaceDecode)
            restarted.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashBus)
        }
        restarted.record(.crashOther)
        restarted.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .workspaceWrite)
        restarted.record(.install)
        restarted.record(.workspaceEncode)
        await settled(restarted)
        XCTAssertEqual(calls, 4)
        now.addTimeInterval(1)
        restarted.record(.workspaceDecode)
        restarted.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashBus)
        await settled(restarted)
        XCTAssertEqual(calls, 6)
        XCTAssertEqual(restarted.entries.count, 6)
    }

    func testSignalClassificationExcludesTermination() {
        XCTAssertEqual(DiagnosticCrashes.code(signal: SIGBUS), .crashBus)
        XCTAssertEqual(DiagnosticCrashes.code(signal: SIGFPE), .crashArithmetic)
        XCTAssertEqual(DiagnosticCrashes.code(signal: SIGILL), .crashInstruction)
        XCTAssertEqual(DiagnosticCrashes.code(signal: SIGABRT), .crashAbort)
        for signal in [SIGKILL, SIGTERM, SIGHUP, SIGINT, SIGQUIT] {
            XCTAssertNil(DiagnosticCrashes.code(signal: signal))
        }
    }

    func testLogRollsOverWithoutChangingWhatWasSent() async throws {
        let root = try fixture()
        var count = 0
        var now = Date()
        let service = BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0", now: { now }) { _, _ in
            count += 1
            return true
        }
        service.completeSetup(sharing: true)
        await settled(service)
        for index in 1...101 {
            now.addTimeInterval(86400)
            service.crash(start: now, version: "1.0.\(index)", osVersion: "14.7.2", code: .crashAbort)
            await settled(service)
        }
        XCTAssertEqual(count, 102)
        XCTAssertEqual(service.entries.count, 100)
        XCTAssertTrue(service.entries.first?.json.contains("1.0.101") == true)
        XCTAssertTrue(service.entries.last?.json.contains("1.0.2") == true)
    }

    func testCannotReenableUntilFailedRevocationIsResolved() throws {
        let root = try fixture()
        let marker = root.appendingPathComponent("dev/enabled")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: true)
        let service = BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0") { _, _ in
            XCTFail("Consent cannot be read")
            return false
        }
        XCTAssertTrue(service.needsRevocation)
        service.setEnabled(true)
        XCTAssertFalse(service.enabled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        try FileManager.default.removeItem(at: marker)
        service.setEnabled(false)
        XCTAssertFalse(service.needsRevocation)
    }

    func testOldConsentDoesNotAuthorizeExpandedReports() throws {
        let root = try fixture()
        let directory = root.appendingPathComponent("dev")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Date()).write(to: directory.appendingPathComponent("enabled"))
        let service = BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0") { _, _ in
            XCTFail("Old opt-in reused")
            return false
        }
        XCTAssertFalse(service.enabled)
        XCTAssertNotNil(service.warning)
        XCTAssertFalse(service.awaitingChoice)
    }

    func testTenThousandContinuousFaultsWalkTheStackOnlyOnceAndSendOneBand() async throws {
        var walks = 0
        var sent = [Data]()
        let build = UUID()
        let service = BrowserDiagnostics(
            root: try fixture(), environment: .dev, version: "1.0.0",
            capture: {
                walks += 1
                return DiagnosticReport.Stack(build: build, offsets: [1024, 2048])
            }
        ) { _, data in
            sent.append(data)
            return true
        }
        service.record(.invalidLayout)
        service.completeSetup(sharing: true)
        await settled(service)
        XCTAssertEqual(walks, 0)
        for _ in 0..<10_000 { service.record(.invalidLayout) }
        XCTAssertEqual(walks, 1)
        XCTAssertEqual(service.entries.count, 1)
        service.flushBurst(.invalidLayout)
        await settled(service)
        XCTAssertEqual(sent.count, 2)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: sent[1]) as? [String: Any])
        XCTAssertEqual(json["repeatBand"] as? String, "100+")
        XCTAssertEqual((json["stack"] as? [String: Any])?["offsets"] as? [Int], [1024, 2048])
        XCTAssertEqual(service.entries.first?.json, String(decoding: sent[1], as: UTF8.self))
        service.record(.invalidLayout)
        XCTAssertEqual(walks, 1)
        service.record(.invalidTransition)
        service.setEnabled(false)
        service.flushBurst(.invalidTransition)
        await Task.yield()
        XCTAssertEqual(sent.count, 2)
    }

    func testContinuousFaultTimerFlushesWithoutAnotherFrame() async throws {
        let delivered = expectation(description: "One coalesced fault")
        let service = BrowserDiagnostics(root: try fixture(), environment: .dev, version: "1.0.0") { _, data in
            if String(decoding: data, as: UTF8.self).contains(#""repeatBand":"2-9""#) {
                delivered.fulfill()
            }
            return true
        }
        service.completeSetup(sharing: true)
        service.record(.invalidTransition)
        service.record(.invalidTransition)
        await fulfillment(of: [delivered], timeout: 10)
        await settled(service)
        XCTAssertEqual(service.entries.count, 2)
        XCTAssertEqual(service.entries.first?.status, .accepted)
    }

    func testMetricKitInspectsEligibleStacksBeforeDeduplicating() async throws {
        var walks = 0
        let service = BrowserDiagnostics(root: try fixture(), environment: .dev, version: "1.0.0") { _, _ in true }
        func crash(_ start: Date) {
            service.crash(start: start, version: "1.0.0", osVersion: "14.7.2", code: .crashBus) {
                walks += 1
                return nil
            }
        }
        crash(Date())
        service.completeSetup(sharing: true)
        crash(.distantPast)
        XCTAssertEqual(walks, 0)
        crash(Date())
        crash(Date())
        XCTAssertEqual(walks, 2)
        await settled(service)
        XCTAssertEqual(service.entries.count, 2, "One install and one code-only fallback")
    }

    func testDistinctCrashesSharingOneSignalSurviveAndDeduplicateAcrossRelaunch() async throws {
        let root = try fixture()
        let build = UUID()
        let first = try XCTUnwrap(DiagnosticReport.Stack(build: build, offsets: [1024, 2048]))
        let second = try XCTUnwrap(DiagnosticReport.Stack(build: build, offsets: [2048, 1024]))
        let rebuilt = try XCTUnwrap(DiagnosticReport.Stack(build: UUID(), offsets: first.offsets))
        var sent = [Data]()
        var now = Date()
        func reporter() -> BrowserDiagnostics {
            BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0", now: { now }) { _, body in
                sent.append(body)
                return false
            }
        }
        let initial = reporter()
        initial.completeSetup(sharing: true)
        for stack in [first, first, second, rebuilt, nil, nil] {
            initial.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashMemory) { stack }
        }
        await settled(initial)
        XCTAssertEqual(sent.count, 5, "Install, three stacks, one code-only fallback")
        XCTAssertEqual(Set(sent).count, 5)
        let relaunched = reporter()
        for stack in [nil, first, second, rebuilt] {
            relaunched.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashMemory) { stack }
        }
        await settled(relaunched)
        XCTAssertEqual(sent.count, 5)
        now.addTimeInterval(86400)
        relaunched.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashMemory) { first }
        await settled(relaunched)
        XCTAssertEqual(sent.count, 6)
    }

    func testDistinctStackBudgetIsSeparateForCrashesAndHandledErrors() async throws {
        let root = try fixture()
        let build = UUID()
        var offset: UInt32 = 100
        var now = Date()
        func reporter() -> BrowserDiagnostics {
            BrowserDiagnostics(
                root: root, environment: .dev, version: "1.0.0", now: { now },
                capture: { DiagnosticReport.Stack(build: build, offsets: [offset]) }
            ) { _, _ in true }
        }
        let service = reporter()
        service.completeSetup(sharing: true)
        await settled(service)
        for _ in 0..<10 {
            service.record(.workspaceWrite)
            await settled(service)
            offset += 4
        }
        XCTAssertEqual(service.entries.count, 9)
        for _ in 0..<10 {
            service.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashTrap) {
                DiagnosticReport.Stack(build: build, offsets: [offset])
            }
            await settled(service)
            offset += 4
        }
        XCTAssertEqual(service.entries.count, 17)
        let next = reporter()
        next.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashBus) {
            XCTFail("No tree inspection once crash budget is spent")
            return nil
        }
        next.record(.workspaceRead)
        await settled(next)
        XCTAssertEqual(next.entries.count, 17)
        now.addTimeInterval(86400)
        next.record(.workspaceRead)
        next.crash(start: now, version: "1.0.0", osVersion: "14.7.2", code: .crashBus)
        await settled(next)
        XCTAssertEqual(next.entries.count, 19)
    }

    func testContinuousFaultCanReportADifferentStackAfterSamplingCooldown() async throws {
        var now = Date()
        let build = UUID()
        var offset: UInt32 = 1024
        var walks = 0
        let service = BrowserDiagnostics(
            root: try fixture(), environment: .dev, version: "1.0.0", now: { now },
            capture: {
                walks += 1
                return DiagnosticReport.Stack(build: build, offsets: [offset])
            }
        ) { _, _ in true }
        service.completeSetup(sharing: true)
        service.record(.invalidLayout)
        service.flushBurst(.invalidLayout)
        await settled(service)
        now.addTimeInterval(59)
        service.record(.invalidLayout)
        XCTAssertEqual(walks, 1)
        now.addTimeInterval(1)
        service.record(.invalidLayout)
        service.flushBurst(.invalidLayout)
        XCTAssertEqual(walks, 2)
        XCTAssertEqual(service.entries.count, 2)
        offset += 4
        now.addTimeInterval(60)
        service.record(.invalidLayout)
        service.flushBurst(.invalidLayout)
        await settled(service)
        XCTAssertEqual(walks, 3)
        XCTAssertEqual(service.entries.count, 3)
    }

    func testOffByDefaultAndNoCaptureOrBackfillAfterDeclining() async throws {
        let root = try fixture()
        var captures = 0
        var reports = [String]()
        func app(_ version: String) -> BrowserDiagnostics {
            BrowserDiagnostics(
                root: root, environment: .dev, version: version,
                capture: {
                    captures += 1
                    return nil
                }
            ) { _, body in
                reports.append(String(decoding: body, as: UTF8.self))
                return true
            }
        }
        let first = app("1.0.0")
        XCTAssertTrue(first.awaitingChoice)
        XCTAssertFalse(first.enabled)
        first.completeSetup(sharing: false)
        first.completeSetup(sharing: true)
        XCTAssertFalse(first.enabled)
        let update = app("1.1.0")
        update.record(.workspaceRead)
        update.record(.invalidTransition)
        // Two adjacent Date() reads can land in the same clock tick.
        let beforeConsent = Date().addingTimeInterval(-1)
        update.crash(start: beforeConsent, version: "1.1.0", osVersion: "15.2.0", code: .crashMemory) {
            XCTFail("No crash stack without opt-in")
            return nil
        }
        update.setEnabled(true)
        update.crash(start: beforeConsent, version: "1.1.0", osVersion: "15.2.0", code: .crashMemory)
        await settled(update)
        let original = app("1.0.0")
        await settled(original)
        XCTAssertEqual(captures, 0)
        XCTAssertTrue(reports.isEmpty)
        let later = app("1.2.0")
        later.record(.workspaceRead)
        later.crash(start: Date(), version: "1.2.0", osVersion: "15.2.0", code: .crashTrap)
        await settled(later)
        XCTAssertEqual(reports.count, 3)
        for code in ["release_install", "workspace_read", "crash_trap"] {
            XCTAssertTrue(reports.contains { $0.contains(code) })
        }
        XCTAssertEqual(captures, 1)
    }

    func testOnlyFullLegacyConsentEnablesTheSingleSwitch() async throws {
        for mask in 0..<16 {
            let root = try fixture()
            let directory = root.appendingPathComponent("dev")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let choices = [
                "installs": mask & 1 != 0, "updates": mask & 2 != 0, "crashes": mask & 4 != 0, "errors": mask & 8 != 0,
            ]
            var saved: [String: Any] = ["schema": 4, "preferences": choices, "installations": []]
            if mask & 4 != 0 { saved["granted"] = 1 }
            try JSONSerialization.data(withJSONObject: saved).write(to: directory.appendingPathComponent("enabled"))
            var sent = 0
            let service = BrowserDiagnostics(root: root, environment: .dev, version: "1.1.0") { _, _ in
                sent += 1
                return true
            }
            XCTAssertEqual(service.enabled, mask == 15)
            XCTAssertFalse(service.awaitingChoice)
            service.record(.workspaceWrite)
            service.crash(start: Date(), version: "1.1.0", osVersion: "15.2.0", code: .crashTrap)
            await settled(service)
            XCTAssertEqual(sent, mask == 15 ? 3 : 0, "mask \(mask)")
        }
    }

    func testSingleSwitchCancelsAllDeliveriesAndBursts() async throws {
        let service = BrowserDiagnostics(root: try fixture(), environment: .dev, version: "1.0.0") { _, _ in
            XCTFail("Cancelled report was sent")
            return true
        }
        service.completeSetup(sharing: true)
        service.record(.workspaceWrite)
        service.record(.invalidLayout)
        service.crash(start: Date(), version: "1.0.0", osVersion: "15.2.0", code: .crashTrap)
        service.setEnabled(false)
        service.flushBurst(.invalidLayout)
        await settled(service)
        XCTAssertEqual(service.entries.count, 3)
        XCTAssertTrue(service.entries.allSatisfy { $0.status == .unknown })
    }

    func testLegacyOptOutAndOptInAndExistingUnconfiguredInstall() async throws {
        for state in ["disabled", "enabled", "unconfigured"] {
            let root = try fixture()
            let directory = root.appendingPathComponent("dev")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if state != "unconfigured" {
                try Data(#"{"installAttempted":true,"reportedReleases":["1.0.0"],"entries":[]}"#.utf8)
                    .write(to: directory.appendingPathComponent("reports.json"))
            }
            if state == "enabled" {
                try Data(#"{"schema":3,"granted":1}"#.utf8).write(to: directory.appendingPathComponent("enabled"))
            }
            let service = BrowserDiagnostics(root: root, environment: .dev, version: "1.1.0") { _, _ in true }
            await settled(service)
            XCTAssertEqual(service.enabled, state == "enabled")
            XCTAssertEqual(service.entries.count, state == "enabled" ? 1 : 0)
            if state == "enabled" {
                XCTAssertTrue(service.entries.first?.json.contains("release_install") == true)
            }
        }
    }

    func testOnlyExplicitDistributionBuildsReachProduction() {
        func channel(
            _ id: String?, _ development: Bool?, disabled: String? = nil, flags: [String] = []
        ) -> DiagnosticsEnvironment? {
            BrowserDiagnostics.channel(identifier: id, development: development, disabled: disabled, arguments: flags)
        }
        let regular = "dev.aven.browser"
        XCTAssertEqual(channel(regular, false), .production)
        XCTAssertEqual(channel(regular, true), .dev)
        for flag in [false, true] {
            XCTAssertEqual(channel("dev.aven.browser.rehearsal", flag), .dev)
            XCTAssertNil(channel(regular, flag, disabled: "1"))
            XCTAssertNil(channel(regular, flag, flags: ["--aven-smoke-headless"]))
            XCTAssertNil(channel(regular, flag, flags: ["--aven-smoke-result=/tmp/fixture"]))
            XCTAssertNil(channel("dev.aven.browser.rehearsal", flag, disabled: "1"))
            XCTAssertNil(channel("unknown", flag))
            XCTAssertNil(channel(nil, flag))
        }
        XCTAssertNil(channel(regular, nil))
        XCTAssertNil(channel("dev.aven.browser.rehearsal", nil))
    }

    func testRequestHasNoBrowserContext() throws {
        let url = try XCTUnwrap(URL(string: DiagnosticsEnvironment.dev.endpoint))
        let request = DiagnosticTransport.request(to: url, body: Data("{}".utf8))
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "AvenDiagnostics")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Language"), "*")
        for header in ["Cookie", "Authorization", "Referer", "Origin"] {
            XCTAssertNil(request.value(forHTTPHeaderField: header))
        }
    }
}
