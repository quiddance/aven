import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SidebarFooterTests: XCTestCase {
    func testFadesFollowTheViewportAndDisappearWhenEverythingFits() {
        let width: CGFloat = 152
        let left = SidebarSpaceEdges(content: CGRect(x: 0, y: 0, width: 788, height: 28), viewport: width)
        XCTAssertFalse(left.leading); XCTAssertTrue(left.trailing)
        let middle = SidebarSpaceEdges(content: CGRect(x: -80, y: 0, width: 788, height: 28), viewport: width)
        XCTAssertTrue(middle.leading); XCTAssertTrue(middle.trailing)
        let right = SidebarSpaceEdges(content: CGRect(x: -636, y: 0, width: 788, height: 28), viewport: width)
        XCTAssertTrue(right.leading); XCTAssertFalse(right.trailing)
        let fitting = SidebarSpaceEdges(content: CGRect(x: 22, y: 0, width: 108, height: 28), viewport: width)
        XCTAssertFalse(fitting.leading); XCTAssertFalse(fitting.trailing)
    }

    @MainActor
    func testFixedButtonsKeepTheirBoundsWithEmptyFittingAndOverflowingSpaces() async throws {
        for width: CGFloat in [256, 320, 480] {
            for count in [0, 1, 3, 20, 100] {
                let fixture = FooterFixture(count: count)
                let (window, host) = mount(fixture, width: width)
                defer { window.contentView = nil; window.close() }
                try await settle(host)
                let leading = try XCTUnwrap(fixture.frames["leading"])
                let trailing = try XCTUnwrap(fixture.frames["trailing"])
                XCTAssertEqual(leading.width, 28, accuracy: 0.5)
                XCTAssertEqual(leading.minX, 12, accuracy: 0.5)
                XCTAssertEqual(trailing.width, 28, accuracy: 0.5)
                XCTAssertEqual(trailing.maxX, width - 12, accuracy: 0.5)
                XCTAssertEqual(host.bounds.width, width)
                let scroll = descendants(host).compactMap { $0 as? NSScrollView }.first
                if count == 0 {
                    XCTAssertNil(scroll, "Private windows do not expose an empty Spaces scroller")
                } else {
                    XCTAssertEqual(try XCTUnwrap(scroll).contentView.bounds.width, width - 104, accuracy: 0.5)
                }
                if count == 3 || count == 20 { try render(host, name: "\(Int(width))-\(count)") }
            }
        }
    }

    @MainActor
    func testOverflowScrollsWithoutSelectingAndSelectionRevealsItsIcon() async throws {
        let fixture = FooterFixture(count: 20)
        fixture.selection = try XCTUnwrap(fixture.spaces.last).id
        let (window, host) = mount(fixture, width: 256)
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        let scroll = try XCTUnwrap(descendants(host).compactMap { $0 as? NSScrollView }.first)
        XCTAssertGreaterThan(
            scroll.contentView.bounds.minX, 0, "The selected Space must be visible on first presentation")
        fixture.selection = try XCTUnwrap(fixture.spaces.first).id
        try await Task.sleep(for: .milliseconds(280))
        let initial = fixture.selection
        scroll.contentView.scroll(to: NSPoint(x: 80, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle(host)
        XCTAssertEqual(fixture.selection, initial)
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
        try render(host, name: "middle")
        fixture.selection = try XCTUnwrap(fixture.spaces.last).id
        try await Task.sleep(for: .milliseconds(280))
        host.layoutSubtreeIfNeeded()
        let last = try XCTUnwrap(fixture.frames[fixture.selection.uuidString])
        XCTAssertGreaterThanOrEqual(last.minX, 52 - 0.5)
        XCTAssertLessThanOrEqual(last.maxX, 256 - 52 + 0.5)
        try render(host, name: "right")
        fixture.selection = try XCTUnwrap(fixture.spaces.first).id
        try await Task.sleep(for: .milliseconds(280))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(scroll.contentView.bounds.minX, 0, accuracy: 0.5)
    }

    @MainActor
    func testFooterScrollingSitsOutsideTheSpacePagingGestureRegion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        try store.completeOnboarding()
        let profile = store.workspace.profiles[0].id
        store.workspace.spaces += (1...20).map { AvenSpace(name: "Space \($0)", profileID: profile) }
        let host = NSHostingView(rootView: AvenView(store: store))
        host.frame = NSRect(x: 0, y: 0, width: 1240, height: 820)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }
        for count in [21, 2] {
            store.workspace.spaces = Array(store.workspace.spaces.prefix(count))
            try await settle(host)
            let views = descendants(host)
            let paging = try XCTUnwrap(views.compactMap { $0 as? SidebarSwipeRegion.SwipeView }.first)
            let scrollViews = views.compactMap { $0 as? NSScrollView }
            // Use the middle of the Space strip in window coordinates. The scroller's
            // native bounds need not match the height of the SwiftUI icon buttons.
            let pagingFrame = paging.convert(paging.bounds, to: nil)
            let bottom = host.convert(host.bounds, to: nil).minY
            let strip = NSPoint(x: pagingFrame.midX, y: (bottom + pagingFrame.minY) / 2)
            let footer = try XCTUnwrap(
                scrollViews.first { $0.visibleRect.contains($0.convert(strip, from: nil)) },
                "No Space scroller at \(strip). Scroll frames: \(scrollViews.map { $0.convert($0.bounds, to: nil) })")
            XCTAssertFalse(
                pagingFrame.intersects(footer.convert(footer.bounds, to: nil)),
                "Horizontal scroll over Space icons must not start a Space-page swipe")
            let footerPoint = footer.convert(NSPoint(x: footer.bounds.midX, y: footer.bounds.midY), to: nil)
            if count == 21 {
                XCTAssertTrue(SidebarSwipeRegion.SwipeView.horizontalScroller(at: footerPoint, in: window) === footer)
            }
            XCTAssertFalse(paging.canBegin(at: footerPoint))
            let tabs = try XCTUnwrap(
                scrollViews.first {
                    $0 !== footer && $0.bounds.height > 100 && $0.convert($0.bounds, to: nil).intersects(pagingFrame)
                })
            let tabPoint = tabs.convert(NSPoint(x: tabs.bounds.midX, y: tabs.bounds.midY), to: nil)
            XCTAssertNil(
                SidebarSwipeRegion.SwipeView.horizontalScroller(at: tabPoint, in: window),
                "The vertical tab list must still allow horizontal Space paging")
            XCTAssertTrue(paging.canBegin(at: tabPoint))
        }
    }

    @MainActor
    func testGradientActuallyFadesOnlyTheOverflowingEdges() throws {
        for (name, frame, fadeLeft, fadeRight) in [
            ("left", CGRect(x: 0, y: 0, width: 400, height: 28), false, true),
            ("middle", CGRect(x: -40, y: 0, width: 400, height: 28), true, true),
            ("right", CGRect(x: -248, y: 0, width: 400, height: 28), true, false),
        ] {
            let edges = SidebarSpaceEdges(content: frame, viewport: 152)
            let host = NSHostingView(rootView: Color.black.mask(edges.mask(width: 152)).background(.white))
            host.frame = NSRect(x: 0, y: 0, width: 152, height: 28)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = image.pixelsWide / 152
            for (x, faded) in [(2, fadeLeft), (149, fadeRight)] {
                let pixel = try XCTUnwrap(image.colorAt(x: x * scale, y: 14 * scale)?.usingColorSpace(.sRGB))
                if faded {
                    XCTAssertGreaterThan(pixel.redComponent, 0.5, name)
                } else {
                    XCTAssertLessThan(pixel.redComponent, 0.01, name)
                }
            }
        }
    }

    @MainActor
    private func mount(_ fixture: FooterFixture, width: CGFloat) -> (NSWindow, NSView) {
        let host = NSHostingView(rootView: FooterFixtureView(fixture: fixture))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 44)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        return (window, host)
    }

    @MainActor
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    @MainActor
    private func settle(_ host: NSView) async throws {
        try await Task.sleep(for: .milliseconds(60))
        host.layoutSubtreeIfNeeded()
    }

    @MainActor
    private func render(_ host: NSView, name: String) throws {
        guard let output = ProcessInfo.processInfo.environment["AVEN_FOOTER_RENDERS"] else { return }
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
            to: directory.appendingPathComponent("\(name).png"))
    }
}

@MainActor
private final class FooterFixture: ObservableObject {
    let spaces: [AvenSpace]
    @Published var selection: UUID
    var frames = [String: CGRect]()

    init(count: Int) {
        let profile = UUID()
        spaces = (0..<count).map { AvenSpace(name: "Space \($0)", profileID: profile) }
        selection = spaces.first?.id ?? UUID()
    }
}

private struct FooterFixtureView: View {
    @ObservedObject var fixture: FooterFixture

    var body: some View {
        SidebarFooter(spaces: fixture.spaces, selection: fixture.selection) {
            Image(avenSymbol: "arrow.down.circle", size: 16).frame(width: 28, height: 28).probe(
                "leading", fixture: fixture)
        } spaceButton: { space in
            Button {
                fixture.selection = space.id
            } label: {
                SpaceIcon(symbol: space.symbol).frame(width: 28, height: 28)
                    .background(
                        .primary.opacity(fixture.selection == space.id ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).probe(space.id.uuidString, fixture: fixture)
        } trailing: {
            Image(avenSymbol: "plus", size: 15).frame(width: 28, height: 28).probe("trailing", fixture: fixture)
        }
        .environment(\.colorScheme, .dark).background(Color(white: 0.1))
    }
}

private extension View {
    func probe(_ id: String, fixture: FooterFixture) -> some View {
        onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            fixture.frames[id] = $0
        }
    }
}
