import AvenBridge
import AppKit
import QuartzCore
import XCTest
@testable import AvenKit

@MainActor
private final class SwitchingEngine: TestEngine {
    var spaceNetworkCapabilities: UInt { 511 }
    var ownerUpdates = 0
    var routeUpdates = 0
    func setNetworkSpace(_ space: String, forPage identifier: String) { ownerUpdates += 1 }
    func configureNetworks(_ snapshot: [String: Any], completion: @escaping @Sendable (Bool, String?) -> Void) {
        routeUpdates += 1
        completion(true, nil)
    }
}

@MainActor
final class TabSwitchPerformanceTests: XCTestCase {
    func testSpaceRetentionIncludesOnlyLoadedAccessiblePagesOwnedByThisWindow() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let windows = RegularWindows(primary: store)
        let profiles = [AvenProfile(name: "First"), AvenProfile(name: "Second"), AvenProfile(name: "Locked")]
        var workspace = store.workspace
        workspace.profiles = profiles
        workspace.spaces = profiles.enumerated().map { index, profile in
            var space = AvenSpace(name: profile.name, profileID: profile.id)
            space.tabs = [AvenTab(url: URL(string: "https://example.test/space-\(index)")!, title: profile.name)]
            space.selectedTabID = space.tabs[0].id
            return space
        }
        workspace.selectedSpaceID = workspace.spaces[0].id
        workspace.spaces[2].protection = SpaceProtectionSettings(method: .password)
        let ids = workspace.spaces.map { $0.tabs[0].id }
        let foreign = AvenTab(url: URL(string: "https://example.test/other-window")!, title: "Other window")
        let unavailable = AvenTab(url: URL(string: "https://example.test/unavailable")!, title: "Unavailable")
        let cold = AvenTab(url: URL(string: "https://example.test/not-loaded")!, title: "Not loaded")
        workspace.spaces[1].tabs += [foreign, unavailable, cold]
        store.workspace = workspace
        for id in ids + [foreign.id, unavailable.id] { store.pages[id] = TestPage(id.uuidString) }
        (store.pages[unavailable.id] as? TestPage)?.accessLocked = true
        let child = store.makeRegularWindowStore()
        child.configureTabWindow([foreign.id], spaceID: store.workspace.spaces[1].id)
        windows.add(child)
        defer { windows.remove(child); child.shutdown() }
        XCTAssertEqual(store.pagesForTabSwitching.map(\.identifier), Array(ids.prefix(2)).map(\.uuidString))
        XCTAssertEqual(child.pagesForTabSwitching.map(\.identifier), [foreign.id.uuidString])
        XCTAssertNil(store.pages[cold.id], "Retention must not create a page in an unvisited tab")
        store.pages[ids[0]] = nil
        XCTAssertEqual(store.pagesForTabSwitching.map(\.identifier), [ids[1].uuidString])
        store.selectSpace(store.workspace.spaces[2].id)
        XCTAssertTrue(store.pagesForTabSwitching.isEmpty, "A locked selected Space retains no browser surfaces")
    }

    func testWarmSpaceHandoffNeverHidesTheOnlyVisiblePage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        var workspace = store.workspace
        workspace.spaces = ["First", "Second"].map { name in
            var space = AvenSpace(name: name, profileID: workspace.profiles[0].id)
            space.tabs = [AvenTab(url: URL(string: "https://example.test/" + name.lowercased())!, title: name)]
            space.selectedTabID = space.tabs[0].id
            return space
        }
        workspace.selectedSpaceID = workspace.spaces[0].id
        store.workspace = workspace
        let pages = workspace.spaces.map { TestPage($0.tabs[0].id.uuidString) }
        store.pages = Dictionary(uniqueKeysWithValues: zip(workspace.spaces, pages).map { ($0.tabs[0].id, $1) })
        store.selectSpace(workspace.spaces[0].id)
        var hides = 0
        for page in pages {
            page.visibilityChanged = { visible in
                if !visible {
                    hides += 1
                    XCTAssertTrue(
                        pages.contains { $0.visible },
                        "A warm switch must reveal its destination before hiding the outgoing page")
                }
            }
        }
        for index in 0..<10 {
            let selected = (index + 1) % 2
            store.selectSpace(workspace.spaces[selected].id)
            XCTAssertTrue(pages[selected].visible)
            XCTAssertFalse(pages[1 - selected].visible)
        }
        XCTAssertGreaterThanOrEqual(hides, 10)
        for page in pages { page.visibilityChanged = nil }
    }

    func testVisibilityHandoffSuppressesAndRestoresAmbientLayerAnimations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let tabs = (0..<2).map { AvenTab(url: URL(string: "https://example.test/\($0)")!, title: "Tab \($0)") }
        store.workspace.spaces[0].tabs = tabs
        store.workspace.spaces[0].selectedTabID = tabs[0].id
        let pages = tabs.map { TestPage($0.id.uuidString) }
        store.pages = Dictionary(uniqueKeysWithValues: zip(tabs, pages).map { ($0.id, $1) })
        var observations = 0
        for page in pages {
            page.visibilityChanged = { _ in
                observations += 1
                XCTAssertTrue(CATransaction.disableActions())
                XCTAssertEqual(NSAnimationContext.current.duration, 0)
                XCTAssertFalse(NSAnimationContext.current.allowsImplicitAnimation)
            }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            context.allowsImplicitAnimation = true
            CATransaction.begin()
            CATransaction.setDisableActions(false)
            defer { CATransaction.commit() }
            store.selectTab(tabs[1].id)
            XCTAssertFalse(CATransaction.disableActions())
            XCTAssertEqual(NSAnimationContext.current.duration, 0.4)
            XCTAssertTrue(NSAnimationContext.current.allowsImplicitAnimation)
        }
        XCTAssertGreaterThanOrEqual(observations, 2)
        for page in pages { page.visibilityChanged = nil }
    }

    func testSelectedTabStillRefusesAnotherWindowsTabAndLockedSpaces() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let windows = RegularWindows(primary: store)
        let tabs = (0..<2).map { AvenTab(url: URL(string: "https://example.test/\($0)")!, title: "Tab \($0)") }
        store.workspace.spaces[0].tabs = tabs
        store.workspace.spaces[0].selectedTabID = tabs[0].id
        store.pages = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, TestPage($0.id.uuidString)) })
        let child = store.makeRegularWindowStore()
        child.configureTabWindow([tabs[1].id], spaceID: store.space.id)
        windows.add(child)
        defer { windows.remove(child); child.shutdown() }
        child.selectTab(tabs[1].id)
        XCTAssertEqual(store.selectedTab?.id, tabs[0].id)
        XCTAssertEqual(child.selectedTab?.id, tabs[1].id)
        XCTAssertEqual(store.pagesForTabSwitching.map(\.identifier), [tabs[0].id.uuidString])
        XCTAssertEqual(child.pagesForTabSwitching.map(\.identifier), [tabs[1].id.uuidString])
        store.workspace.spaces[0].selectedTabID = tabs[1].id
        XCTAssertNil(store.selectedTab)
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        XCTAssertNil(store.selectedTab)
        XCTAssertNil(child.selectedTab)
        XCTAssertTrue(store.pagesForTabSwitching.isEmpty)
        XCTAssertTrue(child.pagesForTabSwitching.isEmpty)
    }

    func testWarmSwitchesReusePagesAndRoutes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = SwitchingEngine()
        let store = AvenStore(engine: engine, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let windows = RegularWindows(primary: store)
        var workspace = store.workspace
        workspace.profiles += [AvenProfile(name: "Second"), AvenProfile(name: "Third")]
        workspace.spaces = (0..<5).map { index in
            var space = AvenSpace(name: "Space \(index)", profileID: workspace.profiles[index == 4 ? 2 : index % 2].id)
            space.tabs = (0..<(index == 0 ? 40 : 5)).map {
                AvenTab(url: URL(string: "https://example.test/\(index)/\($0)")!, title: "Tab \($0)")
            }
            if index == 4 { space.protection = SpaceProtectionSettings(method: .password) }
            space.selectedTabID = space.tabs.first?.id
            return space
        }
        workspace.selectedSpaceID = workspace.spaces[0].id
        store.workspace = workspace
        let tabs = Array(workspace.spaces[0].tabs.suffix(2))
        let pages = tabs.map { TestPage($0.id.uuidString) }
        store.pages = Dictionary(uniqueKeysWithValues: zip(tabs, pages).map { ($0.id, $1) })
        store.selectTab(tabs[0].id)
        engine.ownerUpdates = 0
        engine.routeUpdates = 0
        let created = engine.createdProfiles.count
        var times = [Double]()
        for index in 0..<30 {
            let start = ProcessInfo.processInfo.systemUptime
            store.selectTab(tabs[(index + 1) % 2].id)
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        print(
            "AVEN_SWITCH_MEASURE switches=30 tabs=60 mean_ms=\(times.reduce(0,+)/30) max_ms=\(times.max() ?? 0) owner_updates=\(engine.ownerUpdates) route_updates=\(engine.routeUpdates)"
        )
        XCTAssertEqual(engine.routeUpdates, 0)
        XCTAssertEqual(engine.createdProfiles.count, created)
        XCTAssertTrue(store.pages[tabs[0].id] === pages[0])
        XCTAssertTrue(store.pages[tabs[1].id] === pages[1])
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<1000 { XCTAssertEqual(store.selectedTab?.id, tabs[0].id) }
        print("AVEN_SWITCH_MEASURE selected_tab_reads=1000 ms=\((ProcessInfo.processInfo.systemUptime-start)*1000)")
        withExtendedLifetime(windows) {}
    }
}
