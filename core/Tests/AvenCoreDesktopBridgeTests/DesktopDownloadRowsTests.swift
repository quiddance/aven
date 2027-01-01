import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopDownloadRowsTests: XCTestCase {
    private typealias Owner = DesktopDownloadRows
    private let window = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000001")!
    private let workspace = Workspace()
    private var profile: UUID { workspace.spaces[0].profileID }

    private func item(_ name: String, _ state: DownloadState = .running, _ index: Int = 0) -> Owner.Item {
        let record = DownloadRecord(
            id: "sensitive-\(index)", profile: profile, name: name, path: "/secret/file",
            source: "https://secret.test/path", mime: "secret/mime", state: state,
            started: Date(timeIntervalSince1970: Double(1000 - index)))
        return Owner.Item(
            record: record, generation: UUID(), fileType: "Document", windowsPercent: 25, externallyRemoved: false)
    }

    private func selection(_ items: [Owner.Item], isPrivate: Bool = false) -> Owner.Selection {
        .init(
            scope: .init(
                window: window, space: workspace.spaces[0].id, profile: profile,
                isPrivate: isPrivate, presentation: UUID()), workspace: workspace, accessRevision: 1, items: items)
    }

    private struct Frame: Decodable {
        let token: UUID
        let rows: [Row]
        struct Row: Decodable {
            let id: UUID
            let title, status: String
            let progress: Double?
            let actions: [Control]
        }
        struct Control: Decodable { let action: String }
    }

    private func show(_ owner: Owner) throws -> (Owner.Stamp, Frame) {
        let update = try XCTUnwrap(owner.refresh())
        return (update.stamp, try JSONDecoder().decode(Frame.self, from: update.bytes))
    }

    private func event(_ frame: Frame, _ action: String, _ index: Int = 0) throws -> Data {
        let id = try XCTUnwrap(frame.rows.dropFirst(index).first?.id)
        return Data("1|\(window.uuidString)|\(frame.token.uuidString)|\(id.uuidString)|\(action)".utf8)
    }

    func testOversizedMacRecentInputRevokesActionsAndClosesThePanel() throws {
        var selected = selection((0..<5).map { item("Example.txt", .running, $0) })
        let panel = DesktopRecentDownloads(host: .mac, window: window) { selected }
        let token = try XCTUnwrap(panel.send(.button(true))?.hover.pending?.token)
        let first = try XCTUnwrap(panel.send(.timer(token))?.update)
        let frame = try JSONDecoder().decode(Frame.self, from: first.bytes)
        XCTAssertEqual(frame.rows.count, 5)
        let queued = try event(frame, "pause")
        selected.items.append(item("Extra.txt", .running, 5))
        XCTAssertNil(panel.resolve(queued, from: first.stamp))
        let closed = try XCTUnwrap(panel.refresh())
        XCTAssertFalse(closed.hover.isPresented)
        XCTAssertTrue(try XCTUnwrap(closed.update).bytes.isEmpty)
        selected.items.removeLast()
        let fresh = try XCTUnwrap(panel.send(.button(true))?.hover.pending?.token)
        let reopened = try XCTUnwrap(panel.send(.timer(fresh))?.update)
        XCTAssertGreaterThan(reopened.stamp.lifetime, first.stamp.lifetime)
        XCTAssertNil(panel.resolve(queued, from: first.stamp))
        panel.retire()
        XCTAssertNil(panel.send(.button(true)))
    }

    func testSharedFixturesAndNoNativeIdentifiers() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("platforms/desktop/download-view/tests/fixtures/download-v1.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines.count, 2)
        var paused = item("Résumé.pdf", .running, 1)
        paused.record.paused = true
        paused.record.canResume = true
        paused.windowsPercent = nil
        var interrupted = item("Interrupted.zip", .interrupted, 2)
        interrupted.record.canResume = true
        var blocked = item("Blocked.zip", .interrupted, 3)
        blocked.record.blocked = true
        blocked.record.canResume = true
        let done = item("Done.txt", .complete, 4)
        let mac = [interrupted, blocked, done]
        let windows = mac + [item("Cancelled.txt", .cancelled, 5), paused, item("Example.txt")]
        for (index, line) in lines.enumerated() {
            let live = selection(index == 0 ? windows : mac)
            let owner = Owner(host: index == 0 ? .windows : .mac, window: window) { live }
            let update = try XCTUnwrap(owner.refresh())
            let string = String(decoding: update.bytes, as: UTF8.self)
            for secret in ["secret", "sensitive", profile.uuidString, live.scope.presentation.uuidString] {
                XCTAssertFalse(string.contains(secret))
            }
            let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            var actual = try XCTUnwrap(JSONSerialization.jsonObject(with: update.bytes) as? [String: Any])
            let rows = try XCTUnwrap(expected["rows"] as? [[String: Any]])
            var projected = try XCTUnwrap(actual["rows"] as? [[String: Any]])
            let decoded = try JSONDecoder().decode(Frame.self, from: update.bytes)
            XCTAssertEqual(Set(decoded.rows.map(\.id)).count, rows.count)
            guard projected.count == rows.count else { return XCTFail() }
            for i in rows.indices { projected[i]["id"] = rows[i]["id"] }
            actual["rows"] = projected
            actual["token"] = expected["token"]
            XCTAssertEqual(actual as NSDictionary, expected as NSDictionary)
        }
    }

    func testProgressRefreshAndSingleUse() throws {
        var live = selection([item("Example")])
        let owner = Owner(host: .mac, window: window) { live }
        let (first, unknown) = try show(owner)
        XCTAssertNil(unknown.rows.first?.progress)
        live.items[0].record.total = 100
        live.items[0].record.received = 25
        let (next, running) = try show(owner)
        XCTAssertEqual(unknown.rows.first?.id, running.rows.first?.id)
        XCTAssertEqual(running.rows.first?.progress, 0.25)
        let pause = try event(running, "pause")
        XCTAssertNil(owner.resolve(try event(unknown, "pause"), from: first))
        XCTAssertNil(owner.resolve(try event(unknown, "pause"), from: next))
        XCTAssertNil(owner.resolve(try event(running, "cancel"), from: next))
        XCTAssertEqual(owner.resolve(pause, from: next)?.action, .pause)
        XCTAssertNil(owner.resolve(pause, from: next))
        live.items[0].record.paused = true
        live.items[0].record.canResume = true
        let (stamp, paused) = try show(owner)
        XCTAssertEqual(owner.resolve(try event(paused, "resume"), from: stamp)?.action, .resume)
        live.items[0].record.paused = false
        let (_, resumed) = try show(owner)
        XCTAssertEqual(resumed.rows.first?.actions.map(\.action), ["pause"])
        XCTAssertEqual(running.rows.first?.id, resumed.rows.first?.id)
    }

    func testFreshCapabilitiesAndIdentity() throws {
        var live = selection([item("Example")])
        let owner = Owner(host: .windows, window: window) { live }
        for change in 0..<6 {
            live = selection([item("Example")])
            let (stamp, frame) = try show(owner)
            switch change {
            case 0: live.items[0].record.paused = true
            case 1: live.items[0].record.blocked = true
            case 2: live.items[0] = item("Example")
            case 3: live.accessRevision += 1
            case 4: live.items[0].record.profile = UUID()
            default: live.items[0].record.state = .complete
            }
            XCTAssertNil(owner.resolve(try event(frame, "pause"), from: stamp))
        }
        live = selection([item("Example")])
        let (stamp, frame) = try show(owner)
        XCTAssertEqual(owner.resolve(try event(frame, "cancel"), from: stamp)?.action, .cancel)
        owner.retire()
        XCTAssertNil(owner.refresh())
    }

    func testWindowsLimitOrderAndUnknown() throws {
        var live = selection((0..<13).reversed().map { item("Item \($0)", .running, $0) })
        live.items[12].windowsPercent = -1
        let owner = Owner(host: .windows, window: window) { live }
        let (_, frame) = try show(owner)
        XCTAssertEqual(frame.rows.count, 12)
        XCTAssertEqual(frame.rows.first?.status, "Downloading · 13 transfers · Size unknown")
        XCTAssertEqual(frame.rows.first?.title, "Item 0")
        live.items[12].record.paused = true
        let (_, paused) = try show(owner)
        XCTAssertEqual(paused.rows.first?.actions.map(\.action), ["cancel"])
    }

    func testDenialAndReentrantRead() throws {
        var live = selection([])
        weak var weakOwner: Owner?
        let owner = Owner(host: .mac, window: window) {
            XCTAssertNil(weakOwner?.refresh())
            return live
        }
        weakOwner = owner
        let (first, empty) = try show(owner)
        XCTAssertTrue(empty.rows.isEmpty)
        live = selection([item("secret")], isPrivate: true)
        XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
        live = selection([item("/path")])
        XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
        live = selection([item("A"), item("A")])
        XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
        live = selection([])
        let (last, _) = try show(owner)
        XCTAssertGreaterThan(last.lifetime, first.lifetime)
    }

    func testMacPausedCapabilityAtPublicationAndDelivery() throws {
        var live = selection([item("Test")])
        live.items[0].record.paused = true
        let owner = Owner(host: .mac, window: window) { live }
        for (before, after) in [(false, false), (true, false), (false, true), (true, true)] {
            live.items[0].record.canResume = before
            let (stamp, frame) = try show(owner)
            XCTAssertEqual(frame.rows.first?.actions.map(\.action), ["resume"])
            live.items[0].record.canResume = after
            let result = owner.resolve(try event(frame, "resume"), from: stamp)
            XCTAssertEqual(result?.action, before && after ? .resume : nil)
        }
    }

    func testUnsafeTitlesDetailsAndOversizeFramesClear() throws {
        var live = selection([])
        let owner = Owner(host: .mac, window: window) { live }
        for text in [
            "/tmp/test", "C:secret", #"C:\folder\file"#, #"\\server\share"#,
            "https://secret.test", "bad\u{0}", "  ", String(repeating: "x", count: 1_048_576),
        ] {
            live.items = [item(text)]
            XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
            live.items = [item("Document", .complete)]
            live.items[0].fileType = text
            XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
        }
    }

    func testMacReorderRemovalAndReplacement() throws {
        let a = item("Same", .running, 1)
        let b = item("Same", .running, 2)
        var live = selection([a, b])
        let owner = Owner(host: .mac, window: window) { live }
        let (_, first) = try show(owner)
        live.items.reverse()
        let (_, reversed) = try show(owner)
        XCTAssertEqual(first.rows.map(\.id), reversed.rows.reversed().map(\.id))
        live.items = [b]
        _ = try show(owner)
        live.items = [a, b]
        let (_, restored) = try show(owner)
        XCTAssertNotEqual(first.rows.first?.id, restored.rows.first?.id)
        XCTAssertEqual(first.rows.last?.id, restored.rows.last?.id)
    }
}
