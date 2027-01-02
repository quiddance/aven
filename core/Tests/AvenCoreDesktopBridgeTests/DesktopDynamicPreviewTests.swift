import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge

final class DesktopDynamicPreviewTests: XCTestCase {
    private typealias Preview = DesktopDynamicPreview
    private struct Fixture {
        let owner: DesktopWorkspace
        let binding: DesktopSidebarBinding
        let preview: Preview
        let tab: UUID
        var source: Preview.Source

        func action(_ command: String) -> Data {
            Data("1|\(preview.session)|\(preview.revision)|\(command)".utf8)
        }

        func frame() throws -> IntegrationData {
            let bytes = try XCTUnwrap(preview.present(source, age: "1 min"))
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("mail.google.com"))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? IntegrationData)
        }

        func begin() throws -> IntegrationData {
            let api = owner.integrations
            _ = try api.perform(["op": "retry", "id": tab.uuidString], owner: owner)
            let job = try api.perform(["op": "poll"], owner: owner)
            XCTAssertNotNil(job.id("ticket"))
            return job
        }

        func finish(_ job: IntegrationData, items: [String]? = nil) throws {
            var result: IntegrationData = ["op": "result", "ticket": job.string("ticket")]
            if let items {
                let rows = items.map {
                    ["url": "https://mail.google.com/mail/u/0/#inbox/" + $0, "title": "Report", "detail": $0]
                }
                result["snapshot"] =
                    ["url": job.string("url"), "title": "Inbox", "signedOut": false, "items": rows] as IntegrationData
            }
            _ = try owner.integrations.perform(result, owner: owner)
        }
    }

    private func fixture(
        _ host: Preview.Host = .mac, url: String = "https://mail.google.com/mail/u/0/", badges: Bool = false
    ) throws
        -> Fixture
    {
        var workspace = Workspace()
        var tab = AvenTab(url: try XCTUnwrap(URL(string: url)), pinned: true)
        tab.essential = true
        workspace.spaces[0].dynamicEssentials?.badges = badges
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try JSONEncoder().encode(workspace).write(to: file, options: .withoutOverwriting)
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let token = try XCTUnwrap(binding.present(state)?.token)
        return Fixture(
            owner: owner, binding: binding, preview: Preview(binding: binding, presentation: token, tab: tab.id),
            tab: tab.id, source: .init(state: state, admitted: true, host: host))
    }

    func testCountsAreOptionalReadOnlyAndIndependentOfPreview() throws {
        for badges in [false, true] {
            let f = try fixture(badges: badges)
            let token = f.preview.presentation
            let revision = f.owner.revision
            func counts(_ number: UInt64) throws -> [Int] {
                let data = try XCTUnwrap(f.binding.essentialCounts(f.source, presentation: token, revision: number))
                let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? IntegrationData)
                XCTAssertEqual(
                    Set(frame.keys), ["version", "window", "space", "presentation", "revision", "style", "counts"])
                XCTAssertEqual(frame.id("presentation"), token)
                XCTAssertEqual(frame["revision"] as? UInt64, number)
                let rows = try XCTUnwrap(frame["counts"] as? [IntegrationData])
                for row in rows {
                    XCTAssertEqual(Set(row.keys), ["tab", "count"])
                    XCTAssertEqual(row.id("tab"), f.tab)
                }
                return rows.map { $0.number("count") }
            }
            XCTAssertEqual(try counts(1), [])
            try f.finish(f.begin(), items: ["a", "b"])
            _ = try f.frame()
            let expected = badges ? [2] : []
            XCTAssertEqual(try counts(2), expected)
            XCTAssertEqual(f.preview.resolve(f.action("customize"), current: f.source), .customize(f.tab))
            let retry = try f.begin()
            XCTAssertEqual(try counts(3), expected)
            try f.finish(retry)
            XCTAssertEqual(try counts(4), expected)
            XCTAssertNil(try f.owner.integrations.perform(["op": "poll"], owner: f.owner)["ticket"])
            try f.finish(f.begin(), items: [])
            XCTAssertEqual(try counts(5), [])
            XCTAssertEqual(f.owner.revision, revision)
        }
    }

    func testCountRevisionAndAccessBelongToOnePresentation() throws {
        let f = try fixture(.windows, badges: true)
        try f.finish(f.begin(), items: ["a"])
        let token = f.preview.presentation
        func deliver(_ revision: UInt64, _ source: Preview.Source) -> Data? {
            f.binding.essentialCounts(source, presentation: token, revision: revision)
        }
        XCTAssertNil(deliver(0, f.source))
        XCTAssertNotNil(deliver(1, f.source))
        XCTAssertNil(deliver(1, f.source))
        var denied = f.source
        denied.admitted = false
        XCTAssertNil(deliver(3, denied))
        XCTAssertNil(deliver(2, f.source))
        denied = f.source
        denied.state = DesktopSidebarState(windowID: f.source.state.windowID, spaceID: UUID())
        XCTAssertNil(deliver(4, denied))
        let next = try XCTUnwrap(f.binding.present(f.source.state))
        XCTAssertNil(deliver(5, f.source))
        XCTAssertNotNil(f.binding.essentialCounts(f.source, presentation: next.token, revision: 1))
        f.binding.retire()
        XCTAssertNil(f.binding.essentialCounts(f.source, presentation: next.token, revision: 2))
    }

    func testLoadingEmptyFailureAndOneShotActions() throws {
        for host in [Preview.Host.mac, .windows] {
            let f = try fixture(host)
            let job = try f.begin()
            XCTAssertEqual(try f.frame().string("state"), "loading")
            XCTAssertNil(f.preview.resolve(f.action("refresh"), current: f.source))
            try f.finish(job)
            let error = try f.frame()
            XCTAssertEqual(error.string("state"), "error")
            XCTAssertFalse(error.string("message").isEmpty)
            let retry = f.action("refresh")
            XCTAssertEqual(f.preview.resolve(retry, current: f.source), .refresh(f.tab))
            XCTAssertNil(f.preview.resolve(retry, current: f.source))
            let retryJob = try f.begin()
            let loading = try f.frame()
            XCTAssertEqual(loading.string("state"), "loading")
            XCTAssertEqual(loading.string("message"), error.string("message"))
            try f.finish(retryJob, items: [])
            let empty = try f.frame()
            XCTAssertEqual(empty.string("state"), "empty")
            XCTAssertFalse(empty.string("message").isEmpty)
            let next = try f.begin()
            XCTAssertEqual(try f.frame().string("message"), empty.string("message"))
            try f.finish(next, items: [])
            _ = try f.frame()
            XCTAssertNil(f.preview.resolve(retry, current: f.source))
            let command = host == .mac ? "customize" : "service"
            let effect: Preview.Effect = host == .mac ? .customize(f.tab) : .service(f.tab)
            XCTAssertEqual(f.preview.resolve(f.action(command), current: f.source), effect)
            XCTAssertNil(f.preview.present(f.source))
        }
    }

    func testCalendarStartAndAgeTickStayScopedToCurrentItems() throws {
        let calendar = "https://calendar.google.com/calendar/u/0/r/"
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        for host in [Preview.Host.mac, .windows] {
            let f = try fixture(host, url: calendar + "agenda")
            func publish(_ id: String) throws {
                let job = try f.begin()
                let row: IntegrationData = [
                    "url": calendar + "eventedit/" + id, "title": "Meeting", "detail": "Work",
                    "startsAt": start.timeIntervalSince1970 * 1000,
                ]
                let snapshot: IntegrationData = [
                    "url": job.string("url"), "signedOut": false, "title": "Agenda", "items": [row],
                ]
                _ = try f.owner.integrations.perform(
                    ["op": "result", "ticket": job.string("ticket"), "snapshot": snapshot], owner: f.owner)
            }
            try publish("abc")
            let preview = f.preview
            let bytes = try XCTUnwrap(preview.present(f.source, age: "1 min", starts: [start: "in 10 min"]))
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("calendar.google.com"))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? IntegrationData)
            let entries = try XCTUnwrap(frame["entries"] as? [IntegrationData])
            XCTAssertEqual(entries.first?["start"] as? String, host == .mac ? "in 10 min" : "")
            let revision = preview.revision
            let command = f.action("open|0")
            XCTAssertNil(preview.ageTick(session: UUID(), revision: revision, current: f.source))
            XCTAssertNil(preview.ageTick(session: preview.session, revision: revision - 1, current: f.source))
            let checked = preview.ageTick(session: preview.session, revision: revision, current: f.source)
            XCTAssertEqual(checked != nil, host == .windows)
            XCTAssertEqual(preview.revision, revision)
            try publish("def")
            XCTAssertNil(preview.ageTick(session: preview.session, revision: revision, current: f.source))
            XCTAssertNil(preview.resolve(command, current: f.source))
        }
    }

    func testChangedCacheAndStaleIndex() throws {
        let f = try fixture()
        try f.finish(f.begin(), items: ["a", "b"])
        XCTAssertEqual(try f.frame().string("state"), "ready")
        let old = f.action("open|1")
        try f.finish(f.begin(), items: ["b", "a"])
        XCTAssertNil(f.preview.resolve(old, current: f.source))
        try f.finish(f.begin())
        let stale = try f.frame()
        XCTAssertTrue(stale.flag("stale"))
        XCTAssertEqual(stale.string("age"), "1 min")
        XCTAssertNil(f.preview.resolve(old, current: f.source))
        for action in ["open|01", "open|-1", "open|2", "open|1|extra", "open|https://invalid.example"] {
            XCTAssertNil(f.preview.resolve(f.action(action), current: f.source))
        }
        guard case .open(let tab, let profile, let item) = f.preview.resolve(f.action("open|1"), current: f.source)
        else {
            return XCTFail("Missing validated item")
        }
        XCTAssertEqual(tab, f.tab)
        XCTAssertEqual(profile, f.owner.snapshot?.spaces.first?.profileID)
        XCTAssertEqual(item.detail, "a")
        XCTAssertNil(f.preview.resolve(f.action("open|1"), current: f.source))
    }

    func testAccessRevocationWhileAwaitingRefreshRetiresPreview() throws {
        let f = try fixture()
        _ = try f.frame()
        XCTAssertEqual(f.preview.resolve(f.action("refresh"), current: f.source), .refresh(f.tab))
        var denied = f.source
        denied.admitted = false
        XCTAssertNil(f.preview.resolve(f.action("service"), current: denied))
        XCTAssertNil(f.preview.present(f.source))
    }

    func testAccessScopeAndReplacementRevokeActions() throws {
        for change in 0...3 {
            var f = try fixture()
            _ = try f.frame()
            switch change {
            case 0: f.source.admitted = false
            case 1: f.source.state = DesktopSidebarState(windowID: f.source.state.windowID, spaceID: UUID())
            case 2: _ = f.binding.present(f.source.state)
            default:
                let other = Preview(binding: f.binding, presentation: f.preview.presentation, tab: f.tab)
                XCTAssertNotNil(other.present(f.source))
            }
            XCTAssertNil(f.preview.resolve(f.action("service"), current: f.source))
            XCTAssertNil(f.preview.present(f.source))
        }
    }
}
