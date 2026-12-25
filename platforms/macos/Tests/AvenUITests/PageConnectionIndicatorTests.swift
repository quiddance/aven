import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
final class PageConnectionIndicatorTests: XCTestCase {
    private func indicator(_ address: String, _ security: PageSecurity, certificate: Bool = false)
        -> PageConnectionIndicator
    {
        var presentation = PageActionPresentation()
        presentation.tabURL = URL(string: address)
        presentation.pageURL = presentation.tabURL
        presentation.security = security
        presentation.hasCertificate = certificate
        return PageConnectionIndicator(presentation: presentation) {}
    }

    func testSecureLockAndCertificateAvailabilityAreIndependent() {
        let secure = indicator("https://example.test", .secure)
        XCTAssertEqual(secure.symbol, "connection.secure")
        XCTAssertEqual(secure.title, "Connection is secure")
        XCTAssertTrue(secure.detail.contains("encrypted"))
        XCTAssertFalse(secure.canInspect)
        XCTAssertTrue(indicator("https://example.test", .secure, certificate: true).canInspect)
        let pending = indicator("https://example.test", .unknown)
        XCTAssertEqual(pending.symbol, "info.circle")
        XCTAssertFalse(pending.canInspect)
    }

    func testHTTPAndWarningsNeverShowASecureLock() {
        for state in [PageSecurity.unknown, .warning, .secure] {
            let http = indicator("http://example.test", state, certificate: true)
            XCTAssertEqual(http.symbol, "connection.insecure")
            XCTAssertEqual(http.title, "Connection is not secure")
            XCTAssertTrue(http.detail.contains("sensitive"))
            XCTAssertFalse(http.canInspect)
        }
        let warning = indicator("https://example.test", .warning, certificate: true)
        XCTAssertEqual(warning.symbol, "exclamationmark.triangle")
        XCTAssertTrue(warning.canInspect)
        let dangerous = indicator("https://example.test", .dangerous, certificate: true)
        XCTAssertEqual(dangerous.symbol, "exclamationmark.triangle.fill")
        XCTAssertEqual(dangerous.title, "Connection is dangerous")
        XCTAssertTrue(dangerous.canInspect)
    }

    func testConnectionArtworkIsDistinctFromVPNAndShowsTheKeyholeAndSlash() throws {
        let bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        let secure = try XCTUnwrap(AvenIconCatalog.commands(for: "connection.secure"))
        let insecure = try XCTUnwrap(AvenIconCatalog.commands(for: "connection.insecure"))
        XCTAssertNotEqual(secure, AvenIconCatalog.commands(for: "lock.shield"))
        XCTAssertNotEqual(insecure, AvenIconCatalog.commands(for: "lock.open.fill"))
        let lock = AvenIconShape(commands: secure).path(in: bounds)
        let slashed = AvenIconShape(commands: insecure).path(in: bounds)
        XCTAssertTrue(lock.contains(CGPoint(x: 8, y: 15)))
        XCTAssertFalse(lock.contains(CGPoint(x: 12, y: 15)))
        XCTAssertFalse(lock.contains(CGPoint(x: 3, y: 3)))
        XCTAssertTrue(slashed.contains(CGPoint(x: 3, y: 3)))
        XCTAssertTrue(slashed.contains(CGPoint(x: 21, y: 21)))
        XCTAssertFalse(slashed.contains(CGPoint(x: 12, y: 15)))
    }

    func testInternalAndUnavailablePagesRemainNeutral() {
        let internalPage = indicator("chrome://settings", .unknown)
        XCTAssertEqual(internalPage.symbol, "info.circle")
        XCTAssertEqual(internalPage.title, "Aven internal page")
        XCTAssertEqual(internalPage.detail, "")
        XCTAssertEqual(indicator("about:blank", .unknown).title, "Connection information unavailable")
    }

    func testLongHostKeepsTheSecureLockInTheHeader() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://long-subdomain-for-the-page-actions-header.example.test")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        page.url = tab.url
        page.connectionSecurity = .secure
        page.hasCertificate = true
        store.pages[tab.id] = page
        for scheme in [ColorScheme.light, .dark] {
            let host = NSHostingView(
                rootView: PageActions(store: store, confirmPlayback: { _ in }, dismiss: {})
                    .environment(\.colorScheme, scheme)
                    .transaction { $0.disablesAnimations = true }
                    .background(scheme == .dark ? Color.black : .white))
            XCTAssertEqual(host.fittingSize.width, 304)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = image.pixelsWide / 304
            let greenRows = (0..<image.pixelsHigh).filter { y in
                (258 * scale..<290 * scale).contains { x in
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return color.greenComponent - max(color.redComponent, color.blueComponent) > 0.2
                }
            }
            XCTAssertFalse(greenRows.isEmpty)
            XCTAssertTrue(greenRows.allSatisfy { $0 < 52 * scale })
        }
    }

    func testPlaybackControlsKeepRecoveryInsideTheDisclosure() throws {
        for (name, webKit, signedOut) in [
            ("standard", false, false), ("streaming", true, false), ("paused", true, true),
        ] {
            for scheme in [ColorScheme.light, .dark] {
                var summaryHeight: CGFloat = 0
                for expanded in [false, true] {
                    let panel = PlaybackControls(
                        expanded: expanded, webKit: webKit, restriction: nil,
                        coverage: webKit ? .excluded : nil, canAutofill: true, canReopen: webKit,
                        signedOut: signedOut, switchEngine: { XCTFail() }, reopen: { XCTFail() },
                        allowSignIn: { XCTFail() })
                    let host = NSHostingView(
                        rootView: panel.font(.system(size: 13)).padding(14).frame(width: 304)
                            .environment(\.colorScheme, scheme)
                            .background(scheme == .light ? Color.white : Color(white: 0.1)))
                    let size = host.fittingSize
                    XCTAssertEqual(size.width, 304)
                    if expanded {
                        XCTAssertGreaterThan(size.height, summaryHeight)
                    } else {
                        summaryHeight = size.height
                        XCTAssertLessThanOrEqual(size.height, 80)
                    }
                    if let directory = ProcessInfo.processInfo.environment["AVEN_MEDIA_RENDERS"] {
                        host.frame = NSRect(origin: .zero, size: size)
                        host.layoutSubtreeIfNeeded()
                        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                        host.cacheDisplay(in: host.bounds, to: image)
                        let url = URL(fileURLWithPath: directory)
                            .appendingPathComponent("video-\(name)-\(scheme)-\(expanded).png")
                        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
                    }
                }
            }
        }
    }

    func testPlaybackRecoveryOnlyTakesSpaceWhenExpanded() {
        func height(expanded: Bool, original: Bool = false, signedOut: Bool = false) -> CGFloat {
            let panel = PlaybackControls(
                expanded: expanded, webKit: true, restriction: nil, coverage: .matched, canAutofill: false,
                canReopen: original, signedOut: signedOut, switchEngine: {}, reopen: {}, allowSignIn: {})
            return NSHostingView(rootView: panel.frame(width: 276).font(.system(size: 13))).fittingSize.height
        }
        let closed = height(expanded: false)
        XCTAssertEqual(height(expanded: false, original: true), closed)
        XCTAssertEqual(height(expanded: false, signedOut: true), closed)
        let choices = height(expanded: true)
        XCTAssertGreaterThan(height(expanded: true, original: true), choices)
        let paused = height(expanded: true, signedOut: true)
        XCTAssertGreaterThan(paused, choices)
        XCTAssertGreaterThan(height(expanded: true, original: true, signedOut: true), paused)
    }

    func testPlaybackConfirmationFitsPageActionsAndClampsInShortWindows() throws {
        for (scheme, height) in [(ColorScheme.light, 600.0), (.dark, 185.0)] {
            let host = NSHostingView(
                rootView: PlaybackConfirmation(host: "www.netflix.com", enabled: true, dismiss: {}, accept: {})
                    .environment(\.avenPopoverSizeLimit, CGSize(width: 320, height: height))
                    .environment(\.colorScheme, scheme)
                    .background(scheme == .light ? Color.white : .black))
            XCTAssertEqual(host.fittingSize.width, 304)
            XCTAssertGreaterThan(host.fittingSize.height, 100)
            XCTAssertLessThanOrEqual(host.fittingSize.height, height)
            if let directory = ProcessInfo.processInfo.environment["AVEN_MEDIA_RENDERS"] {
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.layoutSubtreeIfNeeded()
                let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: image)
                let url = URL(fileURLWithPath: directory).appendingPathComponent("playback-\(scheme).png")
                try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
            }
        }
    }

    func testConnectionLocksRenderAtHeaderSizeInBothAppearances() throws {
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            let row = HStack(spacing: 8) {
                indicator("https://example.test", .secure, certificate: true)
                indicator("http://example.test", .unknown)
            }
            .environment(\.colorScheme, scheme)
            .background(scheme == .light ? Color.white : .black)
            let host = NSHostingView(rootView: row)
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            for half in 0...1 {
                let width = image.pixelsWide / 2
                let painted = (half * width..<(half + 1) * width).contains { x in
                    guard let color = image.colorAt(x: x, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB) else {
                        return false
                    }
                    let difference = color.greenComponent - color.redComponent
                    return half == 0 ? difference > 0.2 : difference < -0.2
                }
                XCTAssertTrue(painted, "Missing connection icon in \(name) appearance")
            }
            if let directory = ProcessInfo.processInfo.environment["AVEN_MEDIA_RENDERS"] {
                let url = URL(fileURLWithPath: directory).appendingPathComponent("connection-locks-\(name).png")
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
            }
        }
    }

    func testStatusAndCertificateButtonReserveTheSameSpace() {
        for item in [
            indicator("http://example.test", .unknown),
            indicator("https://example.test", .secure, certificate: true),
            indicator("https://example.test", .dangerous),
            indicator("chrome://settings", .unknown),
        ] {
            let host = NSHostingView(rootView: item)
            XCTAssertEqual(host.fittingSize, NSSize(width: 28, height: 28))
        }
    }
}
