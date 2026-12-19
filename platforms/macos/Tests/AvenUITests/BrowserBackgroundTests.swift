import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

private struct OpaqueBackgroundControl: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.red.cgColor
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

final class BrowserBackgroundTests: XCTestCase {
    @MainActor
    func testThemeTransitionKeepsBackdropUntilOpaqueAndCanSwitchImmediately() async throws {
        let view = BrowserBackgroundView()
        view.frame.size = NSSize(width: 180, height: 120)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }

        view.update(
            color: .black, opacity: 0.3, tint: .clear, grain: 0.5,
            gradientColors: [NSColor.red.cgColor, NSColor.blue.cgColor, NSColor.green.cgColor], animateTheme: true)
        let surface = try XCTUnwrap(view.subviews.last?.layer)
        XCTAssertNil(surface.animation(forKey: "spaceTheme"), "The initial theme should not fade in")
        view.update(
            color: .white, opacity: 1, tint: .red, grain: 0, gradientColors: [], animateTheme: true)
        XCTAssertTrue(view.subviews.contains { $0 is NSVisualEffectView }, "Keep blur behind the fading surface")
        let transition = try XCTUnwrap(surface.animation(forKey: "spaceTheme") as? CABasicAnimation)
        XCTAssertTrue(
            (transition.fromValue as? NSObject)?.isEqual(NSColor.black.withAlphaComponent(0.3).cgColor) == true)
        XCTAssertTrue((transition.toValue as? NSObject)?.isEqual(NSColor.white.cgColor) == true)
        XCTAssertEqual(surface.sublayers?.filter { $0.animation(forKey: "spaceTheme") != nil }.count, 3)
        XCTAssertNotNil(view.subviews.last?.subviews.first?.layer?.animation(forKey: "spaceTheme"))
        CATransaction.flush()
        let deadline = ContinuousClock.now + .seconds(2)
        while view.subviews.contains(where: { $0 is NSVisualEffectView }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(view.subviews.contains { $0 is NSVisualEffectView }, "Opaque themes no longer need blur")

        view.update(
            color: .black, opacity: 0.4, tint: .clear, grain: 0.4,
            gradientColors: [NSColor.green.cgColor, NSColor.blue.cgColor], animateTheme: true)
        XCTAssertNotNil(surface.animation(forKey: "spaceTheme"))
        view.update(
            color: .black, opacity: 1, tint: .clear, grain: 0, gradientColors: [], animateTheme: false)
        XCTAssertNil(surface.animation(forKey: "spaceTheme"))
        XCTAssertFalse(surface.sublayers?.contains { $0.animation(forKey: "spaceTheme") != nil } ?? true)
        XCTAssertFalse(view.subviews.contains { $0 is NSVisualEffectView })
    }

    @MainActor
    func testZeroOpacityRetainsSolidTintAndGradient() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        func content(tint: String? = nil, gradient: SpaceGradient? = nil) -> some View {
            BrowserBackground(opacity: 0, themeColor: tint, gradient: gradient, previewingTheme: true)
                .frame(width: 180, height: 120).environment(\.colorScheme, .dark)
        }
        let host = NSHostingView(rootView: content())
        host.frame.size = NSSize(width: 180, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func capture() async throws -> (left: CGFloat, right: CGFloat) {
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            func redTint(at x: Int) throws -> CGFloat {
                let pixel = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)
                let color = try XCTUnwrap(pixel?.usingColorSpace(.sRGB))
                return color.redComponent - color.greenComponent
            }
            return (try redTint(at: bitmap.pixelsWide / 10), try redTint(at: bitmap.pixelsWide * 9 / 10))
        }
        let neutral = try await capture()
        host.rootView = content(tint: "#FF0000")
        let solid = try await capture()
        host.rootView = content(gradient: SpaceGradient(hue: 0))
        let gradient = try await capture()
        XCTAssertGreaterThan(solid.left - neutral.left, 0.03)
        XCTAssertGreaterThan(solid.right - neutral.right, 0.03)
        XCTAssertGreaterThan(gradient.left - neutral.left, 0.03)
        XCTAssertLessThan(gradient.right - neutral.right, -0.03)
    }

    @MainActor
    func testThirdColorFadesFromTheBottomBehindTheMainGradient() async throws {
        func content(third: Bool) -> some View {
            BrowserBackground(
                opacity: 1, themeColor: nil, gradient: SpaceGradient(hue: 0.83, hasThirdColor: third),
                previewingTheme: true
            ).frame(width: 180, height: 120).environment(\.colorScheme, .dark)
        }
        let host = NSHostingView(rootView: content(third: false))
        host.frame.size = NSSize(width: 180, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func capture() async throws -> (top: CGFloat, bottom: CGFloat) {
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            func blue(at fraction: Double) throws -> CGFloat {
                let pixel = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: Int(Double(bitmap.pixelsHigh) * fraction))
                return try XCTUnwrap(pixel?.usingColorSpace(.sRGB)).blueComponent
            }
            return (try blue(at: 0.1), try blue(at: 0.9))
        }
        let pair = try await capture()
        host.rootView = content(third: true)
        let trio = try await capture()
        XCTAssertEqual(pair.top, trio.top, accuracy: 0.02)
        XCTAssertGreaterThan(trio.bottom - pair.bottom, 0.1)
    }

    @MainActor
    func testGrainChangesOnlyExposedBackgroundBehindSwiftUIAndNativeControls() async throws {
        try XCTSkipIf(
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency, "Grain respects Reduce Transparency")
        func content(opacity: Double, grain: Double) -> some View {
            ZStack(alignment: .topLeading) {
                BrowserBackground(opacity: opacity, themeColor: nil, grain: grain)
                HStack(spacing: 20) {
                    Color.white.frame(width: 80, height: 80)
                    OpaqueBackgroundControl().frame(width: 80, height: 80)
                }.padding(10)
            }.frame(width: 240, height: 120)
                .environment(\.colorScheme, .dark)
        }
        let host = NSHostingView(rootView: content(opacity: 1, grain: 0))
        host.frame = NSRect(x: 0, y: 0, width: 240, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        func capture() throws -> NSBitmapImageRep {
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return bitmap
        }
        func pixel(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> NSColor {
            let scale = bitmap.pixelsWide / 240
            return try XCTUnwrap(bitmap.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB))
        }
        for opacity in [0.2, 1] {
            host.rootView = content(opacity: opacity, grain: 0)
            try await Task.sleep(for: .milliseconds(100))
            let withoutGrain = try capture()
            host.rootView = content(opacity: opacity, grain: 1)
            try await Task.sleep(for: .milliseconds(100))
            let withGrain = try capture()
            let white = try pixel(withGrain, 30, 50)
            let red = try pixel(withGrain, 130, 50)
            XCTAssertGreaterThan(white.redComponent, 0.9)
            XCTAssertGreaterThan(white.greenComponent, 0.9)
            XCTAssertGreaterThan(red.redComponent, 0.9)
            XCTAssertLessThan(red.greenComponent, 0.5)
            for x in [30, 130] {
                for y in [30, 50, 70] {
                    XCTAssertEqual(
                        try pixel(withGrain, x, y), try pixel(withoutGrain, x, y), "Foreground at \(x), \(y)")
                }
            }
            XCTAssertNotEqual(try pixel(withGrain, 220, 50), try pixel(withoutGrain, 220, 50))
        }
    }
}
