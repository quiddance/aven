import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge

final class DesktopEssentialIconTests: XCTestCase {
    private typealias Source = DesktopDynamicPreview.Source
    private func workspace() throws -> Workspace {
        var workspace = Workspace()
        var page = AvenTab(
            url: try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/#inbox/secret")), title: "Mail",
            pinned: true)
        page.essential = true
        page.faviconData = Data([10, 20, 30])
        let other = AvenTab(url: page.url, title: "Reading")
        workspace.spaces[0].tabs = [page, other]
        workspace.spaces[0].selectedTabID = other.id
        return workspace
    }

    private func owner(_ workspace: Workspace, protected: Bool = false) throws -> DesktopWorkspace {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try JSONEncoder().encode(workspace).write(to: file, options: .withoutOverwriting)
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        return try DesktopWorkspace(path: file.path, supportsProtection: protected)
    }

    private func metadata(_ icon: DesktopEssentialIcon) throws -> IntegrationData {
        let text = String(decoding: icon.metadata, as: UTF8.self)
        XCTAssertFalse(text.contains("mail.google.com"))
        XCTAssertFalse(text.contains("secret"))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: icon.metadata) as? IntegrationData)
        XCTAssertEqual(
            Set(frame.keys),
            ["version", "window", "space", "presentation", "tab", "revision", "style", "kind", "icon", "label", "help"])
        return frame
    }

    func testDisplayPriorityAndByteBounds() throws {
        let model = try workspace()
        var page = model.spaces[0].tabs[0]
        let state = DesktopSidebarState(windowID: UUID(), spaceID: model.selectedSpaceID)
        let source = Source(state: state, admitted: true, host: .mac)
        func check(_ kind: String, _ key: String = "") throws {
            let icon = try XCTUnwrap(
                DesktopEssentialIcon(
                    page: page, source: source, presentation: UUID(), revision: 1, previewAvailable: true))
            let frame = try metadata(icon)
            XCTAssertEqual(frame.string("kind"), kind)
            XCTAssertEqual(frame.string("icon"), key)
            XCTAssertEqual(frame.string("help"), "Mail")
            XCTAssertEqual(icon.image.count, kind == "favicon" ? page.faviconData?.count ?? 0 : 0)
        }
        page.faviconData = Data(repeating: 0, count: desktopFaviconByteLimit)
        try check("favicon")
        page.faviconData?.append(1)
        try check("globe")
        page.icon = "🌐"
        try check("emoji", "🌐")
        page.faviconData = Data([1])
        page.icon = SpaceSymbols.presets[0].symbol
        try check("preset", SpaceSymbols.presets[0].symbol)
        page.folioID = UUID()
        try check("folio")
    }

    func testCountAndIconRevisionsAreIndependentAndRetireTogether() throws {
        let model = try workspace()
        let owner = try owner(model)
        let profile = model.spaces[0].profileID
        let page = model.spaces[0].tabs[0]
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let token = try XCTUnwrap(binding.present(state)?.token)
        var source = Source(state: state, admitted: true, host: .windows)
        func icon(_ revision: UInt64) -> DesktopEssentialIcon? {
            binding.essentialIcon(source, presentation: token, tab: page.id, profile: profile, revision: revision)
        }
        XCTAssertNil(icon(0))
        XCTAssertNil(
            binding.essentialIcon(
                source, presentation: token, tab: model.spaces[0].tabs[1].id, profile: profile, revision: 1))
        let initial = try XCTUnwrap(icon(1))
        XCTAssertEqual(initial.image, page.faviconData)
        let frame = try metadata(initial)
        XCTAssertEqual(frame.string("label"), "Essential Mail")
        XCTAssertEqual(frame.string("help"), "")
        XCTAssertNotNil(binding.essentialCounts(source, presentation: token, revision: 10))
        XCTAssertNil(icon(1))
        XCTAssertNotNil(icon(2))
        XCTAssertNil(binding.essentialIcon(source, presentation: token, tab: page.id, profile: UUID(), revision: 3))
        XCTAssertNil(icon(3))
        source.admitted = false
        XCTAssertNil(icon(4))
        source.admitted = true
        XCTAssertNil(icon(4))
        let next = try XCTUnwrap(binding.present(state)?.token)
        XCTAssertNil(icon(5))
        try owner.mutate { $0.spaces[0].tabs[0].icon = "🌐" }
        XCTAssertNil(binding.essentialIcon(source, presentation: next, tab: page.id, profile: profile, revision: 1))
        let current = try XCTUnwrap(binding.present(state)?.token)
        let updated = try XCTUnwrap(
            binding.essentialIcon(source, presentation: current, tab: page.id, profile: profile, revision: 1))
        XCTAssertTrue(updated.image.isEmpty)
        XCTAssertEqual(try metadata(updated).string("kind"), "emoji")
        binding.retire()
        XCTAssertNil(binding.essentialIcon(source, presentation: current, tab: page.id, profile: profile, revision: 2))
    }

    // The simulated grant uses the same non-Windows backend as DesktopSidebarIntentTests.
    #if !os(Windows)
        func testLockedSpaceCannotDeliverStoredBytes() throws {
            var model = try workspace()
            model.version = 2
            model.spaces[0].protection = .init(method: .password)
            let owner = try owner(model, protected: true)
            try owner.enableProtection()
            let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
            let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
            let request = try owner.beginSpaceAuthentication(in: nil, space: state.spaceID)
            try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            let token = try XCTUnwrap(binding.present(state)?.token)
            try owner.lockProtectedSpace(state.spaceID)
            let input = Source(state: state, admitted: true, host: .mac)
            XCTAssertNil(
                binding.essentialIcon(
                    input, presentation: token, tab: model.spaces[0].tabs[0].id, profile: model.spaces[0].profileID,
                    revision: 1))
        }
    #endif
}
