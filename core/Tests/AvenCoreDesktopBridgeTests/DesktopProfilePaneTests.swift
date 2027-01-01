import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfilePaneTests: XCTestCase {
    private typealias Pane = DesktopProfilePane
    private typealias Navigation = DesktopSettingsNavigation
    private typealias Selection = DesktopProfilePresentation.Selection
    private let window = UUID()
    private let source = UUID()
    private let generation = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let workspace: Workspace = {
        var sample = Workspace()
        sample.profiles.append(AvenProfile(name: "Personal"))
        return sample
    }()

    private var selected: Selection { Selection(profile: workspace.profiles[0].id, generation: generation) }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func facts(
        _ scope: Navigation.Scope, selection: Selection? = nil, engine: Selection? = nil, step: UInt64 = 1,
        grants: Set<UUID>? = nil, folder: String? = nil
    ) -> Pane.Availability {
        let active = selection ?? selected
        return .init(
            body: .macOS(
                .init(
                    scope: scope, source: source, revision: 1, workspace: workspace,
                    profile: active.profile, accessible: true),
                selection: active,
                engine: .init(
                    selection: engine ?? active, revision: step, ask: false, folder: folder,
                    pages: false, customProviders: true)),
            accessible: grants ?? Set(workspace.profiles.map(\.id)))
    }

    private func event(_ pane: Pane, _ suffix: String, picker: Bool = false) -> Data {
        let id = picker ? pane.pickerSession : pane.session
        return Data("1|\(window.uuidString)|\(id.uuidString)|\(pane.revision)|\(suffix)".utf8)
    }

    private func frame(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    func testPublishBothOrNeitherAndShareOneAction() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Pane(navigation: navigation, macSource: source)
        let current = facts(scope)
        func publish(_ state: Pane.Availability) -> (picker: Data, body: Data)? {
            pane.present(from: scope, current: mac, admitted: true, availability: state)
        }
        func resolve(_ data: Data) -> Pane.Effect? {
            pane.resolve(data, current: mac, admitted: true, availability: current)
        }
        XCTAssertNotEqual(pane.session, pane.pickerSession)
        XCTAssertNil(publish(facts(scope, grants: [])))
        XCTAssertNil(publish(facts(scope, folder: "/tmp/private")))
        XCTAssertNil(publish(facts(scope, engine: .init(profile: selected.profile, generation: UUID()))))
        let pair = try XCTUnwrap(publish(current))
        XCTAssertGreaterThan(pane.revision, 0)
        for (data, session) in [(pair.picker, pane.pickerSession), (pair.body, pane.session)] {
            let decoded = try frame(data)
            XCTAssertEqual(decoded["session"] as? String, session.uuidString)
            XCTAssertEqual(decoded["window"] as? String, window.uuidString)
            XCTAssertEqual(decoded["revision"] as? UInt64, pane.revision)
            XCTAssertEqual(decoded["style"] as? String, "mac")
        }
        XCTAssertNil(try frame(pair.body)["resumeProviderDraft"])
        let edit = event(pane, "manage|edit", picker: true)
        let ask = event(pane, "ask|1")
        XCTAssertEqual(resolve(edit), .picker(.edit(selected)))
        XCTAssertNil(resolve(ask))
        XCTAssertNil(resolve(edit))
        let previous = pane.revision
        let refresh = try XCTUnwrap(publish(current))
        XCTAssertEqual(try frame(refresh.body)["resumeProviderDraft"] as? UInt64, previous)
        XCTAssertNil(resolve(edit))
        XCTAssertNil(resolve(ask))
        XCTAssertEqual(resolve(event(pane, "ask|1")), .body(.ask(.init(selection: selected, engineRevision: 1), true)))
        XCTAssertNil(resolve(event(pane, "manage|edit", picker: true)))
        for picker in [true, false] {
            XCTAssertNotNil(publish(current))
            XCTAssertNil(resolve(event(pane, "unknown", picker: picker)))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: current))
        }
    }

    func testCrossChecksEngineRosterAndGenerationBeforeEitherAction() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Pane(navigation: navigation, macSource: source)
        let current = facts(scope)
        for stale in [
            facts(scope, step: 2), facts(scope, grants: [selected.profile]),
            facts(scope, selection: .init(profile: selected.profile, generation: UUID())),
        ] {
            for picker in [true, false] {
                XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
                let bytes = event(pane, picker ? "manage|new" : "ask|1", picker: picker)
                XCTAssertNil(pane.resolve(bytes, current: mac, admitted: true, availability: stale))
                XCTAssertNil(pane.resolve(bytes, current: mac, admitted: true, availability: current))
            }
        }
    }

    func testProviderRevalidationResumeAndSelectionBoundary() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let pane = Pane(navigation: navigation, macSource: source)
        var state = facts(scope)
        func publish(reset: Bool = false) throws -> UInt64? {
            let pair = try XCTUnwrap(
                pane.present(
                    from: scope, current: mac, admitted: true, availability: state,
                    resetProviderDraft: reset))
            return try frame(pair.body)["resumeProviderDraft"] as? UInt64
        }
        func validate(_ revision: UInt64) -> UInt64? {
            pane.validateProvider(
                "Docs", queryURL: "https://docs.test/%s", revision: revision, current: mac,
                admitted: true, availability: state)?.token
        }
        func resolve(_ data: Data) -> Pane.Effect? {
            pane.resolve(data, current: mac, admitted: true, availability: state)
        }
        XCTAssertNil(try publish())
        let first = try XCTUnwrap(validate(1))
        XCTAssertGreaterThan(first, 0)
        state = facts(scope, step: 2)
        XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: state))
        XCTAssertEqual(try publish(), 1)
        let second = try XCTUnwrap(validate(2))
        XCTAssertGreaterThan(second, first)
        XCTAssertNil(validate(1))
        guard case .body(.addProvider(let target, _)) = resolve(event(pane, "addProvider|\(second)"))
        else { return XCTFail() }
        XCTAssertEqual(target.selection, selected)
        XCTAssertEqual(target.engineRevision, 2)
        XCTAssertNil(resolve(event(pane, "select|1", picker: true)))
        XCTAssertEqual(try publish(), 2)
        XCTAssertNil(try publish(reset: true))
        let next = try XCTUnwrap(validate(pane.revision))
        guard case .picker(.select(let selection)) = resolve(event(pane, "select|1", picker: true))
        else { return XCTFail() }
        XCTAssertEqual(selection.profile, workspace.profiles[1].id)
        XCTAssertNil(resolve(event(pane, "addProvider|\(next)")))
        state = facts(scope, selection: selection)
        XCTAssertNil(try publish())
        XCTAssertEqual(resolve(event(pane, "manage|edit", picker: true)), .picker(.edit(selection)))
    }

    func testLateValidationAfterDenialErasesDraftEvenAfterConsumption() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let current = facts(scope)
        for consumed in [true, false] {
            for admitted in [true, false] {
                let pane = Pane(navigation: navigation, macSource: source)
                func publish() throws -> NSDictionary {
                    let pair = try XCTUnwrap(
                        pane.present(from: scope, current: mac, admitted: true, availability: current))
                    return try frame(pair.body)
                }
                XCTAssertNil(try publish()["resumeProviderDraft"])
                XCTAssertNotNil(try publish()["resumeProviderDraft"])
                let new = event(pane, "manage|new", picker: true)
                if consumed {
                    XCTAssertEqual(
                        pane.resolve(new, current: mac, admitted: true, availability: current),
                        .picker(.create(selected)))
                }
                XCTAssertNil(
                    pane.validateProvider(
                        "Docs", queryURL: "https://docs.test/%s", revision: 1, current: mac,
                        admitted: admitted, availability: admitted ? facts(scope, grants: []) : current))
                XCTAssertNil(pane.resolve(new, current: mac, admitted: true, availability: current))
                XCTAssertNil(try publish()["resumeProviderDraft"])
            }
        }
    }

    func testWindowsUsesLiveAccessForBothFrames() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let locked = AvenProfile(name: "Locked")
        let owner = try settingsProfileFixture(
            workspace, locked: locked, file: directory.appendingPathComponent("workspace.json"))
        let navigation = navigation(windows)
        let pane = Pane(navigation: navigation, owner: owner)
        let state = Pane.Availability(
            body: .windows(
                selection: selected,
                engine: .init(
                    selection: selected, revision: 1, ask: false, folder: nil, pages: false, customProviders: true)),
            accessible: [locked.id])
        func publish() throws -> (picker: Data, body: Data) {
            try XCTUnwrap(
                pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: state))
        }
        let pair = try publish()
        XCTAssertEqual(try frame(pair.picker)["profiles"] as? [String], ["Personal", "Personal"])
        XCTAssertEqual(try frame(pair.body)["style"] as? String, "windows")
        owner.protectedAccessChanged()
        XCTAssertNil(pane.resolve(event(pane, "ask|1"), current: windows, admitted: true, availability: state))
        XCTAssertNil(
            pane.resolve(
                event(pane, "manage|edit", picker: true), current: windows, admitted: true, availability: state))
        XCTAssertNil(try frame(publish().body)["resumeProviderDraft"])
        pane.retire()
        XCTAssertFalse(pane.isCurrent(current: windows, admitted: true, availability: state))
    }
}
