import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopToastBindingTests: XCTestCase {
    private typealias Binding = DesktopToastBinding
    private let icon = "\u{F063}"

    private struct Frame: Decodable {
        let version: Int
        let window, token: UUID
        let revision: UInt64
        let message, icon: String
        let actionable: Bool

        func event(_ action: String) -> Data {
            Data("1|\(window)|\(revision)|\(token)|\(action)".utf8)
        }
    }

    private func fixture(protected: Bool = false) throws -> (DesktopWorkspace, Binding.Selection, UUID) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        workspace.spaces[0].tabs = [tab]
        if protected {
            workspace.version = 2
            workspace.spaces[0].protection = .init(method: .password)
        } else {
            workspace.spaces.append(AvenSpace(name: "Other", profileID: workspace.profiles[0].id))
        }
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path, supportsProtection: protected)
        let toast = AvenToast(message: "Opened tab in background", symbol: "plus.square.on.square", tabID: tab.id)
        return (owner, .init(generation: UUID(), space: workspace.selectedSpaceID, toast: toast), tab.id)
    }

    private func frame(_ binding: Binding) throws -> Frame {
        let data = try XCTUnwrap(binding.present(icon: icon))
        return try JSONDecoder().decode(Frame.self, from: data)
    }

    func testClearReservesARevisionAfterFailureAndDismissal() throws {
        let (owner, selection, _) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let binding = Binding(owner: owner, window: owner.primaryWindowID) { selection }
        let first = try frame(binding)
        XCTAssertNil(binding.present(icon: "invalid"))
        let clear = try XCTUnwrap(binding.clear())
        XCTAssertGreaterThan(clear, first.revision)
        XCTAssertNil(binding.pending)
        let fresh = try frame(binding)
        XCTAssertGreaterThan(fresh.revision, clear)
        XCTAssertNil(binding.resolve(first.event("dismiss")))
        XCTAssertEqual(binding.resolve(fresh.event("dismiss")), .dismiss)
        let next = try XCTUnwrap(binding.clear())
        XCTAssertGreaterThan(next, fresh.revision)
        XCTAssertGreaterThan(try frame(binding).revision, next)
    }

    func testOnlyPublicDisplayValuesAndExactSingleUseActions() throws {
        let (owner, selection, tab) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        var live = selection
        let binding = Binding(owner: owner, window: owner.primaryWindowID) { live }
        let bytes = try XCTUnwrap(binding.present(icon: icon))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "window", "revision", "token", "message", "icon", "actionable"])
        let first = try JSONDecoder().decode(Frame.self, from: bytes)
        XCTAssertEqual(first.version, 1)
        XCTAssertEqual(first.window, owner.primaryWindowID)
        XCTAssertEqual(object["window"] as? String, first.window.uuidString)
        XCTAssertEqual(object["token"] as? String, first.token.uuidString)
        XCTAssertEqual(first.message, selection.toast.message)
        XCTAssertEqual(first.icon, icon)
        XCTAssertTrue(first.actionable)
        XCTAssertNotEqual(first.token, tab)
        XCTAssertNotEqual(first.token, selection.toast.id)
        let click = first.event("activate")
        let text = String(decoding: click, as: UTF8.self)
        for invalid in [
            text + "|", text + "\0", text.replacingOccurrences(of: "|1|", with: "|01|"),
            text.replacingOccurrences(of: first.window.uuidString, with: UUID().uuidString),
            text.replacingOccurrences(of: first.token.uuidString, with: tab.uuidString),
        ] {
            XCTAssertNil(binding.resolve(Data(invalid.utf8)))
        }
        let timer = try XCTUnwrap(binding.pending)
        XCTAssertEqual(binding.resolve(click), .activate(tab))
        XCTAssertNil(binding.resolve(click))
        XCTAssertNil(binding.expire(timer))
        live.toast = AvenToast(message: "Copied", symbol: "link")
        let passive = try frame(binding)
        XCTAssertGreaterThan(passive.revision, first.revision)
        XCTAssertFalse(passive.actionable)
        XCTAssertNil(binding.resolve(passive.event("activate")))
        XCTAssertEqual(binding.resolve(passive.event("dismiss")), .dismiss)
        XCTAssertNil(binding.resolve(passive.event("dismiss")))
    }

    func testExpiryRestartsOnlyAfterLeavingBothAndNeverDismissesReplacement() throws {
        let (owner, selection, tab) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        var live = selection
        let binding = Binding(owner: owner, window: owner.primaryWindowID) { live }
        let first = try frame(binding)
        let early = try XCTUnwrap(binding.pending)
        XCTAssertEqual(early.delay, AvenToast.expiry)
        binding.hold(token: first.token, hovered: true, focused: false)
        XCTAssertNil(binding.pending)
        binding.hold(token: first.token, hovered: true, focused: true)
        binding.hold(token: first.token, hovered: false, focused: true)
        XCTAssertNil(binding.pending)
        binding.hold(token: first.token, hovered: false, focused: false)
        let restarted = try XCTUnwrap(binding.pending)
        XCTAssertNotEqual(early, restarted)
        XCTAssertNil(binding.expire(early))
        live.toast = AvenToast(message: selection.toast.message, symbol: selection.toast.symbol, tabID: tab)
        let replacement = try frame(binding)
        XCTAssertNotEqual(replacement.token, first.token)
        binding.hold(token: first.token, hovered: true, focused: true)
        let fresh = try XCTUnwrap(binding.pending)
        XCTAssertNil(binding.resolve(first.event("dismiss")))
        XCTAssertNil(binding.expire(restarted))
        XCTAssertEqual(binding.displayedToken, replacement.token)
        XCTAssertEqual(binding.expire(fresh), .dismiss)
        XCTAssertNil(binding.expire(fresh))
        XCTAssertNil(binding.resolve(replacement.event("activate")))
    }

    func testWirePresenceKeepsActionsAndRestartsOnlyOnFinalExit() throws {
        let (owner, selection, tab) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        var live = selection
        let binding = Binding(owner: owner, window: owner.primaryWindowID) { live }
        let first = try frame(binding)
        let original = try XCTUnwrap(binding.pending)
        for action in ["hold|1|0", "hold|1|1", "hold|0|1"] {
            XCTAssertNil(binding.resolve(first.event(action)))
            XCTAssertNil(binding.pending)
            XCTAssertEqual(binding.displayedToken, first.token)
        }
        XCTAssertNil(binding.expire(original))
        XCTAssertEqual(binding.resolve(first.event("activate")), .activate(tab))
        live.toast = AvenToast(message: "Copied", symbol: "link")
        let passive = try frame(binding)
        let timer = try XCTUnwrap(binding.pending)
        XCTAssertNil(binding.resolve(passive.event("hold|0|1")))
        XCTAssertNil(binding.pending)
        XCTAssertNil(binding.resolve(passive.event("hold|0|0")))
        let restarted = try XCTUnwrap(binding.pending)
        XCTAssertNotEqual(timer, restarted)
        XCTAssertNil(binding.resolve(passive.event("hold|0|0")))
        XCTAssertEqual(binding.pending, restarted)
        XCTAssertNil(binding.expire(timer))
        XCTAssertEqual(binding.resolve(passive.event("dismiss")), .dismiss)
        XCTAssertNil(binding.resolve(passive.event("hold|0|0")))
        XCTAssertNil(binding.pending)
    }

    func testWirePresenceRequiresExactEnvelopeAndLiveAuthority() throws {
        let (owner, selection, _) = try fixture()
        var live = selection
        let binding = Binding(owner: owner, window: owner.primaryWindowID) { live }
        let first = try frame(binding)
        let timer = try XCTUnwrap(binding.pending)
        for malformed in ["hold", "hold|1", "hold|2|0", "hold|0|2", "hold|01|0", "hold|1|0|", "hold|1|1\0"] {
            XCTAssertNil(binding.resolve(first.event(malformed)))
            XCTAssertEqual(binding.pending, timer)
        }
        let hover = String(decoding: first.event("hold|1|0"), as: UTF8.self)
        let wrongRevision = "1|\(first.window)|2|\(first.token)|hold|1|0"
        for stale in [
            wrongRevision,
            hover.replacingOccurrences(of: first.window.uuidString, with: UUID().uuidString),
            hover.replacingOccurrences(of: first.token.uuidString, with: UUID().uuidString),
            hover.replacingOccurrences(of: "|1|", with: "|01|"),
        ] {
            XCTAssertNil(binding.resolve(Data(stale.utf8)))
            XCTAssertEqual(binding.pending, timer)
        }
        XCTAssertNil(binding.resolve(first.event("hold|1|0")))
        live.toast = AvenToast(message: "Copied", symbol: "link")
        let next = try frame(binding)
        let replacement = try XCTUnwrap(binding.pending)
        XCTAssertNotEqual(timer, replacement)
        XCTAssertNil(binding.resolve(next.event("hold|1|1")))
        XCTAssertNil(binding.expire(replacement))
        XCTAssertNil(binding.resolve(first.event("hold|0|0")))
        XCTAssertNil(binding.pending)
        XCTAssertEqual(binding.displayedToken, next.token)
        XCTAssertNil(binding.resolve(next.event("hold|0|0")))
        let resumed = try XCTUnwrap(binding.pending)
        XCTAssertNil(binding.resolve(first.event("hold|1|1")))
        XCTAssertEqual(binding.pending, resumed)
        owner.protectedAccessChanged()
        XCTAssertNil(binding.resolve(next.event("hold|0|0")))
        XCTAssertNil(binding.displayedToken)
        XCTAssertNil(binding.pending)
        let fresh = try frame(binding)
        live.generation = UUID()
        XCTAssertNil(binding.resolve(fresh.event("hold|1|0")))
        XCTAssertNil(binding.displayedToken)
        withExtendedLifetime(owner) {}
    }

    func testLiveIdentityAccessAndClosingTabAreRevalidated() throws {
        let (owner, selection, tab) = try fixture()
        var live: Binding.Selection? = selection
        let binding = Binding(owner: owner, window: owner.primaryWindowID) { live }
        let first = try frame(binding)
        live?.generation = UUID()
        XCTAssertNil(binding.resolve(first.event("activate")))
        live = selection
        XCTAssertNil(binding.resolve(first.event("activate")))
        let timerFrame = try frame(binding)
        let timer = try XCTUnwrap(binding.pending)
        live?.toast = AvenToast(message: selection.toast.message, symbol: selection.toast.symbol, tabID: tab)
        XCTAssertNil(binding.expire(timer))
        XCTAssertNil(binding.displayedToken)
        XCTAssertNil(binding.resolve(timerFrame.event("dismiss")))
        let granted = try frame(binding)
        owner.protectedAccessChanged()
        XCTAssertNil(binding.resolve(granted.event("activate")))
        let admitted = try frame(binding)
        live = nil
        XCTAssertNil(binding.resolve(admitted.event("activate")))
        live = selection
        let closing = try frame(binding)
        _ = try owner.beginRegularTabClose(in: owner.primaryWindowID, tab: tab, page: UUID())
        XCTAssertNil(binding.resolve(closing.event("activate")))
        XCTAssertNil(binding.present(icon: icon))
    }

    func testChildSwitchAndReturnCloseAndWrongTarget() throws {
        let (owner, selection, _) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let binding = Binding(owner: owner, window: child.id) { selection }
        let first = try frame(binding)
        XCTAssertEqual(first.window, child.id)
        let other = try XCTUnwrap(owner.snapshot?.spaces.last)
        try owner.selectRegularWindow(id: child.id, action: Action.selectSpace.rawValue, target: other.id.uuidString)
        var wrong = selection
        wrong.space = other.id
        let peer = Binding(owner: owner, window: child.id) { wrong }
        XCTAssertNil(peer.present(icon: icon))
        try owner.selectRegularWindow(
            id: child.id, action: Action.selectSpace.rawValue, target: selection.space.uuidString)
        XCTAssertNil(binding.resolve(first.event("activate")))
        let next = try frame(binding)
        owner.closeRegularWindow(child.id)
        XCTAssertNil(binding.resolve(next.event("activate")))
        XCTAssertNil(binding.present(icon: icon))
    }

    func testInvalidFrameAndReentrantRetirementRevokeActions() throws {
        let (owner, selection, _) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        var live = selection
        var onRead: (() -> Void)?
        let binding = Binding(owner: owner, window: owner.primaryWindowID) {
            onRead?()
            return live
        }
        let first = try frame(binding)
        for invalid in ["", "A", "\u{E000}\u{FE0F}", "\u{F900}"] {
            XCTAssertNil(binding.present(icon: invalid))
        }
        XCTAssertNil(binding.resolve(first.event("activate")))
        for invalid in ["", " ", "Line\nBreak", "Nul\0", String(repeating: "x", count: 1 << 20)] {
            live.toast = AvenToast(message: invalid, symbol: "link")
            XCTAssertNil(binding.present(icon: icon))
        }
        live = selection
        let click = try frame(binding).event("activate")
        onRead = {
            XCTAssertNil(binding.resolve(click))
            binding.retire()
        }
        defer { onRead = nil }
        XCTAssertNil(binding.resolve(click))
        XCTAssertNil(binding.pending)
    }

    #if !os(Windows)
        func testProtectedSpaceRemainsIneligibleAfterGrant() throws {
            let (owner, selection, _) = try fixture(protected: true)
            try owner.enableProtection()
            let binding = Binding(owner: owner, window: owner.primaryWindowID) { selection }
            XCTAssertNil(binding.present(icon: icon))
            let request = try owner.beginSpaceAuthentication(in: nil, space: selection.space)
            try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            XCTAssertNil(binding.present(icon: icon))
            withExtendedLifetime(owner) {}
        }
    #endif
}
