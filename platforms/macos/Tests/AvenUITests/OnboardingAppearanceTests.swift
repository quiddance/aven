import AppKit
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class OnboardingAppearanceTests: XCTestCase {
    @MainActor
    func testPackagedArtworkAndIntroKeyboardAction() async throws {
        for name in ["App", "Folders", "Shield"] {
            let file = try XCTUnwrap(OnboardingResources.image(name), "Missing bundled \(name) artwork")
            let image = try XCTUnwrap(NSImage(contentsOf: file))
            XCTAssertGreaterThan(image.size.width, 0)
            XCTAssertGreaterThan(image.size.height, 0)
        }
        var starts = 0
        let (window, host) = mount(OnboardingIntro { starts += 1 })
        defer { window.contentView = nil; window.close() }
        window.makeKeyAndOrderFront(nil)
        try await capture(host, name: "intro")
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        NSApplication.shared.sendEvent(event)
        XCTAssertEqual(starts, 1)
    }

    @MainActor
    func testTourPreviewsRenderInTheIvorySurfaceWithSettledArtwork() async throws {
        for feature in OnboardingFeature.allCases {
            let (window, host) = mount(
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 18) {
                        OnboardingHeading(title: feature.title, detail: feature.description)
                        Text(feature.instruction(newTabShortcut: "⌘T")).font(.system(size: 12))
                    }.padding(30).frame(width: 292)
                    OnboardingTourPreview(feature: feature).padding(24)
                }.onboardingSurface())
            defer { window.contentView = nil; window.close() }
            try await capture(host, name: "tour-\(feature)")
        }
    }

    @MainActor
    func testReadyScreenStartsBrowsingWithoutEnteringTheOptionalTour() async throws {
        var back = 0, tour = 0, finished = 0
        let (window, host) = mount(
            OnboardingReady(
                onBack: { back += 1 }, onTour: { tour += 1 }, onFinish: { finished += 1 }))
        defer { window.contentView = nil; window.close() }
        window.makeKeyAndOrderFront(nil)
        try await capture(host, name: "ready")
        for (characters, key) in [("\r", UInt16(36)), ("\u{1b}", UInt16(53))] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key))
            NSApplication.shared.sendEvent(event)
        }
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(back, 1)
        XCTAssertEqual(tour, 0)
    }

    @MainActor
    private func mount(_ view: some View) -> (NSWindow, NSView) {
        let host = NSHostingView(
            rootView: view.frame(width: OnboardingView.windowSize.width, height: OnboardingView.windowSize.height))
        host.frame = NSRect(origin: .zero, size: OnboardingView.windowSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        return (window, host)
    }

    @MainActor
    private func capture(_ host: NSView, name: String) async throws {
        try await Task.sleep(for: .milliseconds(1200))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.size, OnboardingView.windowSize)
        if let folder = ProcessInfo.processInfo.environment["AVEN_ONBOARDING_RENDERS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let directory = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: directory.appendingPathComponent("\(name).png"))
        }
    }
}
