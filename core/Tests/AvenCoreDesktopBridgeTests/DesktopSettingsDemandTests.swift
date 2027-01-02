import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSettingsDemandTests: XCTestCase {
    private typealias Demand = DesktopSettingsDemand
    private typealias Navigation = DesktopSettingsNavigation
    private typealias Search = DesktopSettingsSearch
    private let window = UUID()
    private let host = Navigation.Host.macOS(
        account: .unavailable, accountTitle: "not-a-static-label", profileAccessible: true, browserSource: true)
    private lazy var navigation = Navigation(window: window, host: host)
    private lazy var demand = Demand(navigation)
    private var features: Set<Search.Feature> = [.blocking]

    private func context(_ focus: Demand.Focus = .settings, admitted: Bool = true) -> Demand.Context {
        Demand.Context(
            scope: navigation.snapshot.scope, host: host, features: features, focus: focus, admitted: admitted)
    }

    private func event(_ action: String) throws -> Data {
        let session = try XCTUnwrap(demand.session)
        let revision = try XCTUnwrap(demand.revision)
        return Data("1|\(window.uuidString)|\(session.uuidString)|\(revision)|\(action)".utf8)
    }

    private func edit(_ query: String) throws -> Data {
        let session = try XCTUnwrap(demand.session)
        let revision = try XCTUnwrap(demand.revision)
        return try XCTUnwrap(demand.edit(query, session: session, revision: revision, in: context(.transientSearch)))
    }

    private func frame(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }

    func testTabSwitcherRevealsOnlyItsHeadingAndBackRetiresMacPreferenceChange() throws {
        XCTAssertTrue(
            navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true))
        XCTAssertNotNil(demand.open(.shortcut, in: context()))
        XCTAssertEqual(try frame(edit("switcher"))["rows"] as? [String], ["Tab switcher  ·  General"])
        let effects = try XCTUnwrap(demand.perform(event("pick:0"), in: context()))
        guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail("Missing switcher heading") }
        XCTAssertTrue(demand.canReveal(heading, in: context()))
        let source = UUID()
        let group = DesktopTabSwitcherSettings(navigation: navigation, macSource: source)
        let live = DesktopTabSwitcherSettings.MacSnapshot(
            scope: navigation.snapshot.scope, source: source, revision: 1, value: .init())
        XCTAssertNotNil(group.present(from: live.scope, current: host, admitted: true, mac: live))
        let pending = Data("1|\(window.uuidString)|\(group.session.uuidString)|\(group.revision)|count|7".utf8)
        var revealed: [Int] = []
        XCTAssertTrue(
            demand.completeLayout(
                heading, pane: navigation.snapshot.pane, laidOutStaticTitles: ["Startup", "Tab switcher"], in: context()
            ) { revealed.append($0) })
        XCTAssertEqual(revealed, [1])
        XCTAssertFalse(demand.canReveal(heading, in: context()))
        XCTAssertEqual(try frame(demand.open(.menu, in: context()))["back"] as? Bool, true)
        XCTAssertNotNil(demand.perform(try event("back"), in: context()))
        XCTAssertEqual(navigation.snapshot.pane, .section(.links))
        XCTAssertNil(group.resolveMac(pending, current: host, admitted: true, mac: live))
    }

    func testOnlyExplicitSettingsInvocationCanOpen() throws {
        for focus: Demand.Focus in [
            .localEditor, .composing, .recordingShortcut, .modal, .outsideSettings, .transientSearch,
        ] {
            XCTAssertNil(demand.open(.shortcut, in: context(focus)))
            XCTAssertNil(demand.open(.menu, in: context(focus)))
        }
        XCTAssertNil(demand.open(.menu, in: context(admitted: false)))
        XCTAssertNil(demand.session)
        let first = try frame(demand.open(.shortcut, in: context()))
        XCTAssertEqual(first["rows"] as? [String], [])
        XCTAssertEqual(first["back"] as? Bool, false)
        XCTAssertEqual(first["revision"] as? Int, 1)
        XCTAssertNil(demand.open(.menu, in: context()))
        demand.retire()
        XCTAssertNil(demand.open(.shortcut, in: context()))
    }

    func testOnlyStaticRowsAndOpaqueScopedEvents() throws {
        XCTAssertNotNil(demand.open(.menu, in: context()))
        let query = "not-a-static-label"
        let data = try edit(query)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(query))
        XCTAssertEqual(try frame(data)["empty"] as? String, "No matching settings")
        XCTAssertNil(demand.perform(try event("enter"), in: context()))
        XCTAssertEqual(try frame(edit("account"))["rows"] as? [String], ["Account"])
        let stale = try event("enter")
        _ = try edit("privacy")
        XCTAssertNil(demand.perform(stale, in: context()))
        XCTAssertNil(demand.perform(try event("pick:00"), in: context()))
        let current = try event("pick:0")
        XCTAssertNotNil(demand.perform(current, in: context()))
        XCTAssertEqual(navigation.snapshot.selected, .privacy)
        XCTAssertNil(demand.session)
        XCTAssertNil(demand.perform(current, in: context()))
    }

    func testNestedOriginSurvivesDismissReopenAndReturnsOnce() throws {
        XCTAssertTrue(
            navigation.perform(.openSiteTransparency, from: navigation.snapshot.scope, current: host, admitted: true))
        XCTAssertNotNil(demand.open(.menu, in: context()))
        _ = try edit("Privacy")
        XCTAssertNotNil(demand.perform(try event("enter"), in: context()))
        XCTAssertEqual(navigation.snapshot.pane, .section(.privacy))
        XCTAssertEqual(try frame(demand.open(.shortcut, in: context()))["back"] as? Bool, true)
        let session = try XCTUnwrap(demand.session)
        let revision = try XCTUnwrap(demand.revision)
        let old = try event("back")
        XCTAssertTrue(demand.dismiss(session: session, revision: revision))
        XCTAssertEqual(try frame(demand.open(.menu, in: context()))["back"] as? Bool, true)
        XCTAssertNotEqual(session, demand.session)
        XCTAssertFalse(demand.dismiss(session: session, revision: revision))
        XCTAssertNil(demand.edit("ignored", session: session, revision: revision, in: context()))
        XCTAssertNil(demand.perform(old, in: context(.outsideSettings)))
        XCTAssertNotNil(demand.perform(try event("back"), in: context()))
        XCTAssertEqual(navigation.snapshot.pane, .siteTransparency)
        XCTAssertEqual(try frame(demand.open(.menu, in: context()))["back"] as? Bool, false)
        XCTAssertNil(demand.perform(try event("back"), in: context()))
    }

    func testDeferredRevealExpiresOnReopen() throws {
        XCTAssertNotNil(demand.open(.shortcut, in: context()))
        _ = try edit("content blocking")
        let effects = try XCTUnwrap(demand.perform(event("enter"), in: context()))
        guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail("Missing reveal") }
        XCTAssertTrue(demand.canReveal(heading, in: context()))
        XCTAssertNotNil(demand.open(.menu, in: context()))
        XCTAssertFalse(demand.canReveal(heading, in: context()))
    }

    func testScopeAndCapabilityChangesRevokeChoices() throws {
        XCTAssertNotNil(demand.open(.menu, in: context()))
        _ = try edit("privacy")
        features = []
        XCTAssertNil(demand.perform(try event("enter"), in: context()))
        XCTAssertNil(demand.session)
        XCTAssertNotNil(demand.open(.menu, in: context()))
        _ = try edit("privacy")
        XCTAssertTrue(navigation.refresh(window: window, host: host))
        XCTAssertNil(demand.perform(try event("enter"), in: context()))
        XCTAssertEqual(navigation.snapshot.selected, .general)
    }

    func testLockedMissingSourceAndWindowsDenied() {
        for candidate: Navigation.Host in [
            .windows(siteTransparency: true),
            .macOS(account: .excluded, accountTitle: nil, profileAccessible: false, browserSource: true),
            .macOS(account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: false),
        ] {
            let owner = Navigation(window: UUID(), host: candidate)
            owner.perform(.select(.essentials), from: owner.snapshot.scope, current: candidate, admitted: true)
            let current = Demand.Context(
                scope: owner.snapshot.scope, host: candidate, features: [], focus: .settings, admitted: true)
            XCTAssertNil(Demand(owner).open(.menu, in: current))
        }
    }

    func testSamePaneHasNoReturnAndStaleContextCannotConsumeCurrentFrame() throws {
        let previous = context()
        XCTAssertNotNil(demand.open(.menu, in: previous))
        _ = try edit("general")
        XCTAssertNotNil(demand.perform(try event("enter"), in: context()))
        XCTAssertEqual(try frame(demand.open(.shortcut, in: context()))["back"] as? Bool, false)
        _ = try edit("privacy")
        let choice = try event("enter")
        XCTAssertNil(demand.perform(choice, in: previous))
        XCTAssertNotNil(demand.perform(choice, in: context()))
        XCTAssertEqual(navigation.snapshot.selected, .privacy)
    }

    func testAdmissionLossAndRetirementRevokeDelayedWorkAndOwner() throws {
        for close in [false, true] {
            XCTAssertNotNil(demand.open(.menu, in: context()))
            _ = try edit("content blocking")
            let effects = try XCTUnwrap(demand.perform(event("enter"), in: context()))
            guard case .revealAfterLayout(let heading) = effects.last else { return XCTFail("Missing reveal") }
            if close {
                demand.retire()
            } else {
                XCTAssertFalse(demand.canReveal(heading, in: context(admitted: false)))
            }
            XCTAssertFalse(demand.canReveal(heading, in: context()))
        }
        XCTAssertNil(demand.open(.menu, in: context()))
    }

    func testInvalidatedOwnerCanRestartWithoutOldActionsOrHistory() throws {
        XCTAssertNotNil(demand.open(.menu, in: context()))
        _ = try edit("privacy")
        let old = try event("enter")
        demand.invalidate()
        XCTAssertNil(demand.perform(old, in: context()))
        XCTAssertEqual(try frame(demand.open(.shortcut, in: context()))["back"] as? Bool, false)
        _ = try edit("advanced")
        XCTAssertNil(demand.perform(old, in: context()))
        XCTAssertNotNil(demand.perform(try event("enter"), in: context()))
        XCTAssertEqual(navigation.snapshot.selected, .advanced)
    }

    private func leaveExceptions() throws -> Search.Heading {
        features = [.macSiteExceptions, .macProfiles]
        XCTAssertTrue(
            navigation.perform(.select(.privacy), from: navigation.snapshot.scope, current: host, admitted: true))
        XCTAssertNotNil(demand.open(.menu, in: context()))
        _ = try edit("browsing data")
        let effects = try XCTUnwrap(demand.perform(event("enter"), in: context()))
        guard case .revealAfterLayout(let heading) = effects.last else { throw CocoaError(.fileReadUnknown) }
        XCTAssertEqual(heading.title, "Browsing data")
        XCTAssertEqual(navigation.snapshot.pane, .section(.profiles))
        return heading
    }

    func testLeavingPrivacyPreservesRevealAndReturnAcrossExceptionsUnmount() throws {
        let heading = try leaveExceptions()
        XCTAssertTrue(demand.canReveal(heading, in: context()))
        features = [.macSiteProtection, .macProfiles]
        XCTAssertTrue(demand.canReveal(heading, in: context()))
        XCTAssertEqual(try frame(demand.open(.menu, in: context()))["back"] as? Bool, true)
        XCTAssertNotNil(demand.perform(try event("back"), in: context()))
        XCTAssertEqual(navigation.snapshot.pane, .section(.privacy))
    }

    func testDepartureCanBeObservedAtReopenButNotDuringInput() throws {
        _ = try leaveExceptions()
        features = [.macSiteProtection, .macProfiles]
        XCTAssertEqual(try frame(demand.open(.menu, in: context()))["back"] as? Bool, true)
        let session = try XCTUnwrap(demand.session)
        features = [.macSiteExceptions, .macProfiles]
        XCTAssertNil(demand.edit("privacy", session: session, revision: 1, in: context()))
        XCTAssertNil(demand.session)
        XCTAssertTrue(
            navigation.perform(.select(.privacy), from: navigation.snapshot.scope, current: host, admitted: true))
        XCTAssertNotNil(demand.open(.menu, in: context()))
        _ = try edit("browsing data")
        features = [.macSiteProtection, .macProfiles]
        XCTAssertNil(demand.perform(try event("enter"), in: context()))
        XCTAssertEqual(navigation.snapshot.pane, .section(.privacy))
    }

    func testDepartureNeverAuthorizesOtherChangesOrReversal() throws {
        let heading = try leaveExceptions()
        features = [.macSiteProtection]
        XCTAssertFalse(demand.canReveal(heading, in: context()))
        let next = try leaveExceptions()
        features = [.macSiteProtection, .macProfiles]
        XCTAssertTrue(demand.canReveal(next, in: context()))
        features = [.macSiteExceptions, .macProfiles]
        XCTAssertFalse(demand.canReveal(next, in: context()))
        XCTAssertEqual(try frame(demand.open(.menu, in: context()))["back"] as? Bool, false)
    }

    private func requestBlocking() throws -> Search.Heading {
        XCTAssertNotNil(demand.open(.menu, in: context()))
        _ = try edit("content blocking")
        let effects = try XCTUnwrap(demand.perform(event("enter"), in: context()))
        guard case .revealAfterLayout(let heading) = effects.last else { throw CocoaError(.fileReadUnknown) }
        return heading
    }

    @discardableResult
    private func complete(
        _ heading: Search.Heading, pane: Navigation.Pane? = nil, titles: [String]? = nil,
        current: Demand.Context? = nil, deliver: (Int) -> Void = { _ in XCTFail("Unexpected reveal") }
    ) -> Bool {
        demand.completeLayout(
            heading, pane: pane ?? navigation.snapshot.pane, laidOutStaticTitles: titles ?? [heading.title],
            in: current ?? context(), deliver: deliver)
    }

    func testUniqueLayoutDeliversOnceEvenAcrossReentry() throws {
        let heading = try requestBlocking()
        XCTAssertTrue(demand.canReveal(heading, in: context()))
        XCTAssertTrue(demand.canReveal(heading, in: context()))
        var indices = [Int]()
        let delivered = complete(heading, titles: ["Other", heading.title, "More"]) { index in
            indices.append(index)
            XCTAssertFalse(self.complete(heading))
        }
        XCTAssertTrue(delivered)
        XCTAssertEqual(indices, [1])
        XCTAssertFalse(demand.canReveal(heading, in: context()))
        XCTAssertFalse(complete(heading))
    }

    func testFinalLayoutRequiresExactUniqueVisibleTitleAndPane() throws {
        for titles in [
            [], ["Content blocking"], ["Site protection"], ["aven armour"], ["Aven Armour "],
            ["Aven Armour", "Aven Armour"],
        ] {
            let heading = try requestBlocking()
            XCTAssertFalse(complete(heading, titles: titles))
            XCTAssertFalse(complete(heading))
        }
        let heading = try requestBlocking()
        XCTAssertFalse(complete(heading, pane: .section(.general)))
        XCTAssertFalse(complete(heading))
    }

    func testReopeningToSameHeadingRejectsOldLayoutWithoutConsumingReplacement() throws {
        let old = try requestBlocking()
        let next = try requestBlocking()
        XCTAssertFalse(complete(old))
        XCTAssertTrue(complete(next) { XCTAssertEqual($0, 0) })
    }

    func testCompletionRejectsLostContextAndRetiredOwner() throws {
        for focus: Demand.Focus in [
            .outsideSettings, .localEditor, .transientSearch, .modal, .composing, .recordingShortcut,
        ] {
            let heading = try requestBlocking()
            XCTAssertFalse(complete(heading, current: context(focus)))
            XCTAssertFalse(complete(heading))
        }
        let denied = try requestBlocking()
        XCTAssertFalse(complete(denied, current: context(admitted: false)))
        let stale = try requestBlocking()
        let previous = context()
        XCTAssertTrue(navigation.refresh(window: window, host: host))
        XCTAssertFalse(complete(stale, current: previous))
        let invalidated = try requestBlocking()
        demand.invalidate()
        XCTAssertFalse(complete(invalidated))
        let retired = try requestBlocking()
        demand.retire()
        XCTAssertFalse(complete(retired))
    }

    func testForeignWindowAndChangedCapabilitiesCannotReveal() throws {
        let heading = try requestBlocking()
        let other = Navigation(window: UUID(), host: host)
        let foreign = Demand.Context(
            scope: other.snapshot.scope, host: host, features: features, focus: .settings, admitted: true)
        XCTAssertFalse(complete(heading, current: foreign))
        XCTAssertFalse(complete(heading))
        let next = try requestBlocking()
        features = []
        XCTAssertFalse(complete(next))
        features = [.blocking]
        XCTAssertFalse(complete(next))
    }

    func testLayoutReconcilesOnlyAuthorizedPrivacyDeparture() throws {
        let changed = try leaveExceptions()
        features = [.macSiteProtection]
        XCTAssertFalse(complete(changed))
        let heading = try leaveExceptions()
        features = [.macSiteProtection, .macProfiles]
        XCTAssertTrue(complete(heading) { XCTAssertEqual($0, 0) })
        XCTAssertFalse(complete(heading))
        XCTAssertEqual(try frame(demand.open(.menu, in: context()))["back"] as? Bool, true)
    }
}
