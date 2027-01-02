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
        let empty: String?
        let rows: [Row]
        struct Row: Decodable {
            let id: UUID
            let title, status: String
            let progress: Double?
            let openName: String?
            let age, site, day: String?
            let actions: [Control]
            let menu: [Choice]?
        }
        struct Choice: Decodable { let action, label: String; let enabled: Bool }
        struct Control: Decodable { let action, label, name: String }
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

extension DesktopDownloadRowsTests {
    private func completed(_ host: Owner.Host) -> Owner.Item {
        var value = item("Example.txt", .complete)
        value.record.path = host == .windows ? #"C:\secret\café"# : "/secret/café"
        value.record.fileIdentity = "private-identity"
        value.capabilities = .init(filePresent: true, verifiedPreview: true, copyFile: true, windowsMask: 0xE3)
        return value
    }

    func testRegularMenusUseOnlyPublicLabelsAndDistinctProposals() throws {
        for host in [Owner.Host.mac, .windows] {
            let selected = selection([completed(host)])
            let legacy = Owner(host: host, window: window) { selected }
            XCTAssertNil(try show(legacy).1.rows.first?.menu)
            let owner = Owner(host: host, window: window, menus: true) { selected }
            let update = try XCTUnwrap(owner.refresh())
            let frame = try JSONDecoder().decode(Frame.self, from: update.bytes)
            let encoded = String(decoding: update.bytes, as: UTF8.self)
            for forbidden in [
                "secret", "private-identity", "sensitive", profile.uuidString, selected.items[0].generation.uuidString,
            ] {
                XCTAssertFalse(encoded.contains(forbidden))
            }
            let menu = try XCTUnwrap(frame.rows.first?.menu)
            XCTAssertEqual(
                menu.map(\.label),
                host == .mac
                    ? [
                        "Open Document", "Copy Document", "Preview", "Show in Finder", "Copy Download Link",
                        "Hide from Aven",
                    ]
                    : ["Open", "Copy File", "Show in File Explorer", "Copy Download Link", "Hide from Aven"])
            XCTAssertTrue(menu.allSatisfy(\.enabled))
            XCTAssertNil(owner.resolve(try event(frame, "copyFile"), from: update.stamp))
            let click = try event(frame, "menu.copyFile")
            XCTAssertEqual(
                owner.resolve(click, from: update.stamp),
                .init(
                    scope: selected.scope, record: selected.items[0].record.id,
                    generation: selected.items[0].generation,
                    action: .copyFile, menu: true))
            XCTAssertNil(owner.resolve(click, from: update.stamp))
        }
    }

    func testMenuRevalidatesExactEvidenceAndConsumesChangedGrants() throws {
        for host in [Owner.Host.mac, .windows] {
            var selected = selection([completed(host)])
            let owner = Owner(host: host, window: window, menus: true) { selected }
            let changes: [(inout Owner.Selection) -> Void] = [
                { $0.accessRevision += 1 },
                { selection in
                    let scope = selection.scope
                    selection.scope = .init(
                        window: scope.window, space: scope.space, profile: scope.profile,
                        isPrivate: true, presentation: scope.presentation)
                },
                { $0.items[0].record.profile = UUID() },
                { $0.items[0].record.path = "/secret/cafe\u{301}" },
                { $0.items[0].record.source += "changed" },
                { $0.items[0].record.fileIdentity = "replacement" },
                { $0.items[0].capabilities?.copyFile = false },
                { $0.items[0].externallyRemoved = true },
                { $0.items[0] = self.completed(host) },
            ]
            for change in changes {
                let original = selected
                let (stamp, frame) = try show(owner)
                let click = try event(frame, "menu.copyFile")
                change(&selected)
                XCTAssertNil(owner.resolve(click, from: stamp))
                selected = original
                XCTAssertNil(owner.resolve(click, from: stamp))
            }
        }
    }

    func testRegularMenuBudgetRejectsOverflowWithoutChangingLegacyRows() throws {
        for host in [Owner.Host.mac, .windows] {
            var selected = selection(
                (0..<17).map { index in
                    var row = completed(host)
                    row.record.id = "private-\(index)"
                    return row
                })
            let owner = Owner(host: host, window: window, menus: true) { selected }
            XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
            let legacy = Owner(host: host, window: window) { selected }
            XCTAssertEqual(try show(legacy).1.rows.count, host == .windows ? 12 : 17)
            selected.items.removeLast()
            XCTAssertEqual(try show(owner).1.rows.count, 16)
        }
    }

    func testFileActionsRequireNativeAbsolutePathOnPresentationAndDispatch() throws {
        for host in [Owner.Host.mac, .windows] {
            let valid = completed(host)
            var selected = selection([valid])
            let owner = Owner(host: host, window: window, menus: true) { selected }
            let prefix = host == .mac ? "/secret/" : #"C:\secret\"#
            let paths = [
                "relative", prefix + "./file", prefix + "../file", prefix + "f\0ile",
                completed(host == .mac ? .windows : .mac).record.path,
            ]
            for path in paths {
                selected.items = [valid]
                let (stamp, frame) = try show(owner)
                selected.items[0].record.path = path
                XCTAssertNil(owner.resolve(try event(frame, "menu.open"), from: stamp))
                let (invalidStamp, invalid) = try show(owner)
                let menu = try XCTUnwrap(invalid.rows.first?.menu)
                for verb in ["open", "copyFile", "preview", "reveal"] {
                    XCTAssertFalse(menu.contains { $0.action == verb && $0.enabled })
                    XCTAssertNil(owner.resolve(try event(invalid, "menu." + verb), from: invalidStamp))
                }
            }
        }
    }

    func testWindowsDirectPlaybackRequiresCurrentMenuAuthority() throws {
        var selected = selection([item("Example.txt")])
        let owner = Owner(host: .windows, window: window, menus: true) { selected }
        let legacy = Owner(host: .windows, window: window) { selected }
        XCTAssertEqual(try show(owner).1.rows.first?.actions.count, 0)
        let grants: [(Owner.Action, UInt32)] = [(.pause, 4 | 16), (.resume, 8 | 16)]
        for (action, mask) in grants {
            selected.items[0].record.paused = action == .resume
            selected.items[0].record.canResume = action == .resume
            selected.items[0].capabilities = .init(
                filePresent: false, verifiedPreview: false, copyFile: false, windowsMask: mask)
            let (stamp, frame) = try show(owner)
            XCTAssertEqual(frame.rows.first?.actions.map(\.action), [action.rawValue])
            XCTAssertNil(owner.resolve(try event(frame, "cancel"), from: stamp))
            let click = try event(frame, action.rawValue)
            let result = owner.resolve(click, from: stamp)
            XCTAssertEqual(result?.action, action)
            XCTAssertEqual(result?.menu, false)
            XCTAssertNil(owner.resolve(click, from: stamp))

            let (next, refreshed) = try show(owner)
            let pending = try event(refreshed, action.rawValue)
            selected.items[0].capabilities?.windowsMask = 0
            XCTAssertNil(owner.resolve(pending, from: next))
            let (oldStamp, oldFrame) = try show(legacy)
            XCTAssertEqual(legacy.resolve(try event(oldFrame, action.rawValue), from: oldStamp)?.action, action)
            selected.items[0].capabilities?.windowsMask = mask
            XCTAssertNil(owner.resolve(pending, from: next))

            let (last, row) = try show(owner)
            selected.items[0].capabilities = nil
            XCTAssertNil(owner.resolve(try event(row, action.rawValue), from: last))
        }
    }

    func testWindowsLibraryCancelIsMenuOnlyAndCompactKeepsPlayback() throws {
        var running = item("Example.txt")
        running.capabilities = .init(filePresent: false, verifiedPreview: false, copyFile: false, windowsMask: 16)
        let selected = selection([running])
        let owner = Owner(host: .windows, window: window, menus: true) { selected }
        let (stamp, frame) = try show(owner)
        XCTAssertTrue(try XCTUnwrap(frame.rows.first).actions.isEmpty)
        XCTAssertNil(owner.resolve(try event(frame, "cancel"), from: stamp))
        XCTAssertEqual(owner.resolve(try event(frame, "menu.cancel"), from: stamp)?.action, .cancel)
        let recent = DesktopRecentDownloads(host: .windows, window: window) { selected }
        let token = try XCTUnwrap(recent.send(.button(true))?.hover.pending?.token)
        let update = try XCTUnwrap(recent.send(.timer(token))?.update)
        let compact = try JSONDecoder().decode(Frame.self, from: update.bytes)
        XCTAssertNil(compact.rows.first?.menu)
        XCTAssertEqual(compact.rows.first?.actions.map(\.action), ["pause", "cancel"])
        XCTAssertEqual(recent.resolve(try event(compact, "cancel"), from: update.stamp)?.action, .cancel)
    }

    func testDirectRevealIsExclusiveToWindowsLibraryAndVerifiedMacRecent() throws {
        for host in [Owner.Host.mac, .windows] {
            let selected = selection([completed(host)])
            let legacy = Owner(host: host, window: window) { selected }
            XCTAssertEqual(try show(legacy).1.rows.first?.actions.count, 0)
            let library = Owner(host: host, window: window, menus: true) { selected }
            let (stamp, frame) = try show(library)
            let bare = try event(frame, "reveal")
            let menu = try event(frame, "menu.reveal")
            if host == .windows {
                let control = try XCTUnwrap(frame.rows.first?.actions.first)
                XCTAssertEqual(control.name, "Show Example.txt in File Explorer")
                XCTAssertEqual(control.label, "Show in File Explorer")
                XCTAssertEqual(library.resolve(bare, from: stamp)?.action, .reveal)
                XCTAssertNil(library.resolve(menu, from: stamp))
            } else {
                XCTAssertNil(library.resolve(bare, from: stamp))
            }
            let (next, shown) = try show(library)
            XCTAssertEqual(library.resolve(try event(shown, "menu.reveal"), from: next)?.action, .reveal)
            XCTAssertNil(library.resolve(try event(shown, "reveal"), from: next))
            let recent = DesktopRecentDownloads(host: host, window: window) { selected }
            let token = try XCTUnwrap(recent.send(.button(true))?.hover.pending?.token)
            let update = try XCTUnwrap(recent.send(.timer(token))?.update)
            let row = try JSONDecoder().decode(Frame.self, from: update.bytes)
            XCTAssertNil(row.rows.first?.menu)
            if host == .mac {
                let control = try XCTUnwrap(row.rows.first?.actions.first)
                XCTAssertEqual(control.label, "Show in Finder")
                XCTAssertEqual(control.name, "Show Example.txt in Finder")
                XCTAssertNil(recent.resolve(try event(row, "menu.reveal"), from: update.stamp))
                let click = try event(row, "reveal")
                XCTAssertEqual(recent.resolve(click, from: update.stamp)?.action, .reveal)
                XCTAssertNil(recent.resolve(click, from: update.stamp))
            } else {
                XCTAssertEqual(row.rows.first?.actions.count, 0)
                XCTAssertNil(recent.resolve(try event(row, "reveal"), from: update.stamp))
            }
        }
    }

    func testDirectRevealRequiresOriginalFileGrantAndPresentation() throws {
        for host in [Owner.Host.mac, .windows] {
            let original = selection([completed(host)])
            var selected = original
            let library = Owner(host: host, window: window, menus: true) { selected }
            let recent = DesktopRecentDownloads(host: host, window: window) { selected }
            func present() throws -> Owner.Update {
                if host == .windows { return try XCTUnwrap(library.refresh()) }
                let token = try XCTUnwrap(recent.send(.button(true))?.hover.pending?.token)
                return try XCTUnwrap(recent.send(.timer(token))?.update)
            }
            func resolve(_ bytes: Data, stamp: Owner.Stamp) -> Owner.Target? {
                host == .mac ? recent.resolve(bytes, from: stamp) : library.resolve(bytes, from: stamp)
            }
            let changes: [(inout Owner.Selection) -> Void] = [
                { $0.items[0].record.fileIdentity = "different" },
                { $0.items[0].record.path += "-changed" },
                { $0.items[0].capabilities = nil },
                { $0.items[0].externallyRemoved = true },
                { $0.items[0] = self.completed(host) },
                { $0.accessRevision += 1 },
                { $0.items[0].capabilities?.windowsMask = 0 },
                { $0.items[0].capabilities?.verifiedPreview = false },
            ]
            for change in changes {
                let update = try present()
                let frame = try JSONDecoder().decode(Frame.self, from: update.bytes)
                XCTAssertEqual(frame.rows.first?.actions.map(\.action), ["reveal"])
                let click = try event(frame, "reveal")
                change(&selected)
                XCTAssertNil(resolve(click, stamp: update.stamp))
                selected = original
                XCTAssertNil(resolve(click, stamp: update.stamp))
                let fresh = try XCTUnwrap(host == .mac ? recent.refresh()?.update : library.refresh())
                let queued = try event(JSONDecoder().decode(Frame.self, from: fresh.bytes), "reveal")
                if host == .mac { _ = recent.send(.reset) } else { _ = library.refresh(presenting: false) }
                XCTAssertNil(resolve(queued, stamp: fresh.stamp))
            }
        }
    }

    func testExternalRenameRequiresFreshRevealTokenEvenForSameFile() throws {
        for host in [Owner.Host.mac, .windows] {
            var selected = selection([completed(host)])
            let library = Owner(host: host, window: window, menus: true) { selected }
            let recent = DesktopRecentDownloads(host: host, window: window) { selected }
            func resolve(_ click: Data, _ stamp: Owner.Stamp) -> Owner.Target? {
                host == .mac ? recent.resolve(click, from: stamp) : library.resolve(click, from: stamp)
            }
            let first: Owner.Update
            if host == .mac {
                let token = try XCTUnwrap(recent.send(.button(true))?.hover.pending?.token)
                first = try XCTUnwrap(recent.send(.timer(token))?.update)
            } else {
                first = try XCTUnwrap(library.refresh())
            }
            let frame = try JSONDecoder().decode(Frame.self, from: first.bytes)
            let stale = try event(frame, "reveal")
            selected.items[0].record.name = "Renamed.txt"
            selected.items[0].record.path = host == .mac ? "/secret/Renamed.txt" : #"C:\secret\Renamed.txt"#
            XCTAssertNil(resolve(stale, first.stamp))
            let next = try XCTUnwrap(host == .mac ? recent.refresh()?.update : library.refresh())
            let refreshed = try JSONDecoder().decode(Frame.self, from: next.bytes)
            XCTAssertEqual(next.stamp.lifetime, first.stamp.lifetime)
            XCTAssertEqual(refreshed.rows.first?.id, frame.rows.first?.id)
            XCTAssertNotEqual(refreshed.token, frame.token)
            XCTAssertEqual(refreshed.rows.first?.title, "Renamed.txt")
            XCTAssertEqual(
                refreshed.rows.first?.actions.first?.name,
                host == .mac ? "Show Renamed.txt in Finder" : "Show Renamed.txt in File Explorer")
            XCTAssertNil(resolve(stale, next.stamp))
            let current = try event(refreshed, "reveal")
            XCTAssertNil(resolve(current, first.stamp))
            XCTAssertEqual(resolve(current, next.stamp)?.action, .reveal)
            XCTAssertNil(resolve(current, next.stamp))
        }
    }

    func testUnverifiedCompactFileHasNoReveal() throws {
        var selected = selection([completed(.mac)])
        selected.items[0].capabilities?.verifiedPreview = false
        let recent = DesktopRecentDownloads(host: .mac, window: window) { selected }
        let token = try XCTUnwrap(recent.send(.button(true))?.hover.pending?.token)
        let first = try XCTUnwrap(recent.send(.timer(token))?.update)
        let row = try JSONDecoder().decode(Frame.self, from: first.bytes)
        XCTAssertTrue(try XCTUnwrap(row.rows.first).actions.isEmpty)
        selected.items[0].capabilities = nil
        let update = try XCTUnwrap(recent.refresh()?.update)
        let refreshed = try JSONDecoder().decode(Frame.self, from: update.bytes)
        XCTAssertTrue(try XCTUnwrap(refreshed.rows.first).actions.isEmpty)
        XCTAssertNil(recent.resolve(try event(refreshed, "reveal"), from: update.stamp))
    }

    func testMenusFollowPlatformAvailabilityAndKeepPlaybackSeparate() throws {
        var row = completed(.mac)
        row.capabilities?.filePresent = false
        row.record.id = "capture:example"
        var selected = selection([row])
        let mac = Owner(host: .mac, window: window, menus: true) { selected }
        let windows = Owner(host: .windows, window: window, menus: true) { selected }
        let (stamp, frame) = try show(mac)
        let menu = try XCTUnwrap(frame.rows.first?.menu)
        XCTAssertEqual(menu.map(\.action), ["open", "copyFile", "preview", "reveal", "remove"])
        XCTAssertEqual(menu.map(\.enabled), [false, false, false, false, true])
        XCTAssertNil(mac.resolve(try event(frame, "menu.open"), from: stamp))
        XCTAssertEqual(try show(windows).1.rows.first?.menu?.map(\.action), ["remove"])
        var running = item("Example.txt")
        running.capabilities = .init(filePresent: false, verifiedPreview: false, copyFile: false, windowsMask: 4)
        selected.items = [running]
        for owner in [mac, windows] {
            let (token, current) = try show(owner)
            let options = try XCTUnwrap(current.rows.first?.menu)
            XCTAssertEqual(
                options.map(\.action), owner === mac ? ["pause", "cancel", "copyLink", "remove"] : ["pause"])
            if owner === mac { XCTAssertEqual(options.last?.enabled, false) }
            let click = try event(current, "menu.pause")
            let result = owner.resolve(click, from: token)
            XCTAssertEqual(result?.action, .pause)
            XCTAssertEqual(result?.menu, true)
            XCTAssertNil(owner.resolve(try event(current, "pause"), from: token))
        }
    }
}

extension DesktopDownloadRowsTests {
    func testRecentOpenRequiresIndependentPermissionAndSharesRevealConsumption() throws {
        for host in [Owner.Host.mac, .windows] {
            var selected = selection([completed(host)])
            let panel = DesktopRecentDownloads(host: host, window: window) { selected }
            let token = try XCTUnwrap(panel.send(.button(true))?.hover.pending?.token)
            let initial = try XCTUnwrap(panel.send(.timer(token))?.update)
            let original = try JSONDecoder().decode(Frame.self, from: initial.bytes)
            XCTAssertNil(original.rows.first?.openName)
            XCTAssertNil(panel.resolve(try event(original, "open"), from: initial.stamp))
            selected.items[0].capabilities?.windowsMask = 0
            selected.items[0].capabilities?.recentOpen = true
            let fresh = try XCTUnwrap(panel.refresh()?.update)
            let frame = try JSONDecoder().decode(Frame.self, from: fresh.bytes)
            XCTAssertEqual(frame.rows.first?.openName, host == .mac ? "Example.txt, Document" : "Open Example.txt")
            XCTAssertNil(frame.rows.first?.menu)
            XCTAssertEqual(frame.rows.first?.actions.map(\.action), host == .mac ? ["reveal"] : [])
            let click = try event(frame, "open")
            XCTAssertNil(panel.resolve(try event(frame, "menu.open"), from: fresh.stamp))
            XCTAssertNil(panel.resolve(click, from: initial.stamp))
            XCTAssertEqual(
                panel.resolve(click, from: fresh.stamp),
                .init(
                    scope: selected.scope,
                    record: selected.items[0].record.id, generation: selected.items[0].generation, action: .open))
            XCTAssertNil(panel.resolve(click, from: fresh.stamp))
            XCTAssertNil(panel.resolve(try event(frame, "reveal"), from: fresh.stamp))
            if host == .mac {
                let update = try XCTUnwrap(panel.refresh()?.update)
                let row = try JSONDecoder().decode(Frame.self, from: update.bytes)
                XCTAssertEqual(panel.resolve(try event(row, "reveal"), from: update.stamp)?.action, .reveal)
                XCTAssertNil(panel.resolve(try event(row, "open"), from: update.stamp))
            }
            let pending = try XCTUnwrap(panel.refresh()?.update)
            let queued = try event(JSONDecoder().decode(Frame.self, from: pending.bytes), "open")
            _ = panel.send(.reset)
            let next = try XCTUnwrap(panel.send(.button(true))?.hover.pending?.token)
            let reopened = try XCTUnwrap(panel.send(.timer(next))?.update)
            XCTAssertGreaterThan(reopened.stamp.lifetime, pending.stamp.lifetime)
            XCTAssertNil(panel.resolve(queued, from: pending.stamp))
            XCTAssertNil(panel.resolve(queued, from: reopened.stamp))
        }
    }

    func testOpenCannotBypassLibraryOrFileEligibility() throws {
        for host in [Owner.Host.mac, .windows] {
            var file = completed(host)
            file.capabilities?.recentOpen = true
            var selected = selection([file])
            for menus in [false, true] {
                let owner = Owner(host: host, window: window, menus: menus) { selected }
                let (stamp, frame) = try show(owner)
                XCTAssertNil(frame.rows.first?.openName)
                XCTAssertNil(owner.resolve(try event(frame, "open"), from: stamp))
                if menus { XCTAssertEqual(owner.resolve(try event(frame, "menu.open"), from: stamp)?.menu, true) }
            }
            let recent = Owner(host: host, window: window, recent: true) { selected }
            let changes: [(inout Owner.Item) -> Void] = [
                { $0.capabilities?.recentOpen = false }, { $0.capabilities?.filePresent = false },
                { $0.record.fileIdentity = nil }, { $0.record.state = .running },
                { $0.record.blocked = true }, { $0.externallyRemoved = true }, { $0.record.path = "relative" },
            ]
            for change in changes {
                selected.items = [file]
                let (stamp, frame) = try show(recent)
                let click = try event(frame, "open")
                change(&selected.items[0])
                XCTAssertNil(recent.resolve(click, from: stamp))
                XCTAssertNil(try show(recent).1.rows.first?.openName)
            }
        }
    }

    func testRecentOpenRejectsChangedSourceFileAccessAndPresentation() throws {
        for host in [Owner.Host.mac, .windows] {
            var file = completed(host)
            file.capabilities?.recentOpen = true
            let original = selection([file])
            var selected = original
            let recent = Owner(host: host, window: window, recent: true) { selected }
            let changes: [(inout Owner.Selection) -> Void] = [
                { $0.items[0].record.path = file.record.path.decomposedStringWithCanonicalMapping },
                { $0.items[0].record.fileIdentity = "replacement" },
                { $0.items[0].record.source += "changed" },
                { $0.items[0].record.name = "Renamed.txt" },
                {
                    $0.items[0] = self.completed(host); $0.items[0].capabilities?.recentOpen = true
                },
                { $0.items.removeAll() }, { $0.accessRevision += 1 }, { $0.scope = self.selection([]).scope },
            ]
            for change in changes {
                let (stamp, frame) = try show(recent)
                let click = try event(frame, "open")
                change(&selected)
                XCTAssertNil(recent.resolve(click, from: stamp))
                selected = original
                XCTAssertNil(recent.resolve(click, from: stamp))
            }
        }
    }
}

extension DesktopDownloadRowsTests {
    func testCompactAgeUsesSharedFormatterWithoutChangingOpenOrLibraryStatus() throws {
        for host in [Owner.Host.mac, .windows] {
            var file = completed(host)
            file.capabilities?.recentOpen = true
            file.record.source = "https://example.test/private?query=confidential#fragment"
            file.recentDetail = .init(now: Date(timeIntervalSince1970: 1059), approvedSite: "example.test")
            var selected = selection([file])
            let recent = Owner(host: host, window: window, recent: true) { selected }
            let library = Owner(host: host, window: window, menus: true) { selected }
            let regular = try XCTUnwrap(show(library).1.rows.first)
            XCTAssertNil(regular.age)
            XCTAssertNil(regular.site)
            let update = try XCTUnwrap(recent.refresh())
            let data = String(decoding: update.bytes, as: UTF8.self)
            for secret in ["secret", "private", "https", "query", "confidential", "fragment", "sensitive"] {
                XCTAssertFalse(data.contains(secret))
            }
            let frame = try JSONDecoder().decode(Frame.self, from: update.bytes)
            let row = try XCTUnwrap(frame.rows.first)
            XCTAssertEqual(row.age, "Just now")
            XCTAssertEqual(row.site, "example.test")
            XCTAssertEqual(row.status, regular.status)
            XCTAssertEqual(row.openName, host == .mac ? "Example.txt, Document" : "Open Example.txt")
            let later = Date(timeIntervalSince1970: 1060)
            selected.items[0].recentDetail = .init(now: later)
            let (stamp, changed) = try show(recent)
            let refreshed = try XCTUnwrap(changed.rows.first)
            XCTAssertEqual(refreshed.age, DownloadPresentation.age(started: file.record.started, now: later))
            XCTAssertNil(refreshed.site)
            XCTAssertEqual(refreshed.id, row.id)
            XCTAssertEqual(refreshed.openName, row.openName)
            XCTAssertNil(recent.resolve(try event(frame, "open"), from: stamp))
            XCTAssertEqual(recent.resolve(try event(changed, "open"), from: stamp)?.action, .open)
        }
    }

    func testRecentAgeRequiresBoundedSampleAndAvailableCompletedFile() throws {
        for host in [Owner.Host.mac, .windows] {
            var file = completed(host)
            file.recentDetail = .init(now: Date(timeIntervalSince1970: 1059), approvedSite: "secret.test")
            var selected = selection([file])
            let recent = Owner(host: host, window: window, recent: true) { selected }
            let initial = try XCTUnwrap(show(recent).1.rows.first)
            XCTAssertEqual(initial.age, "Just now")
            XCTAssertNil(initial.openName)
            let changes: [(inout Owner.Selection) -> Void] = [
                { $0.items[0].recentDetail = nil },
                { $0.items[0].record.started = Date(timeIntervalSince1970: -1) },
                { $0.items[0].record.started = Date(timeIntervalSince1970: 253_402_300_800) },
                { $0.items[0].record.fileIdentity = nil },
                { $0.items[0].record.state = .running },
                { $0.items[0].record.path = "relative" },
                { $0.items[0].capabilities?.filePresent = false },
                { $0.items[0].externallyRemoved = true },
                { $0.scope.profiles = .allEligible },
            ]
            for change in changes {
                selected = selection([file])
                change(&selected)
                let row = try XCTUnwrap(show(recent).1.rows.first)
                XCTAssertNil(row.age)
                XCTAssertNil(row.site)
            }
            selected = selection([file])
            for invalid in [Double.nan, .infinity, -.infinity, -1, 253_402_300_800] {
                selected.items[0].recentDetail = .init(
                    now: Date(timeIntervalSince1970: invalid), approvedSite: "secret.test")
                let row = try XCTUnwrap(show(recent).1.rows.first)
                XCTAssertNil(row.age)
                XCTAssertNil(row.site)
            }
        }
    }

    func testApprovedSiteIsNeverInferredOrTakenFromUnsafeSource() throws {
        let long = String(repeating: "x", count: 64)
        var selected = selection([completed(.mac)])
        let recent = Owner(host: .mac, window: window, recent: true) { selected }
        let cases: [(String, String?)] = [
            ("https://example.test/", nil), ("https://example.test/", "other.test"),
            ("https://user:password@example.test/", "example.test"),
            ("https://user@example.test/", "example.test"), ("file://example.test/file", "example.test"),
            ("https://example.test/", "example.test/path"), ("https://example.test/", "example.test:443"),
            ("https://example.test/", "example.test?query"), ("https://example.test/", "example.test\n"),
            ("https://127.0.0.1/", "127.0.0.1"), ("https://localhost/", "localhost"),
            ("https://test..site/", "test..site"), ("https://-site.test/", "-site.test"),
            ("https://\(long).test/", "\(long).test"), ("https://café.test/", "café.test"),
        ]
        for (source, approved) in cases {
            selected.items[0].record.source = source
            selected.items[0].recentDetail = .init(now: Date(timeIntervalSince1970: 1059), approvedSite: approved)
            let row = try XCTUnwrap(show(recent).1.rows.first)
            XCTAssertEqual(row.age, "Just now")
            XCTAssertNil(row.site)
            XCTAssertEqual(row.status, "Document")
        }
    }
}

extension DesktopDownloadRowsTests {
    func testCompactOpenTracksExactFileBytesWithinSameTransfer() throws {
        for host in [Owner.Host.mac, .windows] {
            var file = completed(host)
            file.capabilities?.recentOpen = true
            file.record.id = "id-é"
            file.record.fileIdentity = "identity-é"
            file.record.source = "https://example.test/café"
            file.record.name = "Café.txt"
            var sibling = completed(host)
            sibling.capabilities?.recentOpen = true
            sibling.record.id = "sibling"
            sibling.record.started = file.record.started.addingTimeInterval(-1)
            var selected = selection([file, sibling])
            let recent = Owner(host: host, window: window, recent: true) { selected }
            let changes: [(inout Owner.Item) -> Void] = [
                { $0.record.fileIdentity = "new identity" },
                { $0.record.fileIdentity = "identity-e\u{301}" },
                { $0.record.id = "id-e\u{301}" },
                { $0.record.path = file.record.path.decomposedStringWithCanonicalMapping },
                { $0.record.source = file.record.source.decomposedStringWithCanonicalMapping },
                { $0.record.name = file.record.name.decomposedStringWithCanonicalMapping },
                { $0.record.source += "?changed" },
                { $0.record.path += ".changed" },
            ]
            for change in changes {
                selected.items[0] = file
                let (before, old) = try show(recent)
                change(&selected.items[0])
                let (after, fresh) = try show(recent)
                XCTAssertEqual(before.lifetime, after.lifetime)
                XCTAssertEqual(old.rows[0].openName, fresh.rows[0].openName)
                XCTAssertNotNil(fresh.rows[0].openName)
                XCTAssertNotEqual(old.rows[0].id, fresh.rows[0].id)
                XCTAssertEqual(old.rows[1].id, fresh.rows[1].id)
                XCTAssertNil(recent.resolve(try event(old, "open"), from: after))
                XCTAssertEqual(recent.resolve(try event(fresh, "open"), from: after)?.action, .open)
            }
        }
    }

    func testCompactOpenWithdrawalsRetireOnlyTheAffectedIdentity() throws {
        for host in [Owner.Host.mac, .windows] {
            var file = completed(host)
            file.capabilities?.recentOpen = true
            var selected = selection([file])
            let recent = Owner(host: host, window: window, recent: true) { selected }
            let first = try show(recent).1
            selected.items[0].capabilities?.recentOpen = false
            let withdrawn = try show(recent).1
            XCTAssertNil(withdrawn.rows[0].openName)
            selected.items[0] = file
            let (stamp, restored) = try show(recent)
            XCTAssertEqual(Set([first.rows[0].id, withdrawn.rows[0].id, restored.rows[0].id]).count, 3)
            selected.items[0].externallyRemoved = true
            XCTAssertNil(recent.resolve(try event(restored, "open"), from: stamp))
            selected.items[0] = file
            let current = try show(recent).1
            XCTAssertNotEqual(restored.rows[0].id, current.rows[0].id)
            selected.items[0].record.received += 1
            selected.items[0].recentDetail = .init(now: Date(timeIntervalSince1970: 1059))
            XCTAssertEqual(try show(recent).1.rows[0].id, current.rows[0].id)

            for menus in [false, true] {
                let regular = Owner(host: host, window: window, menus: menus) { selected }
                let previous = try show(regular).1
                selected.items[0].record.fileIdentity = UUID().uuidString
                XCTAssertEqual(try show(regular).1.rows[0].id, previous.rows[0].id)
            }
        }
    }
}

extension DesktopDownloadRowsTests {
    private func filterEvent(_ frame: Frame, _ action: String) -> Data {
        Data("1|\(window.uuidString)|\(frame.token.uuidString)|filter|\(action)".utf8)
    }

    func testFilterChoicesPreserveQueryAndShareAuthorityWithRows() throws {
        for host in [Owner.Host.mac, .windows] {
            var record = item("Example.txt")
            record.kind = .document
            record.capabilities = .init(filePresent: false, verifiedPreview: false, copyFile: false, windowsMask: 4)
            var selected = selection([record])
            let other = AvenProfile(name: "Same")
            selected.workspace.profiles[0].name = other.name
            selected.workspace.profiles.append(other)
            var query = DownloadFilter()
            query.query = "Example"
            query.state = .running
            query.profile = profile
            query.kind = .document
            let revision = DownloadQueries().revision
            selected.filter = .init(value: query, revision: revision, profiles: [profile, other.id])
            let owner = Owner(host: host, window: window, menus: true) { selected }
            let update = try XCTUnwrap(owner.refresh())
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: update.bytes) as? [String: Any])
            let filter = try XCTUnwrap(json["filter"] as? [String: Any])
            XCTAssertEqual(Set(filter.keys), ["profiles", "profile", "status", "kind"])
            XCTAssertEqual(filter["profiles"] as? [String], ["Same", "Same"])
            XCTAssertEqual(filter["profile"] as? Int, 1)
            XCTAssertEqual(filter["status"] as? Int, 1)
            XCTAssertEqual(filter["kind"] as? Int, 4)
            for id in [profile, other.id, revision] {
                XCTAssertFalse(String(decoding: update.bytes, as: UTF8.self).contains(id.uuidString))
            }
            func propose(_ action: String) throws -> DownloadFilter {
                let (stamp, frame) = try show(owner)
                let bytes = filterEvent(frame, action)
                let proposal = try XCTUnwrap(owner.resolveFilter(bytes, from: stamp))
                XCTAssertEqual(proposal.scope, selected.scope)
                XCTAssertEqual(proposal.revision, revision)
                XCTAssertEqual(proposal.value.query, query.query)
                XCTAssertNil(owner.resolveFilter(bytes, from: stamp))
                XCTAssertNil(owner.resolve(try event(frame, "menu.pause"), from: stamp))
                return proposal.value
            }
            XCTAssertEqual(try propose("reset"), query.resetting(mediaOnly: false))
            XCTAssertEqual(try propose("kind.5").kind, .archive)
            XCTAssertEqual(try propose("status.2").state, .complete)
            XCTAssertNil(try propose("profile.0").profile)
            let (stamp, frame) = try show(owner)
            XCTAssertNotNil(owner.resolve(try event(frame, "menu.pause"), from: stamp))
            XCTAssertNil(owner.resolveFilter(filterEvent(frame, "reset"), from: stamp))
            let switched = try propose("profile.2")
            XCTAssertEqual(switched.profile, other.id)
            selected.filter?.value = switched
            XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
        }
    }

    func testFilterRevalidatesSiblingRowsAndCannotEnterRecent() throws {
        var selected = selection([item("Example.txt")])
        selected.filter = .init(value: DownloadFilter(), revision: UUID(), profiles: [profile])
        let recent = Owner(host: .mac, window: window, recent: true) { selected }
        XCTAssertTrue(try XCTUnwrap(recent.refresh()).bytes.isEmpty)
        let owner = Owner(host: .mac, window: window, menus: true) { selected }
        let (stamp, frame) = try show(owner)
        let pause = try event(frame, "pause")
        selected.filter?.revision = UUID()
        XCTAssertNil(owner.resolve(pause, from: stamp))
        XCTAssertNil(owner.resolveFilter(filterEvent(frame, "reset"), from: stamp))
        let (current, fresh) = try show(owner)
        XCTAssertNil(owner.resolveFilter(filterEvent(fresh, "status.0"), from: current))
        XCTAssertNotNil(owner.resolve(try event(fresh, "pause"), from: current))
    }

    func testFilterRejectsStaleAndUnsupportedResults() throws {
        var original = selection([item("Example.txt")])
        var query = DownloadFilter()
        query.query = "café"
        original.filter = .init(value: query, revision: UUID(), profiles: [profile])
        var selected = original
        let owner = Owner(host: .windows, window: window, menus: true) { selected }
        let changes: [(inout Owner.Selection) -> Void] = [
            { $0.filter?.revision = UUID() },
            { $0.filter?.value.query = "cafe\u{301}" },
            { $0.workspace.profiles[0].name = "Changed" },
            { $0.accessRevision += 1 },
            { $0.filter = nil },
        ]
        for change in changes {
            let (stamp, frame) = try show(owner)
            let event = filterEvent(frame, "status.2")
            change(&selected)
            XCTAssertNil(owner.resolveFilter(event, from: stamp))
            selected = original
            XCTAssertNil(owner.resolveFilter(event, from: stamp))
        }
        let invalid: [(inout Owner.Selection) -> Void] = [
            { $0.filter?.value.mediaOnly = true },
            { $0.filter?.value.state = .complete },
            { $0.filter?.value.kind = .image },
            { $0.filter?.profiles.append(UUID()) },
            { $0.filter?.profiles.append($0.scope.profile) },
            { $0.items[0].record.profile = UUID() },
            { $0.workspace.profiles[0].name = "Bad\nLabel" },
            { $0.scope.profiles = .allEligible },
        ]
        for change in invalid {
            selected = original
            change(&selected)
            XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
        }
        selected = original
        selected.filter?.profiles = []
        let (stamp, frame) = try show(owner)
        for unsupported in ["profile.1", "kind.7", "status.5", "status.01", "reset|"] {
            XCTAssertNil(owner.resolveFilter(filterEvent(frame, unsupported), from: stamp))
        }
        // Windows supplies All Profiles even when the named catalog is empty.
        let all = try XCTUnwrap(owner.resolveFilter(filterEvent(frame, "profile.0"), from: stamp))
        XCTAssertEqual(all.value, query)
        XCTAssertNil(owner.resolveFilter(filterEvent(frame, "profile.0"), from: stamp))
        let next = try show(owner)
        XCTAssertNil(owner.resolveFilter(filterEvent(frame, "reset"), from: stamp))
        XCTAssertNotNil(owner.resolveFilter(filterEvent(next.1, "reset"), from: next.0))
    }
}

extension DesktopDownloadRowsTests {
    func testFilteredDaysFollowDisplayedOrderAndKeepRowActions() throws {
        let calendar = Calendar(identifier: .gregorian)
        func date(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 2, day: day, hour: hour)))
        }
        var first = item("First.txt", .complete)
        first.record.started = try date(12, 14)
        var second = item("Second.txt", .running, 1)
        second.record.started = try date(12, 12)
        second.capabilities = .init(filePresent: false, verifiedPreview: false, copyFile: false, windowsMask: 4)
        var last = item("Last.txt", .running, 2)
        last.record.started = try date(11, 14)
        let newer = DownloadPresentation.day(first.record.started)
        let older = DownloadPresentation.day(last.record.started)
        for host in [Owner.Host.mac, .windows] {
            var selected = selection([first, second, last])
            selected.filter = .init(value: DownloadFilter(), revision: UUID(), profiles: [profile])
            let owner = Owner(host: host, window: window, menus: true) { selected }
            let (stamp, frame) = try show(owner)
            XCTAssertNil(frame.empty)
            XCTAssertEqual(frame.rows.map(\.title), ["First.txt", "Second.txt", "Last.txt"])
            XCTAssertEqual(frame.rows.map(\.day), [newer, nil, older])
            let pause = try event(frame, "menu.pause", 1)
            selected.items.removeAll { $0.record.id == first.record.id }
            let (current, refreshed) = try show(owner)
            XCTAssertEqual(refreshed.rows.map(\.day), [newer, older])
            XCTAssertFalse(refreshed.rows[0].status.contains("transfers"))
            XCTAssertEqual(refreshed.rows.map(\.id), frame.rows.dropFirst().map(\.id))
            XCTAssertNil(owner.resolve(pause, from: stamp))
            let next = try event(refreshed, "menu.pause")
            XCTAssertEqual(owner.resolve(next, from: current)?.generation, second.generation)
            XCTAssertNil(owner.resolve(next, from: current))
            selected.filter = nil
            XCTAssertTrue(try show(owner).1.rows.allSatisfy { $0.day == nil })
        }
    }

    func testFilteredDaysRequireBoundedDatesAcrossWholeList() throws {
        for host in [Owner.Host.mac, .windows] {
            var selected = selection([item("A"), item("B", .running, 1)])
            selected.filter = .init(value: DownloadFilter(), revision: UUID(), profiles: [profile])
            let owner = Owner(host: host, window: window, menus: true) { selected }
            for seconds in [-1.0, 253_402_300_800] {
                selected.items[1].record.started = Date(timeIntervalSince1970: seconds)
                let frame = try show(owner).1
                XCTAssertNil(frame.empty)
                XCTAssertEqual(frame.rows.count, 2)
                XCTAssertTrue(frame.rows.allSatisfy { $0.day == nil })
            }
            selected.items[1].record.started = Date(timeIntervalSince1970: .infinity)
            XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
        }
    }

    func testOnlyAdmittedEmptyLibraryResultsGetQuerySpecificMessages() throws {
        for host in [Owner.Host.mac, .windows] {
            var selected = selection([])
            let owner = Owner(host: host, window: window, menus: true) { selected }
            XCTAssertNil(try show(owner).1.empty)
            var value = DownloadFilter()
            value.kind = .image
            value.state = .complete
            for query in ["", " ", "Example"] {
                value.query = query
                selected.filter = .init(value: value, revision: UUID(), profiles: [profile])
                let (stamp, frame) = try show(owner)
                XCTAssertTrue(frame.rows.isEmpty)
                XCTAssertEqual(frame.empty, query.isEmpty ? "downloads" : "matches")
                let reset = filterEvent(frame, "reset")
                XCTAssertEqual(owner.resolveFilter(reset, from: stamp)?.value.query, query)
            }
            if host == .windows {
                var blocked = item("Hidden", .complete)
                blocked.kind = .image
                blocked.record.blocked = true
                selected.items = [blocked]
                XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
                selected.items = []
            }
            selected.scope.profiles = .allEligible
            XCTAssertTrue(try XCTUnwrap(owner.refresh()).bytes.isEmpty)
            XCTAssertTrue(try XCTUnwrap(owner.refresh(presenting: false)).bytes.isEmpty)
        }
    }
}
