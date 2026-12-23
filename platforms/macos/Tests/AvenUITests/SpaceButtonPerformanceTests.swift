import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
final class SpaceButtonPerformanceTests: XCTestCase {
    func testPrimaryPressSelectsBeforeReleaseAndOtherClicksStayWithButton() throws {
        let frame = NSRect(x: 0, y: 0, width: 28, height: 28)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        defer { window.contentView = nil; window.close() }

        var count = 0
        let host = NSHostingView(
            rootView: Button {
                count += 1
            } label: {
                Color.clear.frame(width: 28, height: 28)
            }
            .buttonStyle(AvenButtonStyle(layout: .icon(28)))
            .overlay {
                SpaceButtonPress {
                    count += 1
                }
                .accessibilityHidden(true)
            }
            .contextMenu { Button("Menu") {} })
        host.frame = frame
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func event(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: 14, y: 14), modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        // A preceding test can leave a non-primary event in NSApp.currentEvent.
        // Locate the mounted overlay independently of which event AppKit is routing.
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let button = try XCTUnwrap(descendants(host).compactMap { $0 as? SpaceButtonPress.PressView }.first)
        let center = NSPoint(x: host.bounds.midX, y: host.bounds.midY)
        XCTAssertTrue(button.bounds.contains(button.convert(center, from: host)))
        let shouldHit = NSApp.currentEvent.map { SpaceButtonPress.PressView.handles($0) } ?? true
        XCTAssertEqual(host.hitTest(host.convert(center, to: host.superview)) === button, shouldHit)
        let primary = try event(.leftMouseDown)
        XCTAssertTrue(SpaceButtonPress.PressView.handles(primary))
        let control = try event(.leftMouseDown, flags: .control)
        XCTAssertFalse(SpaceButtonPress.PressView.handles(control))
        XCTAssertFalse(SpaceButtonPress.PressView.handles(try event(.rightMouseDown)))
        button.mouseDown(with: control)
        XCTAssertEqual(count, 0)
        button.mouseDown(with: primary)
        XCTAssertEqual(count, 1)
        XCTAssertNotNil(button.layer?.animation(forKey: "spacePress"))
        button.mouseUp(with: try event(.leftMouseUp))
        XCTAssertEqual(count, 1)
        XCTAssertFalse(window.isVisible)
    }

    func testOnlySelectedPaneRemainsInteractiveAfterSelection() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
        defer { store.shutdown() }
        try store.completeOnboarding()
        let profile = store.space.profileID
        let next = AvenSpace(name: "Next", profileID: profile)
        let other = AvenSpace(name: "Other", profileID: profile)
        let lockedProfile = AvenProfile(name: "Locked")
        var locked = AvenSpace(name: "Protected", profileID: lockedProfile.id)
        locked.protection = .init(method: .password)
        let original = store.space.id
        var workspace = store.workspace
        workspace.profiles.append(lockedProfile)
        workspace.spaces += [next, other, locked]
        store.workspace = workspace
        let session = SidebarSwipeSession()
        let observer = PaneObserver()
        let host = NSHostingView(
            rootView: SidebarSpaces(store: store, swipeSession: session) { space in
                ObservedPane(id: space.id, observer: observer)
            })
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 450)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func settle(_ iterations: Int = 8) async throws {
            for _ in 0..<iterations {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(15))
            }
        }

        try await settle()
        XCTAssertEqual(observer.interactive, [original])
        XCTAssertNil(observer.instances[next.id])
        XCTAssertNil(observer.instances[other.id])
        XCTAssertNil(observer.instances[locked.id])
        store.selectSidebarSpace(next.id)
        XCTAssertEqual(store.space.id, next.id)
        try await settle(28)
        XCTAssertFalse(session.selectionAnimating)
        XCTAssertEqual(observer.interactive, [next.id])
        XCTAssertNil(observer.instances[other.id])
        XCTAssertNil(observer.instances[locked.id])
        XCTAssertFalse(window.isVisible)
    }
}

@MainActor
private final class PaneObserver {
    var instances = [UUID: UUID]()
    var interactive = Set<UUID>()
}

private struct ObservedPane: View {
    let id: UUID
    let observer: PaneObserver
    @State private var instance = UUID()
    @Environment(\.sidebarDropEnabled) private var acceptsDrops

    var body: some View {
        Color.clear
            .onAppear { observer.instances[id] = instance }
            .onChange(of: acceptsDrops, initial: true) { _, active in
                if active { observer.interactive.insert(id) } else { observer.interactive.remove(id) }
            }
            .onDisappear { observer.interactive.remove(id) }
    }
}
