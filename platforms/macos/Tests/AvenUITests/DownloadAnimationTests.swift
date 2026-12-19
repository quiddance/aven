import AppKit
import AvenKit
import QuartzCore
import SwiftUI
import XCTest

@testable import AvenUI

private struct MotionProbe: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    let report: (Bool) -> Void

    var body: some View {
        Color.clear.onChange(of: reducedMotion, initial: true) { _, value in report(value) }
    }
}

final class DownloadAnimationTests: XCTestCase {
    @MainActor
    func testButtonKeepsTheFlightWhileSwiftUIUpdates() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let window = NSWindow(
            contentRect: NSRect(x: 50, y: 50, width: 640, height: 480),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var reducedMotion: Bool?
        let host = NSHostingView(
            rootView: DownloadButton(store: store, downloads: store.downloads, open: {})
                .background(MotionProbe { reducedMotion = $0 })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading))
        host.wantsLayer = true
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        store.downloadDidStart(
            "fixture", page: UUID().uuidString,
            screenPoint: window.convertPoint(toScreen: NSPoint(x: 450, y: 300)))
        try await Task.sleep(for: .milliseconds(200))
        func target(in view: NSView) -> DownloadLandingView? {
            (view as? DownloadLandingView) ?? view.subviews.lazy.compactMap { target(in: $0) }.first
        }
        let landing = try XCTUnwrap(target(in: host))
        let flight = try XCTUnwrap(store.downloads.flight)
        XCTAssertEqual(landing.last, flight.id)
        let reduced = try XCTUnwrap(reducedMotion)
        XCTAssertEqual(landing.motionAllowed, !reduced)
        XCTAssertEqual(landing.overlay != nil, !reduced)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertNil(landing.overlay)
        XCTAssertTrue(window.contentView === host)
        XCTAssertTrue(host.window === window)

        // Exercise the animated SwiftUI update path even on a runner with Reduce Motion enabled.
        func pad(_ reduced: Bool) -> some View {
            DownloadLandingPad(flight: flight, reducedMotion: reduced, arrived: {})
                .frame(width: 28, height: 28)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        let animated = NSHostingView(rootView: pad(false))
        window.contentView = animated
        animated.layoutSubtreeIfNeeded()
        let targetView = try XCTUnwrap(target(in: animated))
        for _ in 0..<30 where targetView.overlay == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let overlay = try XCTUnwrap(targetView.overlay)
        animated.rootView = pad(false)
        animated.layoutSubtreeIfNeeded()
        XCTAssertTrue(targetView.overlay === overlay)
        animated.rootView = pad(true)
        animated.layoutSubtreeIfNeeded()
        XCTAssertFalse(targetView.motionAllowed)
        XCTAssertNil(targetView.overlay)
    }

    @MainActor
    func testFlightLandsOnTheMeasuredButtonWithoutTakingInput() throws {
        let (window, target) = fixture()
        defer { window.close() }
        let responder = window.firstResponder
        target.fly(from: window.convertPoint(toScreen: NSPoint(x: 450, y: 300)))
        let overlay = try XCTUnwrap(target.overlay)
        let layer = try XCTUnwrap(overlay.layer?.sublayers?.first)
        XCTAssertNotNil(layer.contents)
        let group = try XCTUnwrap(layer.animation(forKey: "AvenDownloadFlight") as? CAAnimationGroup)
        let movement = try XCTUnwrap(group.animations?.compactMap { $0 as? CAKeyframeAnimation }.first)
        let destination = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: overlay)
        XCTAssertEqual(movement.path?.currentPoint, destination)
        XCTAssertNil(overlay.hitTest(NSPoint(x: 450, y: 300)))
        XCTAssertTrue(window.firstResponder === responder)
        target.cancel()
        XCTAssertNil(overlay.superview)
    }

    @MainActor
    func testReplacementAndMovingTheTargetCannotDeliverAnOldArrival() async throws {
        let (window, target) = fixture()
        defer { window.close() }
        var arrivals = 0
        target.arrived = { arrivals += 1 }
        let origin = window.convertPoint(toScreen: NSPoint(x: 450, y: 300))
        target.fly(from: origin)
        let first = try XCTUnwrap(target.overlay)
        target.fly(from: origin)
        let replacement = try XCTUnwrap(target.overlay)
        XCTAssertNil(first.superview)
        XCTAssertFalse(first === replacement)
        target.setFrameOrigin(NSPoint(x: 40, y: 18))
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertNil(replacement.superview)
        XCTAssertEqual(arrivals, 0)
    }

    @MainActor
    func testArrivalIsDeliveredOnceAndReducedMotionSuppressesTheFlight() async throws {
        let (window, target) = fixture()
        defer { window.close() }
        var arrivals = 0
        target.arrived = { arrivals += 1 }
        let origin = window.convertPoint(toScreen: NSPoint(x: 450, y: 300))
        target.fly(from: origin)
        CATransaction.flush()
        for _ in 0..<80 {
            if arrivals == 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(arrivals, 1)
        XCTAssertNil(target.overlay)
        target.motionAllowed = false
        target.fly(from: origin)
        XCTAssertNil(target.overlay)
        XCTAssertEqual(arrivals, 1)
    }

    @MainActor
    private func fixture() -> (NSWindow, DownloadLandingView) {
        let window = NSWindow(
            contentRect: NSRect(x: 50, y: 50, width: 640, height: 480),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        content.wantsLayer = true
        window.contentView = content
        let target = DownloadLandingView(frame: NSRect(x: 18, y: 18, width: 28, height: 28))
        content.addSubview(target)
        window.orderFront(nil)
        return (window, target)
    }
}
