import AppKit
import AvenBridge
import Observation
import os
import Combine
import XCTest

@testable import AvenKit

@MainActor
final class PageLoadPresentationTests: XCTestCase {
    func testLoadingBadgeUpdatesWithoutRefreshingEitherWindow() throws {
        try withLoadingPage { store, page, id in
            let windows = RegularWindows(primary: store)
            let second = store.makeRegularWindowStore()
            windows.add(second)
            defer { windows.remove(second) }
            store.pageDidChange(page.identifier)
            let badge = try XCTUnwrap(store.pageLoad(for: id))
            XCTAssertTrue(second.pageLoad(for: id) === badge)
            var changes = 0
            var otherChanges = 0
            let primary = store.objectWillChange.sink { changes += 1 }
            let secondary = second.objectWillChange.sink { otherChanges += 1 }
            defer { primary.cancel(); secondary.cancel() }
            for tick in 1...60 {
                page.loadingProgress = Double(tick) / 60
                store.pageDidChange(page.identifier)
                XCTAssertEqual(badge.progress, page.loadingProgress)
            }
            XCTAssertEqual(changes, 0)
            XCTAssertEqual(otherChanges, 0)
            let original = try XCTUnwrap(store.tab(id))
            var published: [String] = []
            let snapshots = second.$workspace.dropFirst().sink {
                published.append($0.spaces.flatMap(\.tabs).first { $0.id == id }?.title ?? "")
            }
            defer { snapshots.cancel() }
            page.title = "New title"
            store.pageDidChange(page.identifier)
            XCTAssertEqual(store.tabForDisplay(original).displayTitle, page.title)
            XCTAssertEqual(second.tabForDisplay(original).displayTitle, page.title)
            page.favicon = NSImage(systemSymbolName: "star", accessibilityDescription: nil)
            store.pageDidChange(page.identifier)
            let data = try XCTUnwrap(badge.favicon)
            XCTAssertEqual(second.tabForDisplay(original).faviconData, data)
            let destination = try XCTUnwrap(URL(string: "https://other.test/final"))
            page.url = destination
            store.pageDidChange(page.identifier)
            XCTAssertEqual(second.tabForDisplay(original).url, destination)
            XCTAssertEqual(store.tabForDisplay(original).url, destination)
            XCTAssertEqual(badge.committedURL, destination)
            let urls = [original.url.absoluteString, destination.absoluteString]
            page.navigationHistory = ["urls": urls, "selectedIndex": 1]
            page.loading = false
            store.pageDidChange(page.identifier)
            XCTAssertFalse(badge.loading)
            XCTAssertFalse(store.readerAvailable)
            XCTAssertTrue(store.canToggleReader)
            XCTAssertGreaterThan(page.readerExtractions, 0)
            XCTAssertNotNil(store.workspace.tabNavigation?[id])
            XCTAssertEqual(second.workspace.tabNavigation?[id], store.workspace.tabNavigation?[id])
            page.title = "Late title"
            store.pageDidChange(page.identifier)
            XCTAssertEqual(second.tabForDisplay(original).title, page.title)
            XCTAssertEqual(published.last, page.title)
            XCTAssertEqual(changes, 0)
            XCTAssertEqual(otherChanges, 0)
            page.loading = true
            store.pageDidChange(page.identifier)
            XCTAssertTrue(badge.loading)
            XCTAssertFalse(store.canToggleReader)
            XCTAssertEqual(changes, 0)
            XCTAssertEqual(otherChanges, 0)
        }
    }

    func testLateReaderDetectionUpdatesAvailabilityWithoutAWindowRefresh() throws {
        try withLoadingPage { store, page, _ in
            store.pageDidChange(page.identifier)
            page.postponeReaderExtraction = true
            var changes = 0
            let subscription = store.objectWillChange.sink { changes += 1 }
            defer { subscription.cancel() }
            page.loading = false
            store.pageDidChange(page.identifier)
            XCTAssertFalse(store.readerAvailable)
            let available = OSAllocatedUnfairLock(initialState: false)
            withObservationTracking {
                _ = store.readerAvailable
            } onChange: {
                available.withLock { $0 = true }
            }
            let complete = try XCTUnwrap(page.readerCallbacks.last)
            complete(["title": "Article", "blocks": [["text": "Text.", "heading": false]]])
            XCTAssertTrue(available.withLock { $0 })
            XCTAssertTrue(store.readerAvailable)
            XCTAssertEqual(changes, 0)
        }
    }

    func testLocalControlsAndWindowWideExceptionsWhileLoading() throws {
        try withLoadingPage { store, page, id in
            store.pageDidChange(page.identifier)
            var changes = 0
            let subscription = store.objectWillChange.sink { changes += 1 }
            defer { subscription.cancel() }
            @MainActor func expectRefresh(_ change: () -> Void, line: UInt = #line) {
                let previous = changes
                change()
                page.loadingProgress += 0.02
                store.pageDidChange(page.identifier)
                XCTAssertGreaterThan(changes, previous, line: line)
            }
            page.title = "Loaded title"
            let controls = try XCTUnwrap(store.pageLoad(for: id))
            page.url = URL(string: "https://example.test/next")
            page.hasCertificate = true
            page.connectionSecurity = .secure
            page.canGoBack = true
            page.canGoForward = true
            page.zoomFactor = 1.5
            page.findMatchCount = 4
            page.findActiveMatch = 2
            page.blockedAds = 2
            page.blockedTrackers = 3
            page.extensionActions = [["id": "action"]]
            store.pageDidChange(page.identifier)
            XCTAssertEqual(controls.url, page.url)
            XCTAssertEqual(controls.site?.security, .secure)
            XCTAssertEqual(controls.site?.zoom, 1.5)
            XCTAssertTrue(controls.site?.certificate == true && controls.canGoBack && controls.canGoForward)
            XCTAssertEqual(controls.matches, 4)
            XCTAssertEqual(controls.activeMatch, 2)
            XCTAssertEqual(controls.blockedAds, 2)
            XCTAssertEqual(controls.blockedTrackers, 3)
            XCTAssertEqual(controls.extensions?.count, 1)
            XCTAssertEqual(changes, 0)
            expectRefresh { page.capturingCamera = true }
            expectRefresh { page.capturingCamera = false }
            expectRefresh { page.mediaKind = .video }
            expectRefresh { page.mediaPlaying = true }
            expectRefresh { page.mediaKind = .none }
            expectRefresh { page.failure = "Load error" }
            XCTAssertEqual(store.tab(id)?.title, "Loaded title")
            XCTAssertEqual(store.tab(id)?.url, page.url)
        }
    }

    func testRedirectPreservesCustomTitleScopeAndRefreshesDeveloperLayout() throws {
        try withLoadingPage { store, page, id in
            let index = try XCTUnwrap(store.workspace.tabLocation(id))
            let first = try XCTUnwrap(page.url)
            store.workspace.spaces[index.space].tabs[index.tab].customTitle = "Saved title"
            store.pageDidChange(page.identifier)
            let original = try XCTUnwrap(store.tab(id))
            var changes = 0
            let subscription = store.objectWillChange.sink { changes += 1 }
            defer { subscription.cancel() }
            page.url = URL(string: "https://other.example/redirect")
            page.title = "Destination"
            store.pageDidChange(page.identifier)
            XCTAssertEqual(store.tabForDisplay(original).displayTitle, "Destination")
            page.url = first
            store.pageDidChange(page.identifier)
            XCTAssertEqual(store.tabForDisplay(original).displayTitle, "Saved title")
            XCTAssertEqual(changes, 0)
            page.url = URL(string: "http://localhost:8080")
            store.pageDidChange(page.identifier)
            XCTAssertTrue(store.developerMode)
            XCTAssertGreaterThan(changes, 0)
        }
    }

    func testCommitThatResolvesPendingNavigationStillRefreshes() throws {
        try withLoadingPage { store, page, id in
            let position = try XCTUnwrap(store.workspace.tabLocation(id))
            store.workspace.spaces[position.space].tabs[position.tab].pendingWebNavigation = true
            page.url = URL(string: "https://example.test/committed")
            store.pageDidChange(page.identifier)
            XCTAssertNotEqual(store.tab(id)?.url, page.url)
            var changes = 0
            let subscription = store.objectWillChange.sink { changes += 1 }
            defer { subscription.cancel() }
            page.loading = false
            store.pageDidChange(page.identifier)
            XCTAssertEqual(store.tab(id)?.url, page.url)
            XCTAssertNil(store.tab(id)?.pendingWebNavigation)
            XCTAssertGreaterThan(changes, 0)
        }
    }

    func testOrdinaryWorkspaceEditsStillInvalidateAndKeepCustomLabels() throws {
        try withLoadingPage { store, page, id in
            store.pageDidChange(page.identifier)
            var changes = 0
            let subscription = store.objectWillChange.sink { changes += 1 }
            defer { subscription.cancel() }
            let position = try XCTUnwrap(store.workspace.tabLocation(id))
            store.workspace.spaces[position.space].tabs[position.tab].customTitle = "My label"
            let edited = try XCTUnwrap(store.tab(id))
            XCTAssertGreaterThan(changes, 0)
            let before = changes
            page.title = "Site title"
            store.pageDidChange(page.identifier)
            XCTAssertEqual(changes, before)
            XCTAssertEqual(store.tabForDisplay(edited).title, page.title)
            XCTAssertEqual(store.tabForDisplay(edited).displayTitle, "My label")
            page.accessLocked = true
            store.pageDidChange(page.identifier)
            XCTAssertNil(store.pageLoad(for: id))
        }
    }

    func testReplacingAndRemovingLoadingPageDiscardsItsBadge() throws {
        try withLoadingPage { store, page, id in
            store.pageDidChange(page.identifier)
            let old = try XCTUnwrap(store.pageLoad(for: id))
            let replacement = TestPage(page.identifier)
            replacement.loading = true
            replacement.loadingProgress = 0.2
            store.pages[id] = replacement
            XCTAssertNil(store.pageLoad(for: id))
            store.pageDidChange(page.identifier)
            let new = try XCTUnwrap(store.pageLoad(for: id))
            XCTAssertFalse(old === new)
            XCTAssertEqual(new.progress, 0.2)
            store.pages[id] = nil
            XCTAssertNil(store.pageLoad(for: id))
        }
    }

    func testRecreatedExtensionIconsOnlyRefreshWhenPixelsChange() throws {
        try withLoadingPage { store, page, _ in
            @MainActor func update(_ color: NSColor) {
                let image = NSImage(size: NSSize(width: 16, height: 16))
                image.lockFocus()
                color.setFill()
                NSRect(x: 0, y: 0, width: 16, height: 16).fill()
                image.unlockFocus()
                page.extensionActions = [["id": "action", "icon": image]]
                page.loadingProgress += 0.1
                store.pageDidChange(page.identifier)
            }
            update(.blue)
            var changes = 0
            let subscription = store.objectWillChange.sink { changes += 1 }
            defer { subscription.cancel() }
            let notified = OSAllocatedUnfairLock(initialState: false)
            withObservationTracking {
                _ = store.selectedPageLoad?.extensions
            } onChange: {
                notified.withLock { $0 = true }
            }
            update(.blue)
            XCTAssertFalse(notified.withLock { $0 })
            update(.red)
            XCTAssertTrue(notified.withLock { $0 })
            XCTAssertEqual(changes, 0)
        }
    }

    func testSlowWriterKeepsOnlyNewestWaitingSnapshotForEachWorkspace() {
        let writer = WorkspaceWriter()
        let first = URL(fileURLWithPath: "/first")
        let second = URL(fileURLWithPath: "/second")
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let values = OSAllocatedUnfairLock(initialState: [Int]())
        writer.enqueue(first) {
            started.signal()
            _ = release.wait(timeout: .now() + 5)
            values.withLock { $0.append(0) }
        }
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        for number in 1...100 {
            writer.enqueue(first) { values.withLock { $0.append(number) } }
            writer.enqueue(second) { values.withLock { $0.append(-number) } }
        }
        release.signal()
        writer.sync { values.withLock { $0.append(101) } }
        XCTAssertEqual(values.withLock { $0 }, [0, 100, -100, 101])
    }

    func testPageUpdatesFlushOnShutdownAndKeepLastTitle() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: TestEngine(), stateURL: path)
        store.navigate("https://example.test/loading")
        let page = try XCTUnwrap(store.selectedPage as? TestPage)
        page.loading = true
        for tick in 1...20 {
            page.title = "Document \(tick)"
            store.pageDidChange(page.identifier)
        }
        store.shutdown()
        let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
        XCTAssertEqual(saved.spaces.flatMap(\.tabs).first { $0.id.uuidString == page.identifier }?.title, "Document 20")
    }

    private func withLoadingPage(_ body: (AvenStore, TestPage, UUID) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/loading")
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = try XCTUnwrap(store.selectedPage as? TestPage)
        page.loading = true
        page.loadingProgress = 0
        try body(store, page, id)
    }
}
