import AppKit
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class SpaceCreationViewTests: XCTestCase {
    @MainActor
    func testCreationCardsRenderOffscreenWithoutChangingWorkspaceOrNetwork() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let access = PrivateSpaces(deviceAvailable: { true })
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), privateSpaces: access)
        defer { store.shutdown() }
        let original = store.workspace
        let network = store.spaceVPN.settings(for: store.space.id)
        for (appearance, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for privateSpace in [false, true] {
                let name = (privateSpace ? "private" : "space") + "-" + appearance
                try await render(
                    SpaceSettings(kind: .space, store: store, spaceID: store.space.id, privateSpace: privateSpace),
                    size: NSSize(width: 460, height: 620), scheme: scheme, name: name)
            }
            try await render(
                ProfileEditor(
                    profile: nil, dismiss: {},
                    save: { _, _ in
                        XCTFail("Render cannot save"); return false
                    }),
                size: NSSize(width: 460, height: 540), scheme: scheme, name: "profile-" + appearance)
            try await render(
                ProfileEditor(
                    profile: AvenProfile(name: "A long profile name for a narrow window", icon: "🧑🏽‍💻"),
                    dismiss: {}, save: { _, _ in false }), size: NSSize(width: 320, height: 400), scheme: scheme,
                name: "profile-small-" + appearance)
            let newProfile = AvenProfile(name: "Company", icon: "briefcase.fill")
            try await render(
                SpaceProfilePicker(
                    profiles: store.workspace.profiles,
                    profileID: .constant(newProfile.id), newProfile: .constant(newProfile), submit: {}
                ).padding(24)
                    .background(Color(nsColor: .windowBackgroundColor)),
                size: NSSize(width: 460, height: 280), scheme: scheme, name: "new-profile-option-" + appearance)
            try await render(
                SpaceCreationVPN(vpn: store.spaceVPN, settings: .constant(.init(enabled: true))).padding(24)
                    .background(Color(nsColor: .windowBackgroundColor)),
                size: NSSize(width: 412, height: 260), scheme: scheme, name: "vpn-" + appearance)
        }
        XCTAssertEqual(store.workspace, original)
        XCTAssertEqual(store.spaceVPN.settings(for: store.space.id), network)
        XCTAssertNil(access.pendingSpace)
    }

    @MainActor
    private func render<Content: View>(_ view: Content, size: NSSize, scheme: ColorScheme, name: String) async throws {
        _ = NSApplication.shared
        let windows = NSApp.windows.filter(\.isVisible).map(\.windowNumber)
        let host = NSHostingView(
            rootView: view.environment(\.colorScheme, scheme))
        host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(host.window)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        XCTAssertEqual(NSApp.windows.filter(\.isVisible).map(\.windowNumber), windows)
        if let output = ProcessInfo.processInfo.environment["AVEN_CREATION_RENDERS"] {
            let url = URL(fileURLWithPath: output).appendingPathComponent(name + ".png")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        }
    }
}
