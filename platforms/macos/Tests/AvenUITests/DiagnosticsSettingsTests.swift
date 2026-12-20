import AppKit
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class DiagnosticsSettingsTests: XCTestCase {
    @MainActor
    func testPrivacySummaryFitsRegularAndCompactWidthsWithoutSending() throws {
        for symbol in [
            "doc.text", "lock.shield", "arrow.down.circle", "arrow.clockwise", "exclamationmark.triangle",
            "desktopcomputer", "film", "bug", "globe", "location", "keyboard", "person",
        ] {
            let bold = symbol == "doc.text" || symbol == "lock.shield"
            XCTAssertNotNil(AvenIconCatalog.commands(for: symbol, bold: bold), symbol)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("dev")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = BrowserDiagnostics(root: root, environment: .dev, version: "1.0.0") { _, _ in
            XCTFail("Displaying the privacy summary must not send reports")
            return false
        }
        for scheme in [ColorScheme.light, .dark] {
            var regularHeight: CGFloat = 0
            for width: CGFloat in [616, 340] {
                let view = DiagnosticsSettings(diagnostics: diagnostics)
                    .frame(width: width)
                    .padding(20)
                    .background(scheme == .light ? Color.white : Color(white: 0.12))
                    .environment(\.colorScheme, scheme)
                    .environment(\.displayScale, 2)
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
                host.setFrameSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.bounds.width, width + 40, accuracy: 1)
                if width == 616 {
                    regularHeight = host.bounds.height
                    XCTAssertGreaterThan(regularHeight, 150)
                } else {
                    XCTAssertGreaterThan(host.bounds.height, regularHeight)
                }
                if let output = ProcessInfo.processInfo.environment["AVEN_DIAGNOSTICS_PREVIEW"] {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(
                        to: URL(fileURLWithPath: output).appendingPathComponent("privacy-\(scheme)-\(Int(width)).png"))
                }
            }
        }
        XCTAssertFalse(diagnostics.enabled)
        XCTAssertTrue(diagnostics.entries.isEmpty)
    }

    @MainActor
    func testOnboardingFitsTheFixedWindowWithoutChangingConsent() throws {
        let size = OnboardingView.windowSize
        for (name, enabled, error) in [
            ("defaults", false, nil), ("on", true, nil), ("failure", true, "Couldn’t save setup. Please try again."),
            ("replay", false, nil),
        ] {
            let choice = Binding<Bool>(
                get: { enabled },
                set: { _ in XCTFail("Rendering changed consent") })
            let view = OnboardingReady(
                failure: error, diagnostics: name == "replay" ? nil : choice,
                onBack: { XCTFail() }, onTour: { XCTFail() }, onFinish: { XCTFail() }
            )
            .frame(width: size.width)
            .environment(\.displayScale, 2)
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: .aqua)
            XCTAssertLessThanOrEqual(host.fittingSize.height, size.height, name)
            host.setFrameSize(size)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.size, size)
            if let output = ProcessInfo.processInfo.environment["AVEN_DIAGNOSTICS_PREVIEW"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("onboarding-\(name).png"))
            }
        }
    }
}
