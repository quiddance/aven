import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopGlanceHeaderTests: XCTestCase {
    private typealias Header = DesktopGlanceHeader
    private let store = UUID(), window = UUID(), page = UUID(), glance = UUID(), generation = UUID()
    private let url = URL(string: "https://glance.invalid:8080/private-path?private-query#private-fragment")!

    private func mac(_ model: Workspace) -> Header.Source {
        let scope = DesktopSpaceAccess.Scope(window: window, space: model.selectedSpaceID, generation: generation)
        return .init(
            promotion: .init(
                scope: scope, admitted: true,
                availability: .macOS(
                    source: store, revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id))),
                glance: glance, page: page, profile: model.spaces[0].profileID, url: url, navigation: 1, enabled: true),
            security: .secure, canEdit: true, prompt: false)
    }

    private func header(_ current: Header.Source) -> Header {
        Header(scope: current.promotion.scope, macSource: store, glance: glance, page: page)
    }

    private func present(_ header: Header, _ current: Header.Source, profile: String, insecure: Bool = false) throws
        -> Data
    {
        let frame = try XCTUnwrap(header.present(current))
        let text = String(decoding: frame, as: UTF8.self)
        let live = current.promotion
        for id in [live.page, live.glance, live.profile, live.scope.space, live.scope.generation, store] {
            XCTAssertFalse(text.contains(id.uuidString))
        }
        for secret in [":8080", "private-path", "private-query", "private-fragment", "Private title"] {
            XCTAssertFalse(text.contains(secret))
        }
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        XCTAssertEqual(fields["profile"] as? String, profile)
        XCTAssertEqual(fields["canEdit"] as? Bool, current.canEdit)
        let menu = try XCTUnwrap(fields["promotion"] as? NSDictionary)
        XCTAssertEqual(menu["session"] as? String, header.session.uuidString)
        XCTAssertEqual(menu["revision"] as? UInt64, header.revision)
        let address = try XCTUnwrap(fields["address"] as? NSDictionary)
        let token = try XCTUnwrap(address["token"] as? String)
        XCTAssertEqual(
            address,
            [
                "version": 1, "window": live.scope.window.uuidString, "token": token, "label": "glance.invalid",
                "hint": insecure ? "Connection is not secure" : "",
            ])
        return Data("1|\(live.scope.window.uuidString)|\(token)|edit-current".utf8)
    }

    private func promote(_ header: Header) -> Data {
        Data("1|\(header.session.uuidString)|\(header.revision)|primary".utf8)
    }

    func testBothActionsConsumeOneOpeningAndRespectIndependentAvailability() throws {
        var model = Workspace()
        model.profiles[0].name = "Test"
        var current = mac(model)
        current.promotion.enabled = false
        let first = header(current)
        let edit = try present(first, current, profile: "Test")
        XCTAssertNil(first.resolve(promote(first), current: current))
        XCTAssertNil(first.resolve(edit + Data([0]), current: current))
        XCTAssertEqual(first.resolve(edit, current: current), .edit(glance: glance, page: page))
        XCTAssertNil(first.resolve(edit, current: current))
        XCTAssertNil(first.present(current))

        current.promotion.enabled = true
        current.security = .warning
        for editable in [false, true] {
            current.canEdit = editable
            let fresh = header(current)
            let second = try present(fresh, current, profile: "Test", insecure: true)
            XCTAssertNil(fresh.resolve(edit, current: current))
            if !editable { XCTAssertNil(fresh.resolve(second, current: current)) }
            XCTAssertEqual(
                fresh.resolve(promote(fresh), current: current),
                .promote(.adopt(glance: glance, page: page, space: model.selectedSpaceID)))
            XCTAssertNil(fresh.resolve(second, current: current))
        }
    }

    func testStalePermissionPromptSecurityOrProfileRetiresEntireHeader() throws {
        var model = Workspace()
        let current = mac(model)
        let profile = model.profiles[0].name
        model.profiles[0].name = "Renamed"
        var changes = [mac(model)]
        let edits: [(inout Header.Source) -> Void] = [
            { $0.prompt = true }, { $0.security = .unknown }, { $0.canEdit = false },
            { $0.promotion.admitted = false }, { $0.promotion.page = UUID() }, { $0.promotion.navigation += 1 },
        ]
        for edit in edits {
            var changed = current
            edit(&changed)
            changes.append(changed)
        }
        for changed in changes {
            for address in [true, false] {
                let opening = header(current)
                let edit = try present(opening, current, profile: profile)
                XCTAssertNil(opening.resolve(address ? edit : promote(opening), current: changed))
                XCTAssertNil(opening.resolve(edit, current: current))
                XCTAssertNil(opening.resolve(promote(opening), current: current))
            }
        }
        var pending = current
        pending.prompt = true
        XCTAssertNil(header(pending).present(pending))
        model.profiles[0].name = "invalid\nname"
        XCTAssertNil(header(mac(model)).present(mac(model)))
    }

    func testWindowsCommittedHostAndLivePageRevalidation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var model = Workspace()
        model.profiles[0].name = "Test"
        let owner = try settingsProfileFixture(model, locked: AvenProfile(name: "Locked"), file: file)
        let profile = model.spaces[0].profileID
        let id = try XCTUnwrap(owner.beginGlance(from: nil, profile: profile, page: page, independent: true))
        let navigation = DesktopGlances.Page(url: url, title: "Private title")
        XCTAssertTrue(owner.glances.update(id, page: page, navigation: navigation))
        let scope = DesktopSpaceAccess.Scope(
            window: owner.primaryWindowID, space: model.selectedSpaceID, generation: generation)
        let current = Header.Source(
            promotion: .init(
                scope: scope, admitted: true, availability: .windows, glance: id, page: page,
                profile: profile, url: url, navigation: 1, enabled: true),
            security: .dangerous, canEdit: true, prompt: false)
        let opening = Header(scope: scope, owner: owner, glance: id, page: page)
        let edit = try present(opening, current, profile: "Test", insecure: true)
        XCTAssertTrue(owner.glances.update(id, page: page, navigation: navigation))
        XCTAssertNil(opening.resolve(edit, current: current))
        XCTAssertNil(opening.resolve(promote(opening), current: current))
    }
}
