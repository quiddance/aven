import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

final class AvenPopoverTests: XCTestCase {
    func testPanelFlipsAtEitherSideAndClampsToWindowInsets() {
        let available = CGRect(x: 12, y: 12, width: 576, height: 476)
        let size = CGSize(width: 240, height: 180)
        let nearRight = CGRect(x: 540, y: 100, width: 24, height: 24)
        let nearLeft = CGRect(x: 22, y: 100, width: 24, height: 24)
        let nearBottom = CGRect(x: 270, y: 450, width: 40, height: 28)

        let left = AvenPopoverLayout.frame(size: size, anchor: nearRight, edge: .trailing, in: available)
        let right = AvenPopoverLayout.frame(size: size, anchor: nearLeft, edge: .leading, in: available)
        let top = AvenPopoverLayout.frame(size: size, anchor: nearBottom, edge: .bottom, in: available)
        XCTAssertEqual(left.maxX, nearRight.minX - 8)
        XCTAssertEqual(right.minX, nearLeft.maxX + 8)
        XCTAssertEqual(top.maxY, nearBottom.minY - 8)
        XCTAssertTrue([left, right, top].allSatisfy(available.contains))
    }

    @MainActor
    func testNestedAnchorSurvivesAnInactiveOuterPopoverAndEscapeDismissesIt() async throws {
        _ = NSApplication.shared
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 480)
        let window = AvenPopoverWindow(contentRect: bounds, styleMask: .titled, backing: .buffered, defer: false)
        defer { window.orderOut(nil); window.contentView = nil }
        let presentation = Presentation()
        let host = NSHostingView(
            rootView: NestedPopover(presentation: presentation)
                .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
        )
        window.contentView = host
        window.layoutIfNeeded()
        for _ in 0..<20 where window.popoverRegion?.bounds.isEmpty != false {
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
        }
        let region = try XCTUnwrap(window.popoverRegion)
        let panel = region.convert(region.bounds, to: nil)
        XCTAssertTrue(region.window === window)
        XCTAssertEqual(panel.minX, 48, accuracy: 1)
        XCTAssertEqual(panel.width, 180, accuracy: 1)
        XCTAssertEqual(panel.height, 120, accuracy: 1)

        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
        XCTAssertFalse(presentation.isPresented)
        for _ in 0..<20 where region.dismiss != nil {
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
        }
        XCTAssertNil(region.dismiss)
    }

    private final class Presentation: ObservableObject {
        @Published var isPresented = true
    }

    @MainActor
    func testSharedPresentationMovesAndUpdatesWithoutRemounting() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 480)
        let window = AvenPopoverWindow(contentRect: bounds, styleMask: .titled, backing: .buffered, defer: false)
        defer { window.orderOut(nil); window.contentView = nil }
        let presentation = SharedPresentation()
        let host = NSHostingView(rootView: SharedAnchors(presentation: presentation).frame(width: 600, height: 480))
        window.contentView = host
        window.layoutIfNeeded()
        for _ in 0..<20 where window.popoverRegion?.bounds.isEmpty != false {
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
        }
        let region = try XCTUnwrap(window.popoverRegion)
        let content = try XCTUnwrap(presentation.content)
        let firstFrame = region.convert(region.bounds, to: host)
        XCTAssertEqual(content.identifier?.rawValue, "folder-0")

        presentation.selected = 1
        for _ in 0..<20 where content.identifier?.rawValue != "folder-1" {
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
        }
        let secondFrame = region.convert(region.bounds, to: host)
        XCTAssertTrue(window.popoverRegion === region)
        XCTAssertTrue(presentation.content === content)
        XCTAssertEqual(presentation.mounts, 1)
        XCTAssertEqual(content.identifier?.rawValue, "folder-1")
        XCTAssertEqual(abs(secondFrame.midY - firstFrame.midY), 128, accuracy: 1)
        XCTAssertEqual(secondFrame.size, firstFrame.size)
    }

    private final class SharedPresentation: ObservableObject {
        let id = UUID()
        @Published var selected = 0
        var content: NSView?
        var mounts = 0
    }

    private struct SharedAnchors: View {
        @ObservedObject var presentation: SharedPresentation

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<2) { index in
                    Color.clear.frame(height: 100)
                    Color.clear.frame(width: 40, height: 28)
                        .avenPopover(
                            isPresented: Binding(get: { presentation.selected == index }, set: { _ in }),
                            edge: .trailing, hover: true, presentationID: presentation.id
                        ) {
                            ContentProbe(presentation: presentation, value: index).frame(width: 180, height: 120)
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .avenPopoverHost()
        }
    }

    private struct ContentProbe: NSViewRepresentable {
        let presentation: SharedPresentation
        let value: Int

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            presentation.content = view
            presentation.mounts += 1
            return view
        }

        func updateNSView(_ view: NSView, context: Context) { view.identifier = .init("folder-\(value)") }
    }

    private struct NestedPopover: View {
        @ObservedObject var presentation: Presentation

        var body: some View {
            Color.clear.frame(width: 40, height: 28)
                .avenPopover(isPresented: $presentation.isPresented, edge: .trailing) {
                    Text("Popover Fixture").frame(width: 180, height: 120)
                }
                .avenPopover(isPresented: .constant(false)) { Text("Inactive outer popover") }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .avenPopoverHost()
        }
    }
}
