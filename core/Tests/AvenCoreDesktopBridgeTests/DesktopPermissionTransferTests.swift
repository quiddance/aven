import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPermissionTransferTests: XCTestCase {
    private typealias Transfer = DesktopPermissionTransfer
    private let window = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000001")!

    private func sample(in other: UUID? = nil) -> Transfer.Sample {
        let page = DesktopPageNavigation.Identity(
            window: other ?? window, tab: UUID(), profile: UUID(), page: UUID(), document: UUID(), epoch: UUID())
        return .init(
            request: .init(
                scope: .init(page: page, generation: UUID()), quiet: false, allowsOnce: true,
                eligible: true, visible: true, canDecide: true),
            labels: .init(
                origin: "https://request.test", embedding: "Embedded in https://frame.test",
                message: "Use your camera?", allow: "Allow", block: "Don’t Allow", once: "Allow This Time"))
    }

    private func event(_ update: Transfer.Update, _ action: String) throws -> Data {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: update.bytes) as? [String: Any])
        let token = try XCTUnwrap(object["token"] as? String)
        return Data("1|\(window.uuidString)|\(token)|\(action)".utf8)
    }

    func testSharedFramesAndLifetime() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, 4)
        var live = sample()
        let transfer = Transfer(window: window) { live }
        for (index, line) in lines.enumerated() {
            if index >= 2 {
                live = sample()
                live.labels.embedding = nil
                live.labels.once = nil
                live.request.allowsOnce = false
                if index == 3 {
                    live.labels.message = "Use your camera?\nUse your microphone?"
                    live.labels.embedding = "Embedded in https://frame.test\nPermission applies to https://frame.test"
                }
            }
            live.request.canDecide = index != 0
            let update = try XCTUnwrap(transfer.refresh())
            XCTAssertEqual(update.stamp.revision, UInt64(index + 1))
            XCTAssertEqual(update.stamp.lifetime, UInt64(max(1, index)))
            var actual = try XCTUnwrap(JSONSerialization.jsonObject(with: update.bytes) as? [String: Any])
            let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? NSDictionary)
            _ = try XCTUnwrap(UUID(uuidString: try XCTUnwrap(actual["token"] as? String)))
            actual["token"] = expected["token"]
            XCTAssertEqual(actual as NSDictionary, expected)
            let bytes = try event(update, index >= 2 ? "block" : "allow-once")
            let result = transfer.receive(bytes, stamp: update.stamp) { live.request.visible = false }
            if index == 0 {
                XCTAssertNil(result)
            } else {
                XCTAssertEqual(result?.decision, index >= 2 ? .block : .allowOnce)
            }
            XCTAssertNil(transfer.receive(bytes, stamp: update.stamp) { XCTFail() })
        }
    }

    func testStaleScopeAndHostOnlyDismiss() throws {
        var live = sample()
        let transfer = Transfer(window: window) { live }
        let first = try XCTUnwrap(transfer.refresh())
        let latest = try XCTUnwrap(transfer.refresh())
        let stale = try event(first, "allow")
        let current = try event(latest, "allow")
        for input in [stale, Data(), try event(latest, "dismiss"), current + Data([0])] {
            XCTAssertNil(transfer.receive(input, stamp: latest.stamp) { XCTFail() })
        }
        for stamp in [
            first.stamp, .init(transfer: latest.stamp.transfer, revision: latest.stamp.revision, lifetime: 99),
        ] {
            XCTAssertNil(transfer.receive(current, stamp: stamp) { XCTFail() })
        }
        XCTAssertEqual(transfer.dismiss(latest.stamp) { live.request.visible = false }?.decision, .dismiss)
        XCTAssertTrue(try XCTUnwrap(transfer.refresh()).bytes.isEmpty)
    }

    func testQuietClearAndRetirement() throws {
        var live = sample()
        live.request.quiet = true
        live.request.visible = false
        let transfer = Transfer(window: window) { live }
        let quiet = try XCTUnwrap(transfer.refresh())
        XCTAssertGreaterThan(quiet.stamp.lifetime, 0)
        XCTAssertFalse(quiet.present)
        XCTAssertTrue(quiet.bytes.isEmpty)
        XCTAssertTrue(transfer.open(quiet.stamp))
        let requested = try XCTUnwrap(transfer.refresh())
        XCTAssertTrue(requested.present)
        XCTAssertTrue(requested.bytes.isEmpty)
        live.request.visible = true
        let shown = try XCTUnwrap(transfer.refresh())
        live.request.eligible = false
        XCTAssertTrue(try XCTUnwrap(transfer.refresh()).bytes.isEmpty)
        live.request.eligible = true
        let again = try XCTUnwrap(transfer.refresh())
        XCTAssertNotEqual(shown.stamp.lifetime, again.stamp.lifetime)
        let data = try event(again, "allow")
        XCTAssertNil(
            transfer.receive(data, stamp: again.stamp) {
                live.request.visible = false
                transfer.retire()
            })
        XCTAssertNil(transfer.refresh())
    }

    func testInvalidDisplayAndChangedMessage() throws {
        var live = sample()
        let transfer = Transfer(window: window) { live }
        live.labels.once = nil
        XCTAssertTrue(try XCTUnwrap(transfer.refresh()).bytes.isEmpty)
        live.labels.once = String(repeating: "a", count: 1_048_576)
        XCTAssertTrue(try XCTUnwrap(transfer.refresh()).bytes.isEmpty)
        live.labels.once = "\0"
        XCTAssertTrue(try XCTUnwrap(transfer.refresh()).bytes.isEmpty)
        live = sample()
        let shown = try XCTUnwrap(transfer.refresh())
        live.labels.origin = "https://replacement.test"
        XCTAssertNil(transfer.receive(try event(shown, "allow"), stamp: shown.stamp) { XCTFail() })
    }

    func testWrongWindowAndRejectedClose() throws {
        var live = sample()
        let transfer = Transfer(window: window) { live }
        let first = try XCTUnwrap(transfer.refresh())
        let bytes = try event(first, "allow")
        let foreign = String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: window.uuidString, with: UUID().uuidString)
        XCTAssertNil(transfer.receive(Data(foreign.utf8), stamp: first.stamp) { XCTFail() })
        XCTAssertNil(transfer.receive(bytes, stamp: first.stamp) {})
        let next = try XCTUnwrap(transfer.refresh())
        XCTAssertEqual(next.stamp.lifetime, first.stamp.lifetime)
        let target = transfer.receive(try event(next, "allow"), stamp: next.stamp) { live.request.visible = false }
        XCTAssertEqual(target?.decision, .allow)
    }

    func testOpenAndDismissRequireOriginatingTransfer() throws {
        for other in [window, UUID()] {
            var live = sample(in: other)
            live.request.quiet = true
            live.request.visible = false
            var earlier = sample()
            earlier.request.visible = false
            let source = Transfer(window: window) { earlier }
            let destination = Transfer(window: other) { live }
            let sourceStamp = try XCTUnwrap(source.refresh()).stamp
            let local = try XCTUnwrap(destination.refresh()).stamp
            XCTAssertEqual(local.revision, sourceStamp.revision)
            XCTAssertEqual(local.lifetime, sourceStamp.lifetime)
            XCTAssertFalse(destination.open(sourceStamp))
            XCTAssertTrue(destination.open(local))
            live.request.visible = true
            let visible = try XCTUnwrap(destination.refresh())
            earlier.request.visible = true
            let remote = try XCTUnwrap(source.refresh())
            XCTAssertEqual(visible.stamp.lifetime, remote.stamp.lifetime)
            XCTAssertEqual(visible.stamp.revision, remote.stamp.revision)
            XCTAssertNil(destination.dismiss(remote.stamp) { XCTFail() })
            XCTAssertEqual(destination.dismiss(visible.stamp) { live.request.visible = false }?.decision, .dismiss)
        }
    }

    func testLateReplyCannotConsumeNewRevision() throws {
        var live = sample()
        let transfer = Transfer(window: window) { live }
        let old = try XCTUnwrap(transfer.refresh())
        let late = try event(old, "allow")
        let next = try XCTUnwrap(transfer.refresh())
        XCTAssertEqual(old.stamp.lifetime, next.stamp.lifetime)
        XCTAssertNil(transfer.receive(late, stamp: old.stamp) { XCTFail() })
        XCTAssertNil(transfer.receive(late, stamp: next.stamp) { XCTFail() })
        let result = transfer.receive(try event(next, "allow"), stamp: next.stamp) { live.request.visible = false }
        XCTAssertEqual(result?.decision, .allow)
    }

    func testDismissWhileNativeDelayExpires() throws {
        for before in [false, true] {
            var live = sample()
            live.request.canDecide = false
            let transfer = Transfer(window: window) { live }
            let early = try XCTUnwrap(transfer.refresh())
            live.request.canDecide = before
            let result = transfer.dismiss(early.stamp) {
                live.request.canDecide = true
                live.request.visible = false
            }
            XCTAssertEqual(result?.decision, .dismiss)
        }
    }

    func testControlCharacters() {
        var labels = sample().labels
        labels.origin += "\n"
        XCTAssertFalse(labels.valid)
        labels = sample().labels
        labels.allow += "\n"
        XCTAssertFalse(labels.valid)
        labels = sample().labels
        labels.embedding = "x\ry"
        XCTAssertFalse(labels.valid)
        labels = sample().labels
        labels.message += "\t"
        XCTAssertFalse(labels.valid)
    }
}
