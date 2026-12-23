import AppKit
@testable import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class TabSwitcherTests: XCTestCase {
    @MainActor
    private func fixture() -> (AvenStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        return (store, directory)
    }

    func testGalleryFitsInMinimumAndWideWindows() {
        for width: CGFloat in [560, 800, 1100, 1700, 2500] {
            for count in 1...7 {
                let layout = TabGalleryLayout(available: width, count: count)
                XCTAssertLessThanOrEqual(layout.panelWidth(count: count), width - 24)
                XCTAssertGreaterThanOrEqual(layout.width, 66)
                XCTAssertLessThanOrEqual(layout.width, 232)
                XCTAssertGreaterThanOrEqual(layout.previewHeight, 48)
            }
        }
    }

    @MainActor
    func testGallerySamplesVisiblePageOnlyAndRejectsStaleImages() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let url = try XCTUnwrap(URL(string: "https://example.test/one"))
        let tab = AvenTab(url: url)
        let other = AvenTab(url: url)
        store.workspace.spaces[0].tabs = [tab, other]
        store.workspace.spaces[0].selectedTabID = tab.id
        let page = QuickViewTestPage(tab.id.uuidString)
        let background = QuickViewTestPage(other.id.uuidString)
        page.url = url
        background.url = url
        store.pages = [tab.id: page, other.id: background]
        let previews = TabPreviews()
        XCTAssertNil(TabPreviews.source(tab.id, in: store))
        store.updatePreferences { $0.tabSwitcher.layout = .gallery }
        let source = try XCTUnwrap(TabPreviews.source(tab.id, in: store))
        previews.capture(source, in: store)
        XCTAssertTrue(page.screenshotRegions.isEmpty)
        page.screenshotViewport = NSRect(x: 0, y: 0, width: 1200, height: 800)
        background.screenshotViewport = page.screenshotViewport
        previews.capture(try XCTUnwrap(TabPreviews.source(other.id, in: store)), in: store)
        XCTAssertTrue(background.screenshotRegions.isEmpty)
        page.screenshotImage = NSImage(size: page.screenshotViewport.size, flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }
        previews.capture(source, in: store)
        let image = try XCTUnwrap(previews.image(for: tab.id, in: store))
        XCTAssertLessThanOrEqual(image.size.width, 480)
        XCTAssertLessThanOrEqual(image.size.height, 320)
        XCTAssertNil(previews.image(for: other.id, in: store))
        page.accessLocked = true
        XCTAssertNil(previews.image(for: tab.id, in: store))
        page.accessLocked = false
        page.url = URL(string: "https://example.test/next")
        XCTAssertNil(previews.image(for: tab.id, in: store))
        page.url = url
        store.pages[tab.id] = background
        XCTAssertNil(previews.image(for: tab.id, in: store))
        previews.clear()
        store.pages[tab.id] = page
        XCTAssertNil(previews.image(for: tab.id, in: store))
    }

    @MainActor
    private func captureTab(in store: AvenStore, previews: TabPreviews) throws -> AvenTab {
        let url = try XCTUnwrap(URL(string: "https://example.test/private-path?token=test"))
        let tab = AvenTab(url: url, title: "Sample")
        store.workspace.spaces[0].tabs = [tab]
        store.workspace.spaces[0].selectedTabID = tab.id
        store.workspace.preferences = BrowserPreferences()
        store.workspace.preferences?.tabSwitcher.layout = .gallery
        let page = QuickViewTestPage(tab.id.uuidString)
        page.url = url
        page.screenshotViewport = NSRect(x: 0, y: 0, width: 700, height: 500)
        page.screenshotImage = NSImage(size: page.screenshotViewport.size, flipped: false) { rect in
            NSColor.systemPurple.setFill()
            rect.fill()
            return true
        }
        store.pages[tab.id] = page
        previews.capture(try XCTUnwrap(TabPreviews.source(tab.id, in: store)), in: store)
        XCTAssertNotNil(previews.image(for: tab.id, in: store))
        return tab
    }

    @MainActor
    func testPressureDropsOlderThumbnailsAndKeepsRecentOnes() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let previews = TabPreviews()
        let tabs = try (0..<9).map { _ in try captureTab(in: store, previews: previews) }
        store.workspace.spaces[0].tabs = tabs
        XCTAssertNotNil(previews.image(for: tabs[0].id, in: store))
        previews.trim()
        XCTAssertTrue(tabs.prefix(2).allSatisfy { previews.image(for: $0.id, in: store) == nil })
        XCTAssertTrue(tabs.suffix(7).allSatisfy { previews.image(for: $0.id, in: store) != nil })
    }

    @MainActor
    func testPreviewSurvivesUnloadReloadAndWorkspaceRestart() async throws {
        let (store, directory) = fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previews = TabPreviews()
        let tab = try captureTab(in: store, previews: previews)
        let key = try XCTUnwrap(TabPreviews.key(tab.id, in: store))
        let page = try XCTUnwrap(store.pages[tab.id] as? QuickViewTestPage)
        page.loading = true
        XCTAssertNotNil(previews.image(for: tab.id, in: store))
        store.pages.removeAll()
        XCTAssertNotNil(previews.image(for: tab.id, in: store))
        let state = store.workspaceURL
        try store.workspace.save(to: state)
        await previews.restore(in: store)
        let cache = TabPreviewCache(workspace: state)
        let names = try FileManager.default.contentsOfDirectory(atPath: cache.directory.path)
        XCTAssertEqual(names, [key.filename])
        XCTAssertFalse(key.filename.contains("example"))
        store.shutdown()
        let next = AvenStore(engine: nil, stateURL: state)
        defer { next.shutdown() }
        XCTAssertTrue(next.pages.isEmpty)
        let restored = TabPreviews()
        await restored.restore(in: next)
        XCTAssertNotNil(restored.image(for: tab.id, in: next))
        XCTAssertTrue(next.pages.isEmpty)
        next.workspace.spaces[0].tabs[0].url = try XCTUnwrap(URL(string: "https://other.test/"))
        XCTAssertNil(restored.image(for: tab.id, in: next))
        await restored.restore(in: next)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.directory.path), [])
    }

    @MainActor
    func testPrivateAndProtectedGalleryPreviewsAreMemoryOnly() async throws {
        for isPrivate in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let access = PrivateSpaces(deviceAvailable: { true })
            let store = AvenStore(
                engine: nil, stateURL: directory.appendingPathComponent("workspace.json"),
                privateProfile: isPrivate ? AvenProfile(name: "Private") : nil, privateSpaces: access)
            defer { store.shutdown() }
            if !isPrivate {
                store.workspace.spaces[0].protection = .init(method: .deviceOwner, storageVersion: 2)
                let space = store.space
                let unlocked = await access.unlock(space, secret: "", preparing: { _ in space.protection })
                XCTAssertTrue(unlocked)
            }
            let previews = TabPreviews()
            let tab = try captureTab(in: store, previews: previews)
            let key = try XCTUnwrap(TabPreviews.key(tab.id, in: store))
            XCTAssertFalse(key.persistent)
            store.pages.removeAll()
            XCTAssertNotNil(previews.image(for: tab.id, in: store))
            let cache = TabPreviewCache(workspace: store.workspaceURL)
            let images = await cache.restore([key], pruneMissing: false)
            XCTAssertTrue(images.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.directory.path))
            if !isPrivate {
                access.lock(store.space.id)
                XCTAssertNil(previews.image(for: tab.id, in: store))
            }
        }
    }

    @MainActor
    func testTurningOffGalleryRetiresSavedImagesAndCorruptImagesAreIgnored() async throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previews = TabPreviews()
        let tab = try captureTab(in: store, previews: previews)
        let cache = TabPreviewCache(workspace: store.workspaceURL)
        let key = try XCTUnwrap(TabPreviews.key(tab.id, in: store))
        await previews.restore(in: store)
        let url = cache.directory.appendingPathComponent(key.filename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try Data("bad image".utf8).write(to: url)
        let fresh = TabPreviews()
        await fresh.restore(in: store, ids: [tab.id])
        XCTAssertNil(fresh.image(for: tab.id, in: store))
        store.workspace.preferences?.tabSwitcher.layout = .list
        await previews.restore(in: store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(previews.image(for: tab.id, in: store))
    }

    @MainActor
    func testBoundedSnapshotRemainsFixedAndCommitUsesCurrentScope() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let items = (1...5).map { AvenTab(url: url, title: "Tab \($0)") }
        store.workspace.spaces[0].tabs = items
        store.workspace.spaces[0].selectedTabID = items[0].id
        var work = AvenSpace(name: "Work", profileID: store.space.profileID)
        var previous = AvenTab(url: url, title: "Previous")
        previous.lastVisitedAt = Date()
        work.tabs = [previous]
        store.workspace.spaces.append(work)
        store.updatePreferences { $0.tabSwitcher.count = .three }
        store.cycleRecentTabs()
        XCTAssertEqual(store.recentTabIDs, [items[0].id, previous.id, items[1].id])
        XCTAssertEqual(store.recentTabIndex, 1)
        store.workspace.spaces[0].tabs.reverse()
        store.cycleRecentTabs()
        XCTAssertEqual(store.recentTabIDs, [items[0].id, previous.id, items[1].id])
        store.cycleRecentTabs()
        XCTAssertEqual(store.recentTabIndex, 0)
        store.cycleRecentTabs(backward: true)
        XCTAssertEqual(store.recentTabIndex, 2)
        store.updatePreferences { $0.tabSwitcher.scope = .currentSpace }
        store.finishRecentTabs(selecting: previous.id)
        XCTAssertEqual(store.selectedTab?.id, items[0].id)
        store.cycleRecentTabs()
        XCTAssertFalse(store.recentTabIDs.contains(previous.id))
        store.finishRecentTabs(commit: false)
        XCTAssertTrue(store.recentTabIDs.isEmpty)
    }

    @MainActor
    func testPreviousAcrossSpacesWithoutVisitDatesAndLockedSpaceExclusion() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let a = AvenTab(url: url), b = AvenTab(url: url), c = AvenTab(url: url)
        store.workspace.spaces[0].tabs = [a, b]
        store.workspace.spaces[0].selectedTabID = b.id
        var other = AvenSpace(name: "Work", profileID: store.space.profileID)
        other.tabs = [c]
        other.selectedTabID = c.id
        store.workspace.spaces.append(other)
        store.selectSpace(other.id)
        store.cycleRecentTabs()
        XCTAssertEqual(store.recentTabIDs, [c.id, b.id, a.id])
        store.finishRecentTabs()
        XCTAssertEqual(store.selectedTab?.id, b.id)
        store.cycleRecentTabs()
        XCTAssertEqual(store.recentTabIDs, [b.id, c.id, a.id])
        store.finishRecentTabs(commit: false)
        let protected = AvenProfile(name: "Locked")
        store.workspace.profiles.append(protected)
        store.workspace.spaces[1].profileID = protected.id
        store.workspace.spaces[1].protection = .init(method: .password)
        store.cycleRecentTabs()
        XCTAssertEqual(store.recentTabIDs, [b.id, a.id])
    }

    @MainActor
    func testClosingHighlightedTabShrinksHeldSetAndDoesNotPullInAnotherTab() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let tabs = (1...6).map { AvenTab(url: url, title: "Tab \($0)") }
        store.workspace.spaces[0].tabs = tabs
        store.workspace.spaces[0].selectedTabID = tabs[0].id
        store.updatePreferences { $0.tabSwitcher.count = .three }
        store.cycleRecentTabs()
        XCTAssertEqual(store.recentTabIDs, Array(tabs.prefix(3)).map(\.id))
        store.closeTab(tabs[1].id)
        XCTAssertEqual(store.recentTabIDs, [tabs[0].id, tabs[2].id])
        XCTAssertEqual(store.recentTabIndex, 1)
        store.finishRecentTabs()
        XCTAssertEqual(store.selectedTab?.id, tabs[2].id)
    }

    @MainActor
    func testSwitcherOffscreenLayouts() throws {
        let (store, directory) = fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let titles = ["Inbox", "Release notes", "Weather report", "Calendar", "Research", "Project board", "Recipes"]
        let tabs = titles.map { AvenTab(url: URL(string: "https://example.test")!, title: $0) }
        store.workspace.spaces[0].tabs = tabs
        store.workspace.spaces[0].selectedTabID = tabs[0].id
        let previews = TabPreviews()
        for configuration in ["list", "wide", "narrow"] {
            let width: CGFloat = configuration == "narrow" ? 560 : 1040
            store.updatePreferences {
                $0.tabSwitcher.layout = configuration == "list" ? .list : .gallery
                $0.tabSwitcher.count = configuration == "narrow" ? .seven : .five
            }
            store.cycleRecentTabs()
            if configuration != "list" {
                let page = QuickViewTestPage(tabs[0].id.uuidString)
                page.url = tabs[0].url
                page.screenshotViewport = NSRect(x: 0, y: 0, width: 480, height: 300)
                page.screenshotImage = NSImage(size: page.screenshotViewport.size, flipped: false) { rect in
                    NSColor.white.setFill()
                    rect.fill()
                    NSColor.systemBlue.setFill()
                    NSRect(x: 0, y: 240, width: 480, height: 60).fill()
                    NSColor.lightGray.setFill()
                    for y in stride(from: 40, to: 240, by: 36) {
                        NSRect(x: 30, y: y, width: 400, height: 12).fill()
                    }
                    return true
                }
                store.pages[tabs[0].id] = page
                previews.capture(try XCTUnwrap(TabPreviews.source(tabs[0].id, in: store)), in: store)
                store.pages.removeAll()
                XCTAssertNotNil(previews.image(for: tabs[0].id, in: store))
            }
            let renderer = ImageRenderer(
                content: RecentTabSwitcher(store: store, previews: previews)
                    .frame(width: width, height: 520)
                    .background(configuration == "wide" ? Color.black : Color.white)
                    .environment(\.colorScheme, configuration == "wide" ? .dark : .light))
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(image.width, Int(width))
            XCTAssertEqual(image.height, 520)
            if let path = ProcessInfo.processInfo.environment["AVEN_SWITCHER_RENDER_DIR"] {
                let url = URL(fileURLWithPath: path).appendingPathComponent(configuration + ".png")
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            }
            store.finishRecentTabs(commit: false)
        }
    }

    @MainActor
    func testSettingsMenuAlignment() throws {
        for dark in [false, true] {
            var preferences = BrowserPreferences().tabSwitcher
            if dark {
                preferences.layout = .gallery
                preferences.scope = .currentSpace
                preferences.count = .seven
            }
            let content = TabSwitcherSettings(preferences: .constant(preferences))
                .frame(width: 615)
                .padding(20)
                .background(Color(nsColor: .windowBackgroundColor))
                .buttonStyle(.bordered)
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: content)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            if let folder = ProcessInfo.processInfo.environment["AVEN_SWITCHER_RENDER_DIR"] {
                let png = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: png)
                let path = URL(fileURLWithPath: folder).appendingPathComponent(
                    dark ? "settings-dark.png" : "settings-light.png")
                try png.representation(using: .png, properties: [:])?.write(to: path)
            }
            func controls(_ view: NSView) -> [NSPopUpButton] {
                if let menu = view as? NSPopUpButton { return [menu] }
                return view.subviews.flatMap(controls)
            }
            let frames = controls(host).map { $0.convert($0.bounds, to: host) }
            XCTAssertEqual(frames.count, 3)
            XCTAssertEqual(Set(frames.map(\.maxX)).count, 1)
            XCTAssertGreaterThan(frames.first?.maxX ?? 0, host.bounds.width - 40)
        }
    }
}
