import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSettingsSearchTransferTests: XCTestCase {
    private typealias Navigation = DesktopSettingsNavigation
    private typealias Search = DesktopSettingsSearch
    private let host = Navigation.Host.windows(siteTransparency: true)
    private let features: Set<Search.Feature> = [.blocking, .search, .providers]
    private let window = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000001")!
    private lazy var navigation = Navigation(window: window, host: host)
    private lazy var transfer = DesktopSettingsSearchTransfer(navigation)

    private func refresh(_ query: String, admitted: Bool = true) -> Data? {
        transfer.refresh(query, from: navigation.snapshot.scope, current: host, features: features, admitted: admitted)
    }

    private func event(_ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(transfer.session.uuidString)|\(transfer.revision)|\(suffix)".utf8)
    }

    private func perform(_ bytes: Data) -> [Search.Effect]? {
        transfer.perform(bytes, current: host, features: features, admitted: true)
    }

    func testFiveSharedFramesAndKeyboardSelection() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = root.appendingPathComponent("platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl")
        let frames = try String(contentsOf: path, encoding: .utf8).split(whereSeparator: \.isNewline)
        let queries = ["trackers", " ", "never-transfer@example.test", "search", ""]
        XCTAssertEqual(frames.count, queries.count)
        for (query, frame) in zip(queries, frames) {
            let data = try XCTUnwrap(refresh(query))
            let expected = frame.replacingOccurrences(
                of: "AAAAAAAA-BBBB-CCCC-DDDD-000000000003", with: transfer.session.uuidString)
            func canonical(_ bytes: Data) throws -> Data {
                try JSONSerialization.data(
                    withJSONObject: JSONSerialization.jsonObject(with: bytes), options: [.sortedKeys])
            }
            XCTAssertEqual(try canonical(data), try canonical(Data(expected.utf8)))
            switch transfer.revision {
            case 1, 4:
                let chosen = transfer.revision == 1
                let bytes = event(chosen ? "pick:1" : "enter")
                let effects = try XCTUnwrap(perform(bytes))
                XCTAssertNil(perform(bytes))
                XCTAssertEqual(
                    Array(effects.prefix(3)),
                    [.clearSearch, .focusSection(chosen ? .privacy : .profiles), .scrollToTop])
                guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail() }
                XCTAssertEqual(heading.title, chosen ? "Site exceptions" : "Search")
                XCTAssertTrue(transfer.canReveal(heading, current: host, features: features, admitted: true))
                XCTAssertFalse(transfer.canReveal(heading, current: host, features: [], admitted: true))
            case 2, 3:
                XCTAssertNil(perform(event("enter")))
                XCTAssertNil(perform(event("pick:0")))
            case 5:
                XCTAssertEqual(perform(event("back")), [.clearSearch, .focusSection(.privacy), .scrollToTop])
                XCTAssertNil(perform(event("back")))
            default: XCTFail()
            }
        }
    }

    func testMalformedAndSupersededEventsDoNotConsumeCurrentChoice() throws {
        XCTAssertNotNil(refresh("search"))
        let old = event("pick:0")
        XCTAssertNotNil(refresh("trackers"))
        XCTAssertNil(perform(old))
        for suffix in ["pick:2", "pick:-1", "pick:00", "enter\n", "pick:1\0", "back", "1"] {
            XCTAssertNil(perform(event(suffix)))
        }
        let bytes = event("pick:0")
        for id in [window, transfer.session] {
            let foreign = String(decoding: bytes, as: UTF8.self).replacingOccurrences(
                of: id.uuidString, with: UUID().uuidString)
            XCTAssertNil(perform(Data(foreign.utf8)))
        }
        XCTAssertNotNil(perform(bytes))
        XCTAssertEqual(navigation.snapshot.selected, .privacy)
    }

    func testNativeEscapeOnlyClearsTheIssuingEditor() throws {
        func dismiss(_ revision: UInt64, listOpen: Bool) -> [Search.Effect]? {
            transfer.dismiss(
                revision: revision, listOpen: listOpen, focused: false, hasText: true,
                current: host, features: features, admitted: true)
        }
        XCTAssertNotNil(refresh("search"))
        let old = transfer.revision
        XCTAssertNotNil(refresh("trackers"))
        XCTAssertNil(dismiss(old, listOpen: true))
        XCTAssertNil(dismiss(transfer.revision, listOpen: false))
        XCTAssertEqual(dismiss(transfer.revision, listOpen: true), [.clearSearch])
        XCTAssertNil(perform(event("enter")))
        XCTAssertNil(dismiss(transfer.revision, listOpen: true))
    }

    func testSidebarRefreshAndDismissedListKeepBackOnNewRevision() throws {
        let sidebar = DesktopSettingsTransfer(navigation)
        XCTAssertNotNil(refresh("search"))
        XCTAssertNotNil(sidebar.refresh(current: host, admitted: true))
        XCTAssertNil(perform(event("enter")))
        XCTAssertNotNil(refresh("trackers"))
        let effects = try XCTUnwrap(perform(event("enter")))
        guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail() }
        let scope = navigation.snapshot.scope
        XCTAssertNotNil(refresh("search"))
        let old = event("pick:0")
        transfer.retire()
        XCTAssertNotNil(refresh(""))
        XCTAssertEqual(scope, navigation.snapshot.scope)
        XCTAssertTrue(transfer.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertNil(perform(old))
        XCTAssertNil(perform(event("enter")))
        XCTAssertEqual(perform(event("back")), [.clearSearch, .focusSection(.general), .scrollToTop])
        XCTAssertFalse(transfer.canReveal(heading, current: host, features: features, admitted: true))
    }

    func testPresentCommittedSidebarAlongsideHeaderKeepsHeadingAndRejectsStaleClicks() throws {
        let sidebar = DesktopSettingsTransfer(navigation)
        func click(_ session: UUID) -> Data {
            Data("1|\(window.uuidString)|\(session.uuidString)|\(sidebar.revision)|1".utf8)
        }
        XCTAssertNotNil(sidebar.refresh(current: host, admitted: true))
        let initial = navigation.snapshot.scope
        let prior = click(sidebar.session)
        XCTAssertNotNil(refresh("trackers"))
        let effects = try XCTUnwrap(perform(event("enter")))
        guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail() }
        let committed = navigation.snapshot.scope
        XCTAssertNotEqual(initial, committed)
        XCTAssertNotNil(refresh(""))
        let back = event("back")
        XCTAssertNotNil(sidebar.presentCurrent(from: committed, current: host, admitted: true))
        XCTAssertEqual(committed, navigation.snapshot.scope)
        XCTAssertTrue(transfer.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertFalse(sidebar.perform(prior, current: host, admitted: true))
        XCTAssertFalse(sidebar.perform(click(transfer.session), current: host, admitted: true))
        let stale = click(sidebar.session)
        XCTAssertNotNil(sidebar.presentCurrent(from: committed, current: host, admitted: true))
        XCTAssertFalse(sidebar.perform(stale, current: host, admitted: true))
        XCTAssertEqual(perform(back), [.clearSearch, .focusSection(.general), .scrollToTop])
        XCTAssertNil(sidebar.presentCurrent(from: committed, current: host, admitted: true))
        XCTAssertFalse(sidebar.perform(click(sidebar.session), current: host, admitted: true))
        let scope = navigation.snapshot.scope
        XCTAssertNotNil(sidebar.presentCurrent(from: scope, current: host, admitted: true))
        let revoked = click(sidebar.session)
        XCTAssertNil(sidebar.presentCurrent(from: scope, current: host, admitted: false))
        XCTAssertFalse(sidebar.perform(revoked, current: host, admitted: true))
        XCTAssertFalse(sidebar.perform(click(sidebar.session), current: host, admitted: true))
        XCTAssertNotNil(sidebar.presentCurrent(from: scope, current: host, admitted: true))
        XCTAssertTrue(sidebar.perform(click(sidebar.session), current: host, admitted: true))
    }

    func testScopeAdmissionFeaturesAndDismissalRevokeBackAndSubmission() throws {
        XCTAssertTrue(
            navigation.perform(.openSiteTransparency, from: navigation.snapshot.scope, current: host, admitted: true))
        let scope = navigation.snapshot.scope
        XCTAssertNotNil(refresh("search"))
        transfer.retire()
        XCTAssertNil(perform(event("enter")))
        XCTAssertNil(perform(event("back")))
        XCTAssertNotNil(refresh("search"))
        XCTAssertNil(transfer.perform(event("back"), current: host, features: [], admitted: true))
        XCTAssertNil(perform(event("enter")))
        XCTAssertNotNil(refresh("search"))
        XCTAssertNil(transfer.perform(event("pick:0"), current: host, features: features, admitted: false))
        XCTAssertNil(perform(event("back")))
        XCTAssertNotNil(refresh("search"))
        let stale = event("enter")
        XCTAssertNil(refresh("search", admitted: false))
        XCTAssertNil(perform(stale))
        XCTAssertNotNil(refresh("search"))
        XCTAssertTrue(navigation.refresh(window: window, host: host))
        XCTAssertNil(perform(event("back")))
        XCTAssertNil(transfer.refresh("search", from: scope, current: host, features: features, admitted: true))
        XCTAssertNotNil(refresh("search"))
        XCTAssertEqual(perform(event("back")), [.clearSearch, .scrollToTop, .focusSiteTransparencyLauncher])
        XCTAssertNil(perform(event("pick:0")))
    }

    func testNoMacHeaderOrDynamicTitleAndNoSidebarScopeRotation() throws {
        let mac = Navigation.Host.macOS(
            account: .unavailable, accountTitle: "private", profileAccessible: true, browserSource: true)
        let owner = Navigation(window: window, host: mac)
        XCTAssertNil(
            DesktopSettingsSearchTransfer(owner).refresh(
                "private", from: owner.snapshot.scope, current: mac, features: [], admitted: true))
        let sidebar = DesktopSettingsTransfer(navigation)
        XCTAssertNotNil(sidebar.refresh(current: host, admitted: true))
        XCTAssertNotEqual(sidebar.session, transfer.session)
        let scope = navigation.snapshot.scope
        XCTAssertNotNil(refresh("search"))
        XCTAssertEqual(scope, navigation.snapshot.scope)
        XCTAssertNil(
            transfer.perform(
                event("enter"), current: .windows(siteTransparency: false), features: features, admitted: true))
        XCTAssertNil(perform(event("enter")))
    }
}

extension DesktopSettingsSearchTransferTests {
    private func selectHeading() throws -> Search.Heading {
        XCTAssertNotNil(refresh("trackers"))
        let effects = try XCTUnwrap(perform(event("pick:1")))
        let heading = try XCTUnwrap(
            effects.compactMap { effect -> Search.Heading? in
                guard case .revealAfterLayout(let target) = effect else { return nil }
                return target
            }.last)
        XCTAssertEqual(heading.title, "Site exceptions")
        return heading
    }

    private func complete(
        _ heading: Search.Heading, titles: [String] = ["Content blocking", "Site exceptions"],
        pane: Navigation.Pane = .section(.privacy), admitted: Bool = true,
        deliver: (Int) -> Void = { _ in XCTFail("Unexpected delivery") }
    ) -> Bool {
        transfer.completeLayout(
            heading, pane: pane, laidOutStaticTitles: titles, current: host,
            features: features, admitted: admitted, deliver: deliver)
    }

    func testCommittedEmptyHeaderKeepsOneDeliveryAcrossReentry() throws {
        let heading = try selectHeading()
        let previous = transfer.revision
        XCTAssertNotNil(refresh(""))
        let sidebar = DesktopSettingsTransfer(navigation)
        XCTAssertNotNil(sidebar.presentCurrent(from: navigation.snapshot.scope, current: host, admitted: true))
        XCTAssertNil(
            transfer.dismiss(
                revision: previous, listOpen: true, focused: false, hasText: false,
                current: host, features: features, admitted: true))
        var indices: [Int] = []
        XCTAssertTrue(
            complete(heading) { index in
                indices.append(index)
                XCTAssertFalse(self.complete(heading))
            })
        XCTAssertEqual(indices, [1])
        XCTAssertFalse(complete(heading))
        XCTAssertTrue(transfer.canReveal(heading, current: host, features: features, admitted: true))
        XCTAssertNotNil(perform(event("back")))
    }

    func testOldOrForeignLayoutCannotConsumeNewRequestForSameTitle() throws {
        let old = try selectHeading()
        let latest = try selectHeading()
        let other = DesktopSettingsSearchTransfer(navigation)
        XCTAssertFalse(
            other.completeLayout(
                latest, pane: .section(.privacy), laidOutStaticTitles: ["Site exceptions"],
                current: host, features: features, admitted: true
            ) { _ in XCTFail() })
        XCTAssertFalse(complete(old, admitted: false))
        XCTAssertTrue(complete(latest) { XCTAssertEqual($0, 1) })
    }

    func testFailedLayoutConsumesOnlyThePendingDelivery() throws {
        for titles in [[], ["Site Exceptions"], ["Site exceptions "], ["Site exceptions", "Site exceptions"]] {
            let heading = try selectHeading()
            XCTAssertFalse(complete(heading, titles: titles))
            XCTAssertFalse(complete(heading))
        }
        let wrongPane = try selectHeading()
        XCTAssertFalse(complete(wrongPane, pane: .section(.general)))
        XCTAssertFalse(complete(wrongPane))
        let denied = try selectHeading()
        XCTAssertFalse(complete(denied, admitted: false))
        XCTAssertFalse(complete(denied))
        let changed = try selectHeading()
        XCTAssertFalse(
            transfer.completeLayout(
                changed, pane: .section(.privacy), laidOutStaticTitles: ["Site exceptions"],
                current: host, features: [], admitted: true
            ) { _ in XCTFail() })
        XCTAssertFalse(complete(changed))
    }

    func testLayoutDoesNotSurviveEditDismissBackOrAccessChanges() throws {
        let edited = try selectHeading()
        XCTAssertNotNil(refresh("search"))
        XCTAssertNotNil(refresh(""))
        XCTAssertFalse(complete(edited))
        let dismissed = try selectHeading()
        _ = transfer.dismiss(
            revision: transfer.revision, listOpen: true, focused: false, hasText: false,
            current: host, features: features, admitted: true)
        XCTAssertFalse(complete(dismissed))
        let retired = try selectHeading()
        transfer.retire()
        XCTAssertFalse(complete(retired))
        let changed = try selectHeading()
        XCTAssertNotNil(
            transfer.refresh("", from: navigation.snapshot.scope, current: host, features: [], admitted: true))
        XCTAssertFalse(complete(changed))
        let stale = try selectHeading()
        XCTAssertTrue(navigation.refresh(window: window, host: host))
        XCTAssertFalse(complete(stale))
        let back = try selectHeading()
        XCTAssertNotNil(refresh(""))
        XCTAssertNotNil(perform(event("back")))
        XCTAssertFalse(complete(back))
    }
}
