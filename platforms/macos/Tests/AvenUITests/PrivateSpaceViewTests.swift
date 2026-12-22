import AppKit
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class PrivateSpaceViewTests: XCTestCase {
    @MainActor
    func testLockParksPrivateQuickViewAndUnlockResumesItsPage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let access = PrivateSpaces(
            deviceAvailable: { true })
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), privateSpaces: access)
        var protected = store.workspace
        protected.spaces[0].protection = .init(method: .deviceOwner, storageVersion: 2)
        protected.version = 3; store.workspace = protected
        let space = store.space
        let enabled = await access.unlock(space, secret: "", preparing: { _ in space.protection })
        XCTAssertTrue(enabled)
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown(); store.shutdown() }
        store.navigate("https://example.test/private-source")
        let source = try XCTUnwrap(store.selectedTab?.id)
        coordinator.open(try XCTUnwrap(URL(string: "https://example.test/private-preview")), asQuickView: true)
        let session = try XCTUnwrap(coordinator.quickView)
        XCTAssertEqual(session.sourceID, source)
        let page = QuickViewTestPage(session.id.uuidString)
        page.url = session.record.url
        session.page = page
        access.lockAll()
        XCTAssertTrue(page.accessLocked)
        XCTAssertNil(coordinator.quickView)
        XCTAssertTrue(coordinator.sessions[session.id] === session)
        let accepted = await access.unlock(space, secret: "", preparing: { _ in space.protection })
        XCTAssertTrue(accepted)
        XCTAssertFalse(page.accessLocked)
        XCTAssertEqual(store.selectedTab?.id, source)
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertTrue(session.page === page)
        XCTAssertEqual(page.loadCount, 0)
    }

    @MainActor
    func testLockedSpaceAuthenticationFollowsSidebarVisibility() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        try store.completeOnboarding()
        store.workspace.spaces[0].protection = .init(method: .password, storageVersion: 2)
        store.workspace.version = 3
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for side in [SidebarPosition.left, .right] {
                store.workspace.sidebarPosition = side
                for size in [NSSize(width: 900, height: 700), NSSize(width: 560, height: 520)] {
                    for sidebarVisible in [true, false] {
                        store.workspace.sidebarVisible = sidebarVisible
                        try await render(
                            AnyView(AvenView(store: store)), scheme: scheme, size: size,
                            name: "locked-browser-\(side)-\(sidebarVisible)-\(Int(size.width))-\(name)",
                            checking: { host in
                                let fields = self.secureFields(in: host)
                                XCTAssertEqual(fields.count, 1, "Only the visible unlock surface may contain input")
                                let field = try XCTUnwrap(fields.first)
                                let bounds = field.convert(field.bounds, to: host)
                                if !sidebarVisible {
                                    XCTAssertEqual(bounds.midX, size.width / 2, accuracy: 2)
                                } else if side == .left {
                                    XCTAssertLessThanOrEqual(bounds.maxX, 326)
                                } else {
                                    XCTAssertGreaterThanOrEqual(bounds.minX, size.width - 326)
                                }
                                XCTAssertGreaterThanOrEqual(bounds.minY, 48)
                                XCTAssertLessThanOrEqual(bounds.maxY, size.height - 48)
                            })
                    }
                }
            }
        }
    }

    @MainActor
    func testSwipePreviewUsesItsOwnProtectionAndCannotAuthenticateAnotherSpace() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let profile = AvenProfile(name: "Fixture")
        var locked = AvenSpace(name: "Private fixture", profileID: profile.id)
        locked.protection = .init(method: .password, storageVersion: 2)
        store.workspace.profiles.append(profile); store.workspace.spaces.append(locked); store.workspace.version = 3
        try await render(
            AnyView(PrivateSpaceLockView(store: store, spaceID: locked.id)), scheme: .dark,
            size: NSSize(width: 256, height: 400), name: "inactive-locked-pane",
            checking: { host in
                let fields = self.secureFields(in: host)
                XCTAssertEqual(fields.count, 1, "The preview must use its own password protection")
                XCTAssertFalse(try XCTUnwrap(fields.first).isEnabled)
                XCTAssertNil(store.privateSpaces.pendingSpace)
            })
    }

    @MainActor
    private func secureFields(in view: NSView) -> [NSSecureTextField] {
        (view as? NSSecureTextField).map { [$0] } ?? view.subviews.flatMap { secureFields(in: $0) }
    }

    @MainActor
    func testProtectionSettingsDoNotRenderGuessedPasswordControlsWhileLoadingOrUnavailable() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for method in [SpaceProtection.deviceOwner, .password] {
            store.workspace.spaces[0].protection = .init(method: method, storageVersion: 2)
            store.workspace.version = 3
            let host = NSHostingView(rootView: SpaceProtectionSheet(store: store, spaceID: store.space.id))
            host.frame = NSRect(x: 0, y: 0, width: 440, height: 620)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = host
            defer { window.contentView = nil; window.close() }
            window.orderFront(nil); host.layoutSubtreeIfNeeded()
            XCTAssertTrue(secureFields(in: host).isEmpty, "The first frame must not guess the vault configuration")
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(secureFields(in: host).isEmpty, "A failed read must not expose editable guessed settings")
        }
    }

    @MainActor
    func testPortableConsentRequiresOptInAndExactConfirmation() {
        var choice = PortablePasswordConsent()
        let secret = "long enough café"
        XCTAssertFalse(choice.accepted)
        XCTAssertFalse(choice.allows(.password, secret, secret))
        XCTAssertTrue(choice.allows(.password, secret, secret, existing: true))
        choice.accepted = true
        XCTAssertFalse(choice.allows(.password, secret, secret.decomposedStringWithCanonicalMapping))
        XCTAssertFalse(choice.allows(.password, "123456789012", "123456789012"))
        XCTAssertFalse(choice.allows(.deviceOwner, secret, secret))
        XCTAssertTrue(choice.allows(.password, secret, secret))
    }

    @MainActor
    func testLockAndSetupRenderInBothAppearances() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let access = PrivateSpaces(
            deviceAvailable: { false })
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), privateSpaces: access)
        defer { store.shutdown() }
        var protected = store.workspace
        protected.spaces[0].protection = .init(method: .password, storageVersion: 2)
        protected.version = 3
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            try await render(
                AnyView(
                    SpaceProtectionFields(
                        method: .constant(.password), secret: .constant(""), confirmation: .constant(""),
                        passwordFallback: .constant(false), portable: true, consent: .constant(false),
                        supportsHardwareBinding: false, supportsDeviceAuthentication: false,
                        busy: false, submit: {}
                    ).padding(20)),
                scheme: scheme, size: NSSize(width: 440, height: 620),
                name: "portable-password-\(name)",
                checking: { host in
                    XCTAssertEqual(self.secureFields(in: host).count, 2)
                })
            for fallback in [false, true] {
                try await render(
                    AnyView(
                        SpaceProtectionFields(
                            method: .constant(.deviceOwner), secret: .constant(""), confirmation: .constant(""),
                            passwordFallback: .constant(fallback), consent: .constant(false),
                            supportsDeviceAuthentication: true,
                            busy: false, submit: {}
                        ).padding(20)),
                    scheme: scheme, size: NSSize(width: 440, height: 620),
                    name: "mac-\(fallback ? "fallback" : "only")-\(name)")
            }
            store.workspace = protected
            try await render(
                AnyView(PrivateSpaceLockView(store: store)), scheme: scheme, size: NSSize(width: 360, height: 520),
                name: "lock-\(name)")
            try await render(
                AnyView(SpaceRecoverySheet(store: store, spaceID: store.space.id)), scheme: scheme,
                size: NSSize(width: 440, height: 620), name: "recovery-\(name)")
            try await render(
                AnyView(SpaceProtectionSheet(store: store, spaceID: store.space.id)), scheme: scheme,
                size: NSSize(width: 440, height: 640), name: "change-\(name)")
            var regular = protected
            regular.spaces[0].protection = nil
            regular.version = 1
            store.workspace = regular
            try await render(
                AnyView(SpaceProtectionSheet(store: store, spaceID: store.space.id)), scheme: scheme,
                size: NSSize(width: 440, height: 720), name: "setup-\(name)")
        }
    }

    @MainActor
    private func render(
        _ view: AnyView, scheme: ColorScheme, size: NSSize, name: String,
        checking: ((NSView) throws -> Void)? = nil
    ) async throws {
        let host = NSHostingView(
            rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading)
                .environment(\.colorScheme, scheme).background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(host.fittingSize.height, size.height, "\(name) must fit without clipping")
        try checking?(host)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        XCTAssertEqual(bitmap.pixelsHigh * Int(size.width), bitmap.pixelsWide * Int(size.height))
        if let output = ProcessInfo.processInfo.environment["AVEN_PRIVATE_SPACE_RENDERS"] {
            let url = URL(fileURLWithPath: output).appendingPathComponent("\(name).png")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        }
    }
}
