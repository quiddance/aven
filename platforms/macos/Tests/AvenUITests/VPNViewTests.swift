import AppKit
import SwiftUI
import XCTest
@testable import AvenKit
@testable import AvenUI

private actor VPNViewCredentials: VPNCredentialStorage {
    let record: VPNStoredLogin
    init(_ connection: VPNConnection) {
        record = VPNStoredLogin(
            scope: VPNCredentialScope(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "{}"),
            login: VPNLogin(username: "fixture-user", password: "dummy-password"))
    }
    func read(_ connectionID: UUID) -> VPNStoredLogin? { record }
    func save(_ login: VPNLogin, connectionID: UUID, scope: VPNCredentialScope) {}
    func remove(_ connectionID: UUID) {}
}

@MainActor
final class VPNViewTests: XCTestCase {
    func testPageVPNButtonOnlyOccupiesSpaceWhenVPNIsEnabledForItsOwnSpace() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let vpn = store.spaceVPN, space = store.space.id
        let host = NSHostingView(rootView: VPNButton(store: store, vpn: vpn, spaceID: space))
        XCTAssertEqual(host.fittingSize, .zero)
        vpn.setSettings(.init(enabled: true), for: space)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(host.fittingSize, NSSize(width: 36, height: 36))
        let other = UUID()
        let otherHost = NSHostingView(rootView: VPNButton(store: store, vpn: vpn, spaceID: other))
        XCTAssertEqual(otherHost.fittingSize, .zero)
        vpn.setSettings(.init(enabled: false), for: space)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(host.fittingSize, .zero)
    }

    func testConnectionAndSpaceControlsRenderInBothAppearances() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let vpn = store.spaceVPN
        let connection = VPNConnection(name: "Company network", gateway: "https://vpn.example.invalid/team")
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: store.space.id)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            try await render(
                AnyView(VPNConnectionEditor(vpn: vpn, connection: connection)), scheme: scheme,
                size: NSSize(width: 440, height: 720), name: "connection-\(name)")
            try await render(
                AnyView(SpaceVPNControls(store: store, vpn: vpn, spaceID: store.space.id)), scheme: scheme,
                size: NSSize(width: 340, height: 430), name: "space-\(name)")
            vpn.saveConnection(VPNConnection())
            try await render(
                AnyView(VPNConnectionEditor(vpn: vpn, connection: connection)), scheme: scheme,
                size: NSSize(width: 440, height: 720), name: "connection-error-\(name)")
            vpn.clearError()
            var advanced = connection
            advanced.gateway = "https://vpn.example.invalid/organization/team/long-connection-address"
            advanced.disableUDP = true
            advanced.keepAlive = true
            try await render(
                AnyView(VPNConnectionEditor(vpn: vpn, connection: advanced)), scheme: scheme,
                size: NSSize(width: 440, height: 720), name: "connection-advanced-\(name)")
            try await render(
                AnyView(VPNConnectionEditor(vpn: vpn, connection: VPNConnection())), scheme: scheme,
                size: NSSize(width: 440, height: 720), name: "connection-new-\(name)")
            let fields: [SpaceVPN.Authentication.Field] = [
                .init(
                    name: "realm", label: "Group", secret: false,
                    choices: [.init(value: "employees", label: "Employees")], value: "employees"),
                .init(name: "username", label: "Username", secret: false, choices: [], value: ""),
                .init(name: "password", label: "Password", secret: true, choices: [], value: ""),
                .init(name: "otp", label: "Verification code", secret: true, choices: [], value: ""),
            ]
            let form = SpaceVPN.Authentication(
                spaceID: store.space.id, connectionName: connection.name,
                gateway: connection.gateway, message: "Enter your company login and verification code.", error: nil,
                fields: fields, requestID: 1, generation: 1,
                scope: .init(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "employees"),
                usernameField: "username", passwordField: "password")
            try await render(
                AnyView(VPNAuthenticationFields(vpn: vpn, form: form).padding(16)), scheme: scheme,
                size: NSSize(width: 340, height: 600), name: "authentication-\(name)")
        }
    }

    func testStoredLoginEditorRendersWithoutShowingAWindow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let connection = VPNConnection(
            name: "Company network", gateway: "https://vpn.example.invalid/team", rememberLogin: true)
        store.spaceVPN.credentials = VPNViewCredentials(connection)
        store.spaceVPN.saveConnection(connection)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            try await render(
                AnyView(VPNConnectionEditor(vpn: store.spaceVPN, connection: connection)),
                scheme: scheme, size: NSSize(width: 440, height: 720), name: "connection-saved-\(name)")
        }
    }

    func testStatusRowKeepsTheVPNControlFixedBesideTheLoader() async throws {
        for width: CGFloat in [180, 320] {
            var frames: [CGRect] = []
            for loading in [false, true] {
                var frame: CGRect?
                let row = PageStatusControls(loading: loading, progress: 0.45) {
                    VPNIndicator(status: .connected)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.onAppear { frame = geometry.frame(in: .named("status-fixture")) }
                            }
                        }
                }
                let host = NSHostingView(
                    rootView: Color.black.overlay(alignment: .topTrailing) { row }
                        .coordinateSpace(name: "status-fixture"))
                host.frame = CGRect(x: 0, y: 0, width: width, height: 160)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView = host; window.orderBack(nil)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                let actual = try XCTUnwrap(frame)
                XCTAssertEqual(actual.size, CGSize(width: 36, height: 36))
                XCTAssertEqual(actual.maxX, width - 16, accuracy: 0.5)
                XCTAssertEqual(actual.minY, 16, accuracy: 0.5)
                if loading { XCTAssertGreaterThanOrEqual(actual.minX - 8 - 36, 16) }
                frames.append(actual)
                window.contentView = nil; window.close()
            }
            XCTAssertEqual(frames[0], frames[1], "Loading must not move the VPN control")
        }
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            try await render(
                AnyView(
                    HStack(spacing: 16) {
                        ForEach(0..<4) { index in
                            VPNIndicator(
                                status: [.off, .connected, .connecting, .blocked("Connection unavailable")][index]
                            )
                            .background(Color(nsColor: .windowBackgroundColor), in: Circle())
                            .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                        }
                    }.padding(16)), scheme: scheme, size: NSSize(width: 240, height: 80), name: "indicators-\(name)")
        }
    }

    func testCompleteSignInPanelRendersWithShortAndLongForms() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let vpn = store.spaceVPN
        let connection = VPNConnection(name: "Company VPN", gateway: "https://vpn.example.invalid:444")
        vpn.saveConnection(connection)
        vpn.setSettings(.init(enabled: true, connectionID: connection.id), for: store.space.id)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for challenge in [false, true] {
                var fields: [SpaceVPN.Authentication.Field] = [
                    .init(name: "username", label: "Username:", secret: false, choices: [], value: "demo.user"),
                    .init(name: "password", label: "Password:", secret: true, choices: [], value: "dummy-only"),
                ]
                if challenge {
                    fields.append(.init(name: "otp", label: "Verification code", secret: true, choices: [], value: ""))
                }
                let form = SpaceVPN.Authentication(
                    spaceID: store.space.id, connectionName: connection.name,
                    gateway: connection.gateway,
                    message: "Please enter your username and password.",
                    error: challenge ? "The verification code was not accepted. Try another code." : nil,
                    fields: fields, requestID: 1, generation: 1,
                    scope: .init(gateway: connection.gateway, vpnProtocol: "anyconnect", realm: "employees"),
                    usernameField: "username", passwordField: "password")
                try await render(
                    AnyView(
                        SpaceVPNControls(store: store, vpn: vpn, spaceID: store.space.id)
                            .content(authentication: form)), scheme: scheme,
                    size: NSSize(width: 340, height: challenge ? 650 : 540),
                    name: "panel-signin-\(challenge)-\(name)")
                if !challenge {
                    try await render(
                        AnyView(VPNAuthenticationFields(vpn: vpn, form: form).padding(16)),
                        scheme: scheme, size: NSSize(width: 340, height: 440), name: "signin-\(name)")
                }
            }
        }
    }
    private func render(_ view: AnyView, scheme: ColorScheme, size: NSSize, name: String) async throws {
        let host = NSHostingView(
            rootView: view.frame(width: size.width, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                .environment(
                    \.colorScheme, scheme
                ).background(Color(nsColor: .windowBackgroundColor)))
        let natural = host.fittingSize
        XCTAssertLessThanOrEqual(natural.height, size.height, "\(name) must fit without clipping")
        XCTAssertLessThanOrEqual(natural.width, size.width, "\(name) must fit horizontally")
        host.frame = NSRect(origin: .zero, size: NSSize(width: size.width, height: ceil(natural.height)))
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(NSApplication.shared.isActive)
        XCTAssertLessThanOrEqual(host.fittingSize.height, size.height, "\(name) must fit without clipping")
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let path = ProcessInfo.processInfo.environment["AVEN_VPN_RENDERS"] {
            let url = URL(fileURLWithPath: path).appendingPathComponent(name + ".png")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        }
    }
}
