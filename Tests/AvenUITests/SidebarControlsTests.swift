import AvenBrowser
import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SidebarControlsTests: XCTestCase {
    func testSpaceSlideMovesOnePaneWidthInEitherDirectionEvenWhenSkippingSpaces() throws {
        let profile = UUID()
        let spaces = (1...4).map { AvenSpace(name: "Space \($0)", profileID: profile) }
        let adjacent = try XCTUnwrap(SidebarSpaceSlide(from: spaces[0].id, to: spaces[1].id, in: spaces))
        let skipped = try XCTUnwrap(SidebarSpaceSlide(from: spaces[0].id, to: spaces[3].id, in: spaces))
        let backwards = try XCTUnwrap(SidebarSpaceSlide(from: spaces[3].id, to: spaces[0].id, in: spaces))

        XCTAssertEqual(adjacent.incomingOffset(width: 320), 320)
        XCTAssertEqual(skipped.incomingOffset(width: 320), 320)
        XCTAssertEqual(backwards.incomingOffset(width: 320), -320)
        XCTAssertNil(SidebarSpaceSlide(from: spaces[0].id, to: spaces[0].id, in: spaces))
    }

    @MainActor
    func testRapidSelectionFinishesOnTheLatestSpace() async throws {
        let store = SpaceSelection()
        let spaces = store.workspace.spaces
        let panel = SpaceSelectionPanel(store: store)
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 320, height: 240),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: panel)
        window.orderBack(nil)
        defer { window.close() }

        try await waitUntil { store.interactivePane == spaces[0].id }
        store.workspace.selectedSpaceID = spaces[1].id
        try await waitUntil { store.presentedPanes.contains(spaces[1].id) }
        store.workspace.selectedSpaceID = spaces[2].id
        try await waitUntil { store.interactivePane == spaces[2].id }
        XCTAssertEqual(store.interactivePane, spaces[2].id)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        let timeout = Date().addingTimeInterval(2)
        while !condition(), Date() < timeout { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    @MainActor
    func testHiddenControlsKeepTheirLayoutButDrawOnlyWhileRevealed() throws {
        let hidden = control(hovered: false)
        let shown = control(hovered: true)
        XCTAssertEqual(NSHostingView(rootView: hidden).fittingSize, NSHostingView(rootView: shown).fittingSize)
        XCTAssertEqual(try brightness(hidden), 1, accuracy: 0.01)
        XCTAssertEqual(try brightness(shown), 0, accuracy: 0.01)
    }

    @MainActor
    func testOpenPresentationKeepsItsControlVisibleOutsideTheSidebar() throws {
        XCTAssertEqual(try brightness(control(hovered: false, presented: true)), 0, accuracy: 0.01)
        XCTAssertEqual(try brightness(control(hovered: false, presented: false)), 1, accuracy: 0.01)
    }

    @MainActor
    func testCollapsingControlReleasesItsWidthOnlyWhileHidden() {
        let hidden = control(hovered: false, collapseWidth: true)
        let shown = control(hovered: true, collapseWidth: true)
        let presented = control(hovered: false, presented: true, collapseWidth: true)
        XCTAssertEqual(NSHostingView(rootView: hidden).fittingSize, NSSize(width: 0, height: 28))
        XCTAssertEqual(NSHostingView(rootView: shown).fittingSize, NSSize(width: 28, height: 28))
        XCTAssertEqual(NSHostingView(rootView: presented).fittingSize, NSSize(width: 28, height: 28))
    }

    @MainActor
    func testClearDividerKeepsItsHeightWhenTheLabelIsCollapsed() {
        func divider(hovered: Bool) -> some View {
            HStack(spacing: 0) {
                Rectangle().frame(height: 0.5)
                Button {
                } label: {
                    Label("Clear", systemImage: "arrow.down").font(.system(size: 10, weight: .medium))
                        .lineLimit(1).padding(.horizontal, 10).frame(height: 20).contentShape(Rectangle())
                }
                .buttonStyle(AvenButtonStyle(layout: .row))
                .padding(.leading, 8)
                .modifier(SidebarSecondaryControl(collapseWidth: true))
            }
            .frame(width: 260)
            .environment(\.sidebarControlsVisible, hovered)
            .transaction { $0.disablesAnimations = true }
        }
        let hidden = NSHostingView(rootView: divider(hovered: false)).fittingSize
        let shown = NSHostingView(rootView: divider(hovered: true)).fittingSize
        XCTAssertEqual(hidden.height, shown.height)
        XCTAssertEqual(shown.height, 20)
    }

    @MainActor
    private func control(hovered: Bool, presented: Bool = false, collapseWidth: Bool = false) -> some View {
        Button {
        } label: {
            Color.black.frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .modifier(SidebarSecondaryControl(presented: presented, collapseWidth: collapseWidth))
        .environment(\.sidebarControlsVisible, hovered)
        .transaction { $0.disablesAnimations = true }
        .background(.white)
    }

    @MainActor
    private func brightness<Content: View>(_ content: Content) throws -> CGFloat {
        let host = NSHostingView(rootView: content)
        XCTAssertEqual(host.fittingSize, NSSize(width: 28, height: 28))
        host.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let scale = image.pixelsWide / 28
        return try XCTUnwrap(image.colorAt(x: 14 * scale, y: 14 * scale)?.usingColorSpace(.sRGB)).redComponent
    }
}

@MainActor
private final class SpaceSelection: ObservableObject {
    @Published var workspace = Workspace()
    var interactivePane: UUID?
    var presentedPanes = Set<UUID>()

    init() {
        let profile = workspace.spaces[0].profileID
        workspace.spaces += [
            AvenSpace(name: "Second Space", profileID: profile),
            AvenSpace(name: "Third Space", profileID: profile),
        ]
    }
}

private struct SpaceSelectionPanel: View {
    @ObservedObject var store: SpaceSelection

    var body: some View {
        SidebarSpaces(workspace: { store.workspace }) { space in
            SpaceSelectionProbe(space: space.id, store: store)
        }
    }
}

private struct SpaceSelectionProbe: View {
    let space: UUID
    let store: SpaceSelection
    @Environment(\.sidebarDropEnabled) private var interactive

    var body: some View {
        Text(space.uuidString)
            .onAppear { store.presentedPanes.insert(space) }
            .onChange(of: interactive, initial: true) {
                if interactive {
                    store.interactivePane = space
                } else if store.interactivePane == space {
                    store.interactivePane = nil
                }
            }
    }
}
