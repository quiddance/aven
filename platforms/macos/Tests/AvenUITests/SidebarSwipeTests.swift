import AppKit
import AvenKit
import Combine
import SwiftUI
import XCTest

@testable import AvenUI

final class SidebarSwipeTests: XCTestCase {
    @MainActor
    func testDrawerTrackingKeepsTheBackAnimationTransaction() throws {
        for section: LibrarySection? in [nil, .downloads, .media] {
            let id = UUID(), progress = SidebarSwipeProgress()
            let swipe = try XCTUnwrap(SidebarSwipe(selection: id, spaces: [id], librarySection: section))
            var transactions = [Transaction]()
            let host = NSHostingView(
                rootView: SwipeTransactionProbe { transactions.append($0) }
                    .modifier(
                        DrawerTransition(
                            progress: progress, swipe: swipe, section: section, layer: .drawer,
                            sidebarWidth: 320, drawerWidth: 540)
                    )
                    .transaction { $0.animation = .easeOut(duration: 0.2) })
            host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
            host.layoutSubtreeIfNeeded()
            XCTAssertFalse(try XCTUnwrap(transactions.last).disablesAnimations)
            XCTAssertNotNil(transactions.last?.animation)
        }
    }

    @MainActor
    func testDrawerTrackingUsesIntermediateWidthsInBothDirections() throws {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for section: LibrarySection? in [nil, .downloads, .media, .archived] {
            let id = UUID(), progress = SidebarSwipeProgress()
            let swipe = try XCTUnwrap(SidebarSwipe(selection: id, spaces: [id], librarySection: section))
            progress.amount = section == nil ? 0.25 : -0.75
            for layer in [DrawerTransition.Layer.panel, .reservation] {
                let host = NSHostingView(
                    rootView: Color.clear.frame(height: 10)
                        .modifier(
                            DrawerTransition(
                                progress: progress, swipe: swipe, section: section, layer: layer,
                                sidebarWidth: 320, drawerWidth: 540)))
                let initial: CGFloat = layer == .panel ? 320 : 0
                let expected: CGFloat = reduced ? (section == nil ? initial : 540) : initial + (540 - initial) / 4
                let coversPage = layer == .reservation && section == .archived
                XCTAssertEqual(host.fittingSize.width, coversPage ? 0 : expected, accuracy: 0.5)
            }
        }
    }

    @MainActor
    func testMiddleSpaceOnlyMountsTheActiveNeighborAcrossReversals() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id)
        store.selectSpace(ids[1])
        let session = SidebarSwipeSession()
        let swipe = try XCTUnwrap(session.begin(selection: ids[1], spaces: ids, towardDownloads: true))
        XCTAssertEqual(swipe.panes, [ids[0], ids[1]])
        XCTAssertFalse(swipe.previewingDownloads)
        var changes = 0
        let observer = session.$swipe.dropFirst().sink { _ in changes += 1 }
        defer { observer.cancel() }
        for amount: CGFloat in [0.2, 0.4, 0, -0.1, -0.3, -0.4] {
            XCTAssertTrue(session.update(swipe.id, amount: amount, finished: false, store: store))
        }
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(session.swipe?.panes, [ids[1], ids[2]])
        XCTAssertTrue(session.update(swipe.id, amount: 0.2, phase: .ended, finished: false, store: store))
        XCTAssertEqual(session.swipe?.panes, [ids[0], ids[1]])
        XCTAssertEqual(store.space.id, ids[0])
        XCTAssertTrue(session.update(swipe.id, amount: 1, finished: true, store: store))
        XCTAssertEqual(store.space.id, ids[0])
    }

    @MainActor
    func testDrawerTrackingOnlyPreparesTheDestinationOnTheActiveSide() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id)
        let session = SidebarSwipeSession()
        let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids, towardDownloads: true))
        XCTAssertEqual(swipe.panes, [ids[0]])
        var changes = 0
        let observer = session.$swipe.dropFirst().sink { _ in changes += 1 }
        defer { observer.cancel() }
        for amount: CGFloat in [0.1, 0.45, 0.2, 0] {
            XCTAssertTrue(session.update(swipe.id, amount: amount, finished: false, store: store))
        }
        XCTAssertEqual(changes, 0)
        XCTAssertTrue(session.update(swipe.id, amount: -0.2, finished: false, store: store))
        XCTAssertEqual(session.swipe?.panes, [ids[0], ids[1]])
        XCTAssertEqual(session.swipe?.previewingDownloads, false)
        XCTAssertTrue(session.update(swipe.id, amount: 0.3, finished: false, store: store))
        XCTAssertEqual(session.swipe?.panes, [ids[0]])
        XCTAssertEqual(session.swipe?.previewingDownloads, true)
        XCTAssertEqual(changes, 2)
        XCTAssertNil(store.librarySection)
        XCTAssertEqual(store.space.id, ids[0])
    }

    @MainActor
    func testDrawerTrackingPreservesLastSampleForTheButtonTransition() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        store.toggleSidebar()
        store.setSidebarRevealed(true)
        let ids = store.workspace.spaces.map(\.id)
        let session = SidebarSwipeSession()
        var samples = [CGFloat]()
        let observer = store.$librarySection.dropFirst().sink { _ in
            XCTAssertNil(session.swipe)
            samples.append(session.progress.amount)
        }
        defer { observer.cancel() }
        for section: LibrarySection? in [nil, .downloads] {
            let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids, librarySection: section))
            let amount: CGFloat = section == nil ? 0.3 : -0.3
            XCTAssertTrue(session.update(swipe.id, amount: amount, phase: .changed, finished: false, store: store))
            XCTAssertTrue(session.update(swipe.id, amount: amount, phase: .ended, finished: false, store: store))
        }
        XCTAssertEqual(samples, [0.3, -0.3])
        XCTAssertTrue(store.sidebarRevealed)
    }

    @MainActor
    func testDrawerTrackingKeepsSidebarUntilPointerMovesOutside() {
        let view = WindowHoverRegion.HoverView()
        let frame = NSRect(x: 0, y: 0, width: 320, height: 500)
        let point = NSPoint(x: 440, y: 100)
        var events = [Bool]()
        view.changed = { events.append($0) }
        view.returnPointer = point
        view.sample(at: point, frame: frame)
        view.sample(at: point, frame: frame)
        XCTAssertEqual(events, [true])
        view.sample(at: NSPoint(x: 200, y: 100), frame: frame)
        view.sample(at: point, frame: frame)
        XCTAssertEqual(events, [true, false])
    }

    @MainActor
    func testAcceptedSpaceSwipeShowsItsLoadedPageBeforeSettling() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id)
        var pages = [QuickViewTestPage]()
        for index in ids.indices {
            let tab = AvenTab(url: URL(string: "https://example.test/\(index)")!, title: "Page \(index)")
            store.workspace.spaces[index].tabs = [tab]
            store.workspace.spaces[index].selectedTabID = tab.id
            let page = QuickViewTestPage(tab.id.uuidString)
            store.pages[tab.id] = page
            pages.append(page)
        }
        store.selectSpace(ids[0])
        let session = SidebarSwipeSession()
        let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
        XCTAssertTrue(session.update(swipe.id, amount: -0.12, phase: .changed, finished: false, store: store))
        XCTAssertEqual(store.space.id, ids[0])
        XCTAssertTrue(session.update(swipe.id, amount: -0.12, phase: .ended, finished: false, store: store))
        XCTAssertEqual(store.space.id, ids[1])
        XCTAssertTrue(store.selectedPage === pages[1])
        XCTAssertTrue(pages[1].visible)
        XCTAssertFalse(pages[0].visible)
        XCTAssertEqual(session.swipe?.committedSpace, ids[1])
        XCTAssertFalse(try XCTUnwrap(session.swipe).finished)
        var laterSelections = 0
        let selection = store.$workspace.dropFirst().sink { _ in laterSelections += 1 }
        defer { selection.cancel() }
        XCTAssertTrue(session.update(swipe.id, amount: -0.3, finished: false, store: store))
        XCTAssertEqual(session.swipe?.destination, ids[1])
        XCTAssertTrue(session.update(swipe.id, amount: -1, finished: true, store: store))
        XCTAssertEqual(laterSelections, 0, "Settling must not select or load the page again")
        session.cancel()
        let interrupted = try XCTUnwrap(session.begin(selection: ids[1], spaces: ids))
        XCTAssertTrue(session.update(interrupted.id, amount: -0.4, phase: .ended, finished: false, store: store))
        store.selectSpace(ids[0])
        XCTAssertFalse(session.update(interrupted.id, amount: -1, finished: true, store: store))
        XCTAssertEqual(store.space.id, ids[0])
    }

    @MainActor
    func testAcceptedSwipeKeepsTheSidebarSettlingWithoutDelayingSelection() async throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id), session = SidebarSwipeSession()
        let host = NSHostingView(rootView: SidebarSpaces(store: store, swipeSession: session) { Text($0.name) })
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
        try await settle(host)
        let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
        XCTAssertTrue(session.update(swipe.id, amount: -0.4, phase: .ended, finished: false, store: store))
        try await settle(host)
        XCTAssertEqual(store.space.id, ids[1])
        XCTAssertEqual(session.swipe?.id, swipe.id)
        XCTAssertFalse(session.selectionAnimating)
        XCTAssertTrue(session.update(swipe.id, amount: -0.8, finished: false, store: store))
        XCTAssertTrue(session.update(swipe.id, amount: -1, finished: true, store: store))
        try await settle(host)
        XCTAssertNil(session.swipe)
        let cancelled = try XCTUnwrap(session.begin(selection: ids[1], spaces: ids))
        XCTAssertTrue(session.update(cancelled.id, amount: 0.8, phase: .cancelled, finished: false, store: store))
        XCTAssertEqual(store.space.id, ids[1])
        XCTAssertTrue(session.update(cancelled.id, amount: 0, finished: true, store: store))
        XCTAssertEqual(store.space.id, ids[1])
    }

    @MainActor
    func testProgressDoesNotRebuildSpaceContentsForEverySample() async throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let session = SidebarSwipeSession()
        var builds = 0
        let host = NSHostingView(
            rootView: SidebarSpaces(store: store, swipeSession: session) { space in
                let _ = { builds += 1 }()
                Text(space.name)
            })
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
        let swipe = try XCTUnwrap(session.begin(selection: store.space.id, spaces: store.workspace.spaces.map(\.id)))
        try await settle(host)
        builds = 0
        for sample in 1...24 {
            XCTAssertTrue(session.update(swipe.id, amount: -CGFloat(sample) / 50, finished: false, store: store))
            try await Task.sleep(for: .milliseconds(25))
            host.layoutSubtreeIfNeeded()
        }
        print("Sidebar content builds for 24 progress samples: \(builds)")
        XCTAssertLessThan(builds, 12, "Finger movement should update offsets without rebuilding Space contents")
        session.cancel()
    }

    func testAxisLocksVerticalScrollingAndRejectsMouseWheelAndMomentum() throws {
        var axis = SidebarSwipeAxis()
        XCTAssertFalse(axis.accepts(try scroll(x: 1, y: 8, phase: .began), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: 40, y: 0), canBegin: true))
        XCTAssertTrue(axis.accepts(try scroll(x: -12, y: 1, phase: .began), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: -25, y: 0, phase: [], momentum: .changed), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: -25, y: 0, phase: [], precise: false), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: -25, y: 0, phase: .ended), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: 1, y: 1, phase: .began), canBegin: true))
        XCTAssertTrue(axis.accepts(try scroll(x: 5, y: 0), canBegin: true))
    }

    func testScrollKeepsItsOriginThroughMovementMomentumAndCancellation() throws {
        var axis = SidebarSwipeAxis()
        XCTAssertFalse(axis.accepts(try scroll(x: -12, y: 0, phase: .began), canBegin: false))
        XCTAssertFalse(
            axis.accepts(try scroll(x: -50, y: 0), canBegin: true),
            "A footer scroll must not become paging when its event location moves into the sidebar")
        XCTAssertFalse(axis.accepts(try scroll(x: 0, y: 0, phase: .ended), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: -50, y: 0, phase: [], momentum: .changed), canBegin: true))
        XCTAssertFalse(
            axis.accepts(try scroll(x: -50, y: 0), canBegin: true),
            "Changed-only events cannot start another gesture after its end")
        XCTAssertTrue(axis.accepts(try scroll(x: -12, y: 0, phase: .began), canBegin: true))
        XCTAssertTrue(
            axis.accepts(try scroll(x: -12, y: 0), canBegin: false),
            "A paging gesture must not hand its tail to the footer")
        XCTAssertFalse(axis.accepts(try scroll(x: 0, y: 0, phase: .cancelled), canBegin: false))
        XCTAssertFalse(axis.accepts(try scroll(x: -12, y: 0), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: 0, y: 0, phase: .mayBegin), canBegin: true))
        XCTAssertFalse(axis.accepts(try scroll(x: -12, y: 0), canBegin: true))
        XCTAssertTrue(axis.accepts(try scroll(x: -12, y: 0, phase: .began), canBegin: true))
    }

    @MainActor
    func testHorizontalScrollerHasPriorityEvenAtItsEnds() throws {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let horizontal = NSScrollView(frame: NSRect(x: 20, y: 20, width: 180, height: 28))
        horizontal.hasHorizontalScroller = true
        horizontal.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 28))
        root.addSubview(horizontal)
        let vertical = NSScrollView(frame: NSRect(x: 20, y: 100, width: 180, height: 200))
        vertical.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 800))
        root.addSubview(vertical)
        let window = NSWindow(contentRect: root.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        let paging = SidebarSwipeRegion.SwipeView(frame: vertical.frame)
        root.addSubview(paging)
        defer { paging.stop(); window.contentView = nil; window.close() }
        for offset: CGFloat in [0, 200, 420] {
            horizontal.contentView.scroll(to: NSPoint(x: offset, y: 0))
            XCTAssertTrue(
                SidebarSwipeRegion.SwipeView.horizontalScroller(
                    at: NSPoint(x: 60, y: 34), in: window) === horizontal)
        }
        XCTAssertNil(SidebarSwipeRegion.SwipeView.horizontalScroller(at: NSPoint(x: 60, y: 160), in: window))
        XCTAssertNil(SidebarSwipeRegion.SwipeView.horizontalScroller(at: NSPoint(x: 300, y: 160), in: window))
        horizontal.removeFromSuperview()
        XCTAssertFalse(
            paging.canBegin(at: NSPoint(x: 60, y: 34)), "Visible area outside the region cannot start paging")
        XCTAssertTrue(paging.canBegin(at: NSPoint(x: 60, y: 160)))
    }

    func testProgressFollowsContentDirectionAndStopsAtTheFirstAndLastSpaces() throws {
        let ids = (0..<3).map { _ in UUID() }
        var middle = try XCTUnwrap(SidebarSwipe(selection: ids[1], spaces: ids))
        middle.amount = -0.25
        XCTAssertEqual(middle.offset(for: ids[1], width: 320), -80)
        XCTAssertEqual(middle.offset(for: ids[2], width: 320), 240)
        middle.amount = 0.25
        XCTAssertEqual(middle.offset(for: ids[0], width: 320), -240)
        XCTAssertEqual(middle.offset(for: ids[1], width: 320), 80)
        var first = try XCTUnwrap(SidebarSwipe(selection: ids[0], spaces: ids))
        first.amount = 1
        XCTAssertEqual(first.destination, ids[0])
        XCTAssertNil(first.previous)
        var last = try XCTUnwrap(SidebarSwipe(selection: ids[2], spaces: ids))
        last.amount = -1
        XCTAssertEqual(last.destination, ids[2])
        XCTAssertNil(last.next)
        XCTAssertNotNil(SidebarSwipe(selection: ids[0], spaces: [ids[0]]), "One Space still has Downloads on its left")
    }

    @MainActor
    func testFirstSpaceOpensDownloadsOnSettledFallback() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let id = store.space.id, session = SidebarSwipeSession()
        store.librarySection = .archived
        store.librarySection = nil
        let cancelled = try XCTUnwrap(session.begin(selection: id, spaces: store.workspace.spaces.map(\.id)))
        XCTAssertTrue(session.update(cancelled.id, amount: 0.8, finished: false, store: store))
        XCTAssertNil(store.librarySection)
        XCTAssertTrue(session.update(cancelled.id, amount: 0, finished: true, store: store))
        XCTAssertNil(store.librarySection)
        session.cancel()
        let swipe = try XCTUnwrap(session.begin(selection: id, spaces: [id]))
        XCTAssertTrue(session.update(swipe.id, amount: 1, finished: true, store: store))
        XCTAssertEqual(store.librarySection, .downloads, "The latest requirement chooses Downloads, not the last tab")
        XCTAssertEqual(store.space.id, id)
        XCTAssertFalse(session.update(swipe.id, amount: 1, finished: true, store: store))
    }

    @MainActor
    func testAcceptedDrawerSwipeClosesBeforeSettlingWithoutChangingTheSpace() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let id = store.workspace.spaces[1].id
        store.selectSpace(id)
        for section in [LibrarySection.media, .downloads, .spaces, .archived] {
            store.librarySection = section
            let session = SidebarSwipeSession()
            let swipe = try XCTUnwrap(
                session.begin(
                    selection: id, spaces: store.workspace.spaces.map(\.id),
                    librarySection: section))
            XCTAssertTrue(session.update(swipe.id, amount: -0.8, finished: false, store: store))
            XCTAssertEqual(store.librarySection, section)
            var retiredBeforeDismissal = false
            let observation = store.$librarySection.dropFirst().sink { value in
                if value == nil { retiredBeforeDismissal = session.swipe == nil }
            }
            XCTAssertTrue(session.update(swipe.id, amount: -0.15, phase: .ended, finished: false, store: store))
            XCTAssertNil(store.librarySection)
            XCTAssertNil(session.swipe)
            XCTAssertTrue(retiredBeforeDismissal, "The paging transaction must not suppress the Back transition")
            XCTAssertEqual(store.space.id, id)
            XCTAssertFalse(session.update(swipe.id, amount: -1, finished: true, store: store))
            observation.cancel()
        }
    }

    @MainActor
    func testDrawerCancellationAndOldSettlingCannotDismissANewerDrawer() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let session = SidebarSwipeSession(), ids = store.workspace.spaces.map(\.id)
        for reduced in [false, true] {
            store.librarySection = .media
            let cancelled = try XCTUnwrap(session.begin(selection: store.space.id, spaces: ids, librarySection: .media))
            XCTAssertTrue(
                session.update(
                    cancelled.id, amount: -0.8, phase: .cancelled, finished: false, store: store, reduceMotion: reduced)
            )
            XCTAssertTrue(session.update(cancelled.id, amount: 0, finished: true, store: store, reduceMotion: reduced))
            XCTAssertEqual(store.librarySection, .media)
            session.cancel()
            let accepted = try XCTUnwrap(session.begin(selection: store.space.id, spaces: ids, librarySection: .media))
            XCTAssertTrue(
                session.update(
                    accepted.id, amount: -0.1, phase: .ended, finished: false, store: store, reduceMotion: reduced))
            XCTAssertNil(store.librarySection)
            store.librarySection = .downloads
            let newer = try XCTUnwrap(session.begin(selection: store.space.id, spaces: ids, librarySection: .downloads))
            XCTAssertFalse(session.update(accepted.id, amount: -1, finished: true, store: store))
            XCTAssertEqual(store.librarySection, .downloads)
            XCTAssertEqual(session.swipe?.id, newer.id)
            session.cancel()
        }
    }

    @MainActor
    func testSwipeRegionForwardsSystemReducedMotion() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let session = SidebarSwipeSession()
        let host = NSHostingView(rootView: SidebarSwipeRegion(store: store, session: session, enabled: true))
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(
            try XCTUnwrap(descendants(host).compactMap { $0 as? SidebarSwipeRegion.SwipeView }.first).reduceMotion,
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    @MainActor
    func testPrivateDrawerReturnKeepsItsPrivatePageAndSelection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"),
            privateProfile: AvenProfile(name: "Private"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        store.navigate("https://example.test/private-drawer")
        let tab = try XCTUnwrap(store.selectedTab?.id), space = store.space.id
        let page = QuickViewTestPage(tab.uuidString)
        store.pages[tab] = page
        for section in [LibrarySection.media, .downloads, .archived] {
            store.librarySection = section
            let session = SidebarSwipeSession()
            let swipe = try XCTUnwrap(
                session.begin(selection: space, spaces: store.workspace.spaces.map(\.id), librarySection: section))
            XCTAssertTrue(session.update(swipe.id, amount: -0.15, phase: .ended, finished: false, store: store))
            XCTAssertNil(store.librarySection)
            XCTAssertTrue(store.isPrivate)
            XCTAssertEqual(store.space.id, space)
            XCTAssertEqual(store.selectedTab?.id, tab)
            XCTAssertTrue(store.selectedPage === page)
        }
    }

    @MainActor
    func testChangingDrawerSectionInvalidatesAnOldSwipe() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        store.librarySection = .downloads
        let session = SidebarSwipeSession()
        let swipe = try XCTUnwrap(
            session.begin(
                selection: store.space.id, spaces: store.workspace.spaces.map(\.id),
                librarySection: .downloads))
        store.librarySection = .media
        XCTAssertFalse(session.update(swipe.id, amount: -1, finished: true, store: store))
        XCTAssertEqual(store.librarySection, .media)
        XCTAssertNil(session.swipe)
    }

    func testDrawerTracksBothDirectionsAndReversalWithoutPagingTheFirstSpace() throws {
        let ids = [UUID(), UUID()]
        let first = try XCTUnwrap(SidebarSwipe(selection: ids[0], spaces: ids))
        let next = try XCTUnwrap(SidebarSwipe(selection: ids[1], spaces: ids))
        for amount: CGFloat in [0, 0.25, 0.75, 0.5, 1] {
            XCTAssertEqual(first.drawerFraction(amount: amount, reduceMotion: false), amount)
            XCTAssertEqual(first.offset(for: ids[0], width: 320, amount: amount), 0)
            XCTAssertEqual(next.drawerFraction(amount: amount, reduceMotion: false), 0)
            XCTAssertEqual(first.drawerFraction(amount: amount, reduceMotion: true), 0)
            for section in [LibrarySection.media, .downloads, .archived, .spaces] {
                let drawer = try XCTUnwrap(SidebarSwipe(selection: ids[0], spaces: ids, librarySection: section))
                XCTAssertEqual(drawer.drawerFraction(amount: -amount, reduceMotion: false), 1 - amount)
                XCTAssertEqual(drawer.drawerFraction(amount: -amount, reduceMotion: true), 1)
            }
        }
        XCTAssertEqual(first.drawerFraction(amount: -0.5, reduceMotion: false), 0)
    }

    @MainActor
    func testDrawerFlickCommitsOnLiftAndBackRestoresTheTemporarySidebar() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id)
        let session = SidebarSwipeSession()
        store.toggleSidebar()
        for side in [SidebarPosition.left, .right] {
            store.setSidebarPosition(side)
            store.setSidebarRevealed(true)
            let open = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
            XCTAssertTrue(session.update(open.id, amount: 0.12, phase: .changed, finished: false, store: store))
            XCTAssertNil(store.librarySection)
            XCTAssertTrue(session.update(open.id, amount: 0.15, phase: .ended, finished: false, store: store))
            XCTAssertEqual(store.librarySection, .downloads)
            XCTAssertNil(session.swipe)
            XCTAssertFalse(session.update(open.id, amount: 1, finished: true, store: store))
            for section in [LibrarySection.downloads, .media, .spaces, .archived] {
                store.librarySection = section
                let close = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids, librarySection: section))
                XCTAssertTrue(session.update(close.id, amount: -0.2, phase: .ended, finished: false, store: store))
                XCTAssertNil(store.librarySection)
                XCTAssertTrue(store.sidebarRevealed)
                XCTAssertFalse(store.sidebarVisible)
                XCTAssertEqual(store.space.id, ids[0])
            }
            store.librarySection = .downloads
            LibraryView.dismiss(store, reduceMotion: true)
            XCTAssertFalse(store.sidebarShown)
        }
    }

    @MainActor
    func testCancelledDrawerCanImmediatelyRetryAndIgnoresLateEndpoint() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id)
        let session = SidebarSwipeSession()
        for section: LibrarySection? in [nil, .downloads] {
            store.librarySection = section
            let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids, librarySection: section))
            let amount: CGFloat = section == nil ? 1 : -1
            XCTAssertTrue(session.update(swipe.id, amount: amount, phase: .cancelled, finished: false, store: store))
            XCTAssertTrue(session.update(swipe.id, amount: amount, finished: true, store: store))
            XCTAssertEqual(store.librarySection, section)
            XCTAssertNil(session.swipe)
        }
    }

    @MainActor
    func testDownloadsAndMediaReserveTheSameLeftPanelBesideThePage() async throws {
        for (pinned, side) in [(false, SidebarPosition.left), (false, .right), (true, .left), (true, .right)] {
            let (store, directory) = fixture()
            defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
            try store.completeOnboarding()
            store.setSidebarPosition(side)
            if !pinned { store.toggleSidebar() }
            store.navigate("https://example.test/upload")
            let tab = try XCTUnwrap(store.selectedTab?.id)
            let page = QuickViewTestPage(tab.uuidString)
            store.pages[tab] = page
            let host = NSHostingView(
                rootView: AvenView(store: store, promptWindow: { nil })
                    .transaction { $0.disablesAnimations = true })
            for width: CGFloat in [1000, 640] {
                host.setFrameSize(NSSize(width: width, height: 640))
                var previous: NSRect?
                for section in [LibrarySection.downloads, .media] {
                    store.librarySection = section
                    try await settle(host)
                    host.layoutSubtreeIfNeeded()
                    let region = try XCTUnwrap(
                        descendants(host).compactMap { $0 as? SidebarSwipeRegion.SwipeView }.first)
                    let panel = region.convert(region.bounds, to: host)
                    let view = page.nativeView
                    let area = view.convert(view.bounds, to: host)
                    XCTAssertTrue(view.isDescendant(of: host))
                    XCTAssertFalse(view.isHiddenOrHasHiddenAncestor)
                    XCTAssertEqual(panel.minX, host.bounds.minX, accuracy: 0.5)
                    XCTAssertEqual(area.minX, panel.maxX, accuracy: 1)
                    XCTAssertEqual(area.maxX, host.bounds.maxX, accuracy: 1)
                    XCTAssertGreaterThanOrEqual(area.width, 279)
                    if let previous { XCTAssertEqual(area, previous) }
                    previous = area
                }
            }
            LibraryView.dismiss(store, reduceMotion: true)
            XCTAssertEqual(store.sidebarVisible, pinned)
            XCTAssertEqual(store.sidebarPosition, side)
            XCTAssertTrue(store.selectedPage === page)
        }
    }

    @MainActor
    func testSpacesFillsWindowAfterSwitchingFromDownloadsAndResizing() async throws {
        for (pinned, side) in [(false, SidebarPosition.left), (false, .right), (true, .left), (true, .right)] {
            let (store, directory) = fixture()
            defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
            try store.completeOnboarding()
            store.setSidebarPosition(side)
            if !pinned { store.toggleSidebar() }
            store.librarySection = .downloads
            let host = NSHostingView(
                rootView: AvenView(store: store, promptWindow: { nil })
                    .transaction { $0.disablesAnimations = true })
            host.frame = NSRect(x: 0, y: 0, width: 1000, height: 640)
            host.layoutSubtreeIfNeeded()
            store.librarySection = .spaces
            for width: CGFloat in [1000, 720] {
                host.setFrameSize(NSSize(width: width, height: 640))
                host.layoutSubtreeIfNeeded()
                await Task.yield()
                host.layoutSubtreeIfNeeded()
                let region = try XCTUnwrap(descendants(host).compactMap { $0 as? SidebarSwipeRegion.SwipeView }.first)
                let panel = region.convert(region.bounds, to: host)
                XCTAssertEqual(host.bounds.width, width, accuracy: 0.5)
                XCTAssertEqual(panel.minX, host.bounds.minX, accuracy: 0.5)
                XCTAssertEqual(panel.maxX, host.bounds.maxX, accuracy: 0.5)
            }
            LibraryView.dismiss(store, reduceMotion: true)
            XCTAssertEqual(store.sidebarVisible, pinned)
        }
    }

    @MainActor
    func testDrawerGesturesInTheBrowserShellKeepSelectionAndLivePageIdentity() async throws {
        for (name, position, scheme) in [
            ("left-light", SidebarPosition.left, ColorScheme.light),
            ("right-dark", .right, .dark),
        ] {
            let (store, directory) = fixture()
            defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
            try store.completeOnboarding()
            store.setSidebarPosition(position)
            store.navigate("https://example.test/swipe")
            let tab = try XCTUnwrap(store.selectedTab?.id), space = store.space.id
            let page = QuickViewTestPage(tab.uuidString)
            store.pages[tab] = page
            let host = NSHostingView(
                rootView: AvenView(store: store).environment(\.colorScheme, scheme))
            host.frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            defer { window.contentView = nil; window.close() }
            try await settle(host)
            let region = try XCTUnwrap(descendants(host).compactMap { $0 as? SidebarSwipeRegion.SwipeView }.first)
            XCTAssertTrue(region.enabled)
            let session = try XCTUnwrap(region.session)
            let opening = try XCTUnwrap(session.begin(selection: space, spaces: store.workspace.spaces.map(\.id)))
            XCTAssertTrue(session.update(opening.id, amount: 0.5, finished: false, store: store))
            try await settle(host)
            try save(host, name: name + "-opening")
            XCTAssertNil(store.librarySection)
            XCTAssertTrue(session.update(opening.id, amount: 1, finished: true, store: store))
            try await settle(host)
            XCTAssertEqual(store.librarySection, .downloads)
            XCTAssertNil(session.swipe)
            try save(host, name: name + "-downloads")
            store.librarySection = .media
            try await settle(host)
            let mediaRegion = try XCTUnwrap(descendants(host).compactMap { $0 as? SidebarSwipeRegion.SwipeView }.first)
            XCTAssertTrue(mediaRegion.enabled)
            let closing = try XCTUnwrap(
                session.begin(
                    selection: space, spaces: store.workspace.spaces.map(\.id),
                    librarySection: .media))
            XCTAssertTrue(session.update(closing.id, amount: -0.5, finished: false, store: store))
            try await settle(host)
            try save(host, name: name + "-closing")
            XCTAssertTrue(session.update(closing.id, amount: -1, finished: true, store: store))
            try await settle(host)
            XCTAssertNil(store.librarySection)
            XCTAssertEqual(store.space.id, space)
            XCTAssertEqual(store.selectedTab?.id, tab)
            XCTAssertTrue(store.selectedPage === page)
            XCTAssertNil(session.swipe)
        }
    }

    @MainActor
    private func descendants(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap { descendants($0) }
    }

    @MainActor
    private func save(_ host: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["AVEN_SWIPE_RENDER_DIR"] else { return }
        let directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bitmap(host).representation(using: .png, properties: [:])?.write(
            to: directory.appendingPathComponent(name + ".png"))
    }

    @MainActor
    func testSettlingCommitsOnlyOnceAndCancellationIgnoresOldCallbacks() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id), session = SidebarSwipeSession()
        let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
        XCTAssertTrue(session.update(swipe.id, amount: -0.8, finished: false, store: store))
        XCTAssertEqual(store.space.id, ids[0], "Preview must not load or select the neighboring Space")
        XCTAssertTrue(session.update(swipe.id, amount: 0, finished: true, store: store))
        XCTAssertEqual(store.space.id, ids[0], "A reversed or short swipe returns to its source")
        session.cancel()
        XCTAssertFalse(session.update(swipe.id, amount: -1, finished: true, store: store))
        let flick = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
        XCTAssertTrue(session.update(flick.id, amount: -0.12, finished: false, store: store))
        XCTAssertTrue(session.update(flick.id, amount: -1, finished: true, store: store))
        XCTAssertEqual(store.space.id, ids[1], "AppKit's settled endpoint commits exactly one neighboring Space")
        XCTAssertFalse(session.update(flick.id, amount: -1, finished: true, store: store))
        XCTAssertEqual(store.space.id, ids[1])
        session.cancel()
        let interrupted = try XCTUnwrap(session.begin(selection: ids[1], spaces: ids))
        store.selectSpace(ids[2])
        XCTAssertFalse(session.update(interrupted.id, amount: 1, finished: true, store: store))
        XCTAssertEqual(store.space.id, ids[2], "A stale gesture must not undo another selection")
        session.selectionAnimating = true
        XCTAssertNil(session.begin(selection: ids[2], spaces: ids))
    }

    @MainActor
    func testEscapeIsConsumedOnlyByItsWindowAndRemovingTheRegionCancelsTracking() async throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let session = SidebarSwipeSession(), region = SidebarSwipeRegion.SwipeView()
        region.store = store
        region.session = session
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 400), styleMask: .titled,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = region
        window.orderBack(nil)
        defer { region.stop(); window.contentView = nil; window.close() }
        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ))
        let foreign = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ))
        let ids = store.workspace.spaces.map(\.id)
        XCTAssertNotNil(session.begin(selection: ids[0], spaces: ids))
        XCTAssertTrue(region.consume(foreign) === foreign)
        XCTAssertNotNil(session.swipe)
        XCTAssertNil(region.consume(escape), "Escape cancels the swipe before the browser handles it")
        XCTAssertNil(session.swipe)
        XCTAssertTrue(region.consume(escape) === escape)
        XCTAssertNotNil(session.begin(selection: ids[0], spaces: ids))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertNil(session.swipe)
        XCTAssertNotNil(session.begin(selection: ids[0], spaces: ids))
        region.presentedSwipeID = session.swipe?.id
        region.stop()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertNil(session.swipe)
        XCTAssertEqual(store.space.id, ids[0])
        let newer = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
        region.stop()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(session.swipe?.id, newer.id, "A retiring region cannot cancel a newer gesture")
    }

    @MainActor
    func testNeighborPreviewReadsTheCurrentRedactedSpaceAndDoesNotUnlockIt() async throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let profile = AvenProfile(name: "Protected profile")
        store.workspace.profiles.append(profile)
        store.workspace.spaces[1].profileID = profile.id
        store.workspace.spaces[1].protection = .init(method: .password)
        let secret = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/secret")), title: "Secret tab")
        store.workspace.spaces[1].tabs = [secret]
        let ids = store.workspace.spaces.map(\.id), session = SidebarSwipeSession()
        var rendered = [UUID: AvenSpace]()
        var reducedMotion: Bool?
        let host = NSHostingView(
            rootView: SidebarSpaces(store: store, swipeSession: session) { space in
                let _ = rendered.updateValue(space, forKey: space.id)
                Text(space.name)
            }.background(ReduceMotionProbe { reducedMotion = $0 }))
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        let reduced = try XCTUnwrap(reducedMotion)
        XCTAssertNotNil(rendered[ids[0]])
        XCTAssertTrue(store.isSpaceLocked(ids[1]))
        let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
        XCTAssertTrue(session.update(swipe.id, amount: -0.4, finished: false, store: store))
        try await settle(host)
        XCTAssertTrue(store.presentationWorkspace.spaces[1].tabs.isEmpty)
        if reduced {
            XCTAssertNil(rendered[ids[1]], "Reduce Motion keeps the neighbor offscreen until selection")
        } else {
            XCTAssertTrue(try XCTUnwrap(rendered[ids[1]]).tabs.isEmpty)
        }
        XCTAssertEqual(store.workspace.spaces[1].tabs.map(\.id), [secret.id])
        rendered.removeAll()
        XCTAssertTrue(session.update(swipe.id, amount: -0.4, phase: .ended, finished: false, store: store))
        XCTAssertTrue(store.isSpaceLocked(ids[1]))
        XCTAssertTrue(session.update(swipe.id, amount: -1, finished: true, store: store))
        try await settle(host)
        XCTAssertEqual(store.space.id, ids[1])
        XCTAssertTrue(store.isSpaceLocked(ids[1]))
        XCTAssertTrue(try XCTUnwrap(rendered[ids[1]]).tabs.isEmpty)
        XCTAssertTrue(store.presentationWorkspace.spaces[1].tabs.isEmpty)
    }

    @MainActor
    func testUnmountingAnActiveGestureLeavesTheSelectionUntouched() async throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let session = SidebarSwipeSession(), ids = store.workspace.spaces.map(\.id)
        let host = NSHostingView(
            rootView: AnyView(
                SidebarSpaces(store: store, swipeSession: session) { Text($0.name) }
                    .background(SidebarSwipeRegion(store: store, session: session, enabled: true))))
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
        XCTAssertTrue(session.update(swipe.id, amount: -0.4, finished: false, store: store))
        try await settle(host)
        host.rootView = AnyView(Color.clear)
        try await settle(host)
        XCTAssertNil(session.swipe)
        XCTAssertEqual(store.space.id, ids[0])
        XCTAssertFalse(session.update(swipe.id, amount: -1, finished: true, store: store))
    }

    @MainActor
    func testPanelsTrackWithoutMovingThePageAndDoNotReplayTheButtonSlide() async throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.workspace.spaces.map(\.id)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        do {
            let session = SidebarSwipeSession()
            let host = NSHostingView(
                rootView: SidebarSpaces(store: store, swipeSession: session) { space in
                    (space.id == ids[0] ? Color.red : Color.blue)
                })
            host.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            defer { window.contentView = nil; window.close() }
            try await settle(host)
            let swipe = try XCTUnwrap(session.begin(selection: ids[0], spaces: ids))
            XCTAssertTrue(session.update(swipe.id, amount: -0.5, finished: false, store: store))
            try await settle(host)
            XCTAssertGreaterThan(try color(host, x: 40).redComponent, 0.9)
            let entering = try color(host, x: 280)
            XCTAssertGreaterThan(reduced ? entering.redComponent : entering.blueComponent, 0.9)
            XCTAssertEqual(store.space.id, ids[0])
            if let path = ProcessInfo.processInfo.environment["AVEN_SWIPE_RENDER_DIR"] {
                let directory = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let image = try bitmap(host)
                try image.representation(using: .png, properties: [:])?.write(
                    to: directory.appendingPathComponent(reduced ? "reduced.png" : "tracking.png"))
            }
            XCTAssertTrue(session.update(swipe.id, amount: -1, finished: true, store: store))
            try await settle(host)
            XCTAssertNil(session.swipe)
            XCTAssertFalse(session.selectionAnimating, "Native settling must not replay the button slide")
            XCTAssertEqual(store.space.id, ids[1])
            XCTAssertGreaterThan(try color(host, x: 40).blueComponent, 0.9)
            store.selectSpace(ids[0])
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    @MainActor
    private func fixture() -> (AvenStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let profile = store.workspace.profiles[0].id
        store.workspace.spaces = (1...3).map { AvenSpace(name: "Space \($0)", profileID: profile) }
        store.workspace.selectedSpaceID = store.workspace.spaces[0].id
        return (store, directory)
    }

    private func scroll(
        x: Int32, y: Int32, phase: NSEvent.Phase = .changed,
        momentum: NSEvent.Phase = [], precise: Bool = true
    ) throws -> NSEvent {
        let event = try XCTUnwrap(
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: precise ? 1 : 0)
        let scrollPhase: CGScrollPhase?
        switch phase {
        case .began: scrollPhase = .began
        case .changed: scrollPhase = .changed
        case .ended: scrollPhase = .ended
        case .cancelled: scrollPhase = .cancelled
        case .mayBegin: scrollPhase = .mayBegin
        default: scrollPhase = nil
        }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(scrollPhase?.rawValue ?? 0))
        event.setIntegerValueField(
            .scrollWheelEventMomentumPhase,
            value: momentum == .changed ? 2 : 0)  // CoreGraphics Continue differs from NSEvent.Phase.changed.
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    @MainActor
    private func settle(_ host: NSView) async throws {
        try await Task.sleep(for: .milliseconds(80))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }

    @MainActor
    private func bitmap(_ host: NSView) throws -> NSBitmapImageRep {
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    @MainActor
    private func color(_ host: NSView, x: Int) throws -> NSColor {
        let image = try bitmap(host), scale = image.pixelsWide / 320
        return try XCTUnwrap(image.colorAt(x: x * scale, y: 200 * scale)?.usingColorSpace(.sRGB))
    }
}

private struct SwipeTransactionProbe: NSViewRepresentable {
    let record: (Transaction) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { record(context.transaction) }
}
