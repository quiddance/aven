import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

@MainActor
final class PageHostTests: XCTestCase {
    private final class SizedView: NSView {
        var sizes = [NSSize]()
        var windows = [NSWindow?]()
        override var acceptsFirstResponder: Bool { true }
        override func setFrameSize(_ size: NSSize) {
            sizes.append(size)
            super.setFrameSize(size)
        }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            windows.append(newWindow)
            super.viewWillMove(toWindow: newWindow)
        }
    }

    func testSpaceSwitchesKeepVisitedNativeViewsInTheSameWindow() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var spaces = [AvenSpace](), pages = [QuickViewTestPage]()
        for name in ["First", "Second"] {
            var space = AvenSpace(name: name, profileID: store.workspace.profiles[0].id)
            let tab = AvenTab(url: URL(string: "https://example.test/" + name.lowercased())!, title: name)
            space.tabs = [tab]; space.selectedTabID = tab.id
            let page = QuickViewTestPage(tab.id.uuidString, nativeView: SizedView())
            page.url = tab.url
            store.pages[tab.id] = page
            spaces.append(space); pages.append(page)
        }
        var workspace = store.workspace
        workspace.spaces = spaces
        workspace.selectedSpaceID = spaces[0].id
        store.workspace = workspace
        store.selectSpace(spaces[0].id)
        let host = NSHostingView(
            rootView: SplitBoard(store: store, acceptsDrop: true).environmentObject(TabDragSession()))
        host.frame.size = NSSize(width: 800, height: 600)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        let container = try XCTUnwrap(pages[0].nativeView.superview)
        store.selectSpace(spaces[1].id)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
        for page in pages {
            XCTAssertTrue(page.nativeView.superview === container)
            (page.nativeView as? SizedView)?.windows.removeAll()
        }
        for index in 0..<10 {
            let selected = index % 2
            store.selectSpace(spaces[selected].id)
            XCTAssertTrue(pages[selected].nativeView.window === window, "Warm Space handoff must not await remounting")
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            for (offset, page) in pages.enumerated() {
                XCTAssertTrue(page.nativeView.superview === container)
                XCTAssertEqual(page.nativeView.isHidden, offset != selected)
                XCTAssertTrue((page.nativeView as? SizedView)?.windows.isEmpty == true)
                XCTAssertEqual(page.loadCount, 0)
            }
        }
    }

    func testRehostingAWarmPageDoesNotCollapseItsNativeSurface() throws {
        let native = SizedView()
        let page = QuickViewTestPage(UUID().uuidString, nativeView: native)
        let first = NSHostingView(rootView: PageHost(page: page, focused: false))
        first.frame.size = NSSize(width: 800, height: 600)
        let window = NSWindow(contentRect: first.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = first
        defer { window.contentView = nil; window.close() }
        first.layoutSubtreeIfNeeded()
        native.sizes.removeAll()
        let second = NSHostingView(rootView: PageHost(page: page, focused: false))
        second.layoutSubtreeIfNeeded()
        XCTAssertEqual(native.frame.size, NSSize(width: 800, height: 600))
        XCTAssertFalse(native.sizes.contains { $0.width < 1 || $0.height < 1 })
        second.frame.size = NSSize(width: 600, height: 400)
        window.contentView = second
        second.layoutSubtreeIfNeeded()
        XCTAssertTrue(native.isDescendant(of: second))
        XCTAssertEqual(page.rendererSizes.last, second.bounds.size)
    }

    func testOrdinaryTabSwitchKeepsTheSizedNativeContainerAndLivePages() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var pages = [QuickViewTestPage]()
        for name in ["first", "second"] {
            store.navigate("https://example.test/" + name)
            let id = try XCTUnwrap(store.selectedTab?.id)
            let page = QuickViewTestPage(id.uuidString, nativeView: SizedView())
            page.nativeView.wantsLayer = true
            page.onFocus = { [weak native = page.nativeView] in
                if let native { native.window?.makeFirstResponder(native) }
            }
            page.url = store.selectedTab?.url
            store.pages[id] = page
            pages.append(page)
        }
        let host = NSHostingView(
            rootView: SplitBoard(store: store, acceptsDrop: true).environmentObject(TabDragSession()))
        host.frame.size = NSSize(width: 800, height: 600)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        let container = try XCTUnwrap(pages[1].nativeView.superview)
        for page in pages { (page.nativeView as? SizedView)?.sizes.removeAll() }
        for index in 0..<6 {
            let page = pages[index % 2]
            store.selectTab(try XCTUnwrap(UUID(uuidString: page.identifier)))
            if index > 1 {
                XCTAssertTrue(page.nativeView.window === window)
                XCTAssertFalse(page.nativeView.isHiddenOrHasHiddenAncestor)
            }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(page.nativeView.superview === container)
            XCTAssertTrue(window.firstResponder === page.nativeView)
            XCTAssertEqual(page.nativeView.frame.size, host.bounds.size)
            let other = pages[(index + 1) % 2].nativeView
            XCTAssertTrue(other.isDescendant(of: host))
            XCTAssertTrue(other.isHidden)
            XCTAssertFalse(page.nativeView.isHidden)
            XCTAssertTrue(page.nativeView.layer?.animationKeys()?.isEmpty ?? true)
            XCTAssertTrue(container.layer?.animationKeys()?.isEmpty ?? true)
            XCTAssertEqual(page.loadCount, 0)
            if index == 1 {
                for page in pages { (page.nativeView as? SizedView)?.windows.removeAll() }
            } else if index > 1 {
                for page in pages {
                    XCTAssertTrue((page.nativeView as? SizedView)?.windows.isEmpty == true)
                }
            }
        }
        for page in pages {
            let native = try XCTUnwrap(page.nativeView as? SizedView)
            XCTAssertTrue(native.sizes.allSatisfy { $0 == host.bounds.size })
        }
        store.addTabToSplit(try XCTUnwrap(UUID(uuidString: pages[0].identifier)))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(store.visibleTabIDs.count, 2)
        for page in pages {
            XCTAssertTrue(page.nativeView.isDescendant(of: host))
            XCTAssertGreaterThan(page.nativeView.bounds.width, 0)
            XCTAssertLessThan(page.nativeView.bounds.width, host.bounds.width)
        }
        store.closeSplit()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(store.visibleTabIDs.count, 1)
        let selected = try XCTUnwrap(pages.first { $0.identifier == store.selectedTab?.id.uuidString })
        XCTAssertTrue(selected.nativeView.isDescendant(of: host))
        XCTAssertEqual(selected.nativeView.bounds.size, host.bounds.size)
    }

    func testTabChangesPreserveTheBrowserWindowSize() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = AvenWindowController(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer {
            controller.shutdown()
            try? FileManager.default.removeItem(at: directory)
        }
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 1180, height: 780))
        let expected = window.frame
        for name in ["first", "second", "third"] {
            controller.store.navigate("https://example.test/" + name)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
            let id = try XCTUnwrap(controller.store.selectedTab?.id)
            controller.store.pages[id] = QuickViewTestPage(id.uuidString, nativeView: SizedView())
            controller.store.objectWillChange.send()
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertEqual(window.frame, expected)
        }
    }

    func testHostPreservesNativeVisibilityAuthority() {
        let page = QuickViewTestPage("hidden", nativeView: SizedView())
        page.setVisible(false)
        let host = NSHostingView(rootView: PageHost(page: page, retainedPages: [page], focused: false))
        host.frame.size = NSSize(width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.nativeView.isHidden)
        page.setVisible(true)
        host.rootView = PageHost(page: page, retainedPages: [page], focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(page.nativeView.isHidden)
        page.setVisible(false)
        host.rootView = PageHost(page: page, retainedPages: [page], focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.nativeView.isHidden)
    }

    func testLoadingKeepsPreviouslyDisplayedPageMounted() throws {
        let first = QuickViewTestPage("first", nativeView: SizedView())
        let second = QuickViewTestPage("second", nativeView: SizedView())
        let host = NSHostingView(rootView: PageHost(page: first, retainedPages: [first], focused: false))
        host.frame.size = NSSize(width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        let container = try XCTUnwrap(first.nativeView.superview)
        host.rootView = PageHost(page: nil, retainedPages: [first], focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(first.nativeView.superview === container)
        XCTAssertTrue(first.nativeView.isHidden)
        host.rootView = PageHost(page: second, retainedPages: [first, second], focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(first.nativeView.superview === container)
        XCTAssertTrue(second.nativeView.superview === container)
        XCTAssertFalse(second.nativeView.isHidden)
    }

    func testRetentionDropsRemovedPagesAndDoesNotStealAnExternallyHostedPage() {
        let first = QuickViewTestPage("first", nativeView: SizedView())
        let second = QuickViewTestPage("second", nativeView: SizedView())
        let host = NSHostingView(rootView: PageHost(page: first, retainedPages: [first, second], focused: false))
        host.frame.size = NSSize(width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        host.rootView = PageHost(page: second, retainedPages: [first, second], focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(first.nativeView.superview === second.nativeView.superview)
        XCTAssertTrue(first.nativeView.isHidden)
        host.rootView = PageHost(page: second, retainedPages: [second], focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(first.nativeView.superview)
        let temporary = NSView()
        temporary.addSubview(second.nativeView)
        host.rootView = PageHost(page: second, retainedPages: [second], focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(second.nativeView.superview === temporary)
    }
}
