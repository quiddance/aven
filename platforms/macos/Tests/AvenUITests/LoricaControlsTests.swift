#if AVEN_LORICA
    import AppKit
    import AvenKit
    import SwiftUI
    import XCTest

    @testable import AvenUI

    @MainActor
    final class LoricaControlsTests: XCTestCase {
        private func settle(_ view: NSView) {
            for _ in 0..<5 {
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.018))
            }
        }

        private func descendants(_ parent: NSView) -> [NSView] {
            [parent] + parent.subviews.flatMap { descendants($0) }
        }

        private func button(_ view: NSView, _ label: String) throws -> NSButton {
            let buttons = descendants(view).compactMap { $0 as? NSButton }
            return try XCTUnwrap(
                buttons.first { $0.title == label || ($0.accessibilityLabel() ?? "").hasPrefix(label) },
                "Expected \(label) in \(buttons.map { $0.accessibilityLabel() ?? $0.title })")
        }

        func testSelectionsDistinguishPendingAndVerifiedLists() throws {
            var prefs = ContentBlockingPreferences()
            prefs.cookieBanners = true
            prefs.germany = true
            var status: [String: NSNumber] = ["ready": 1, "cookie": 23, "suggested": 8]
            XCTAssertNil(ProtectionSnapshot.Packs(status, prefs: prefs))
            status["supportsPacks"] = 1
            let packs = try XCTUnwrap(ProtectionSnapshot.Packs(status, prefs: prefs))
            XCTAssertEqual(packs.suggested, "italy")
            XCTAssertFalse(packs.italy)
            var lists = ProtectionSnapshot.listStatus(status, packs: packs)
            XCTAssertEqual(lists.summary, "3 lists · Download pending")
            XCTAssertTrue(lists.details.contains("Germany · Awaiting download"))
            status["germany"] = 24
            status["failed"] = 1
            lists = ProtectionSnapshot.listStatus(status, packs: packs)
            XCTAssertEqual(lists.summary, "4 lists · Check failed")
            XCTAssertTrue(lists.details.contains("Cookie · Revision 23"))
            XCTAssertTrue(lists.details.contains("Germany · Revision 24"))
        }

        func testExpandedCatalogRequiresEngineSupport() throws {
            var prefs = ContentBlockingPreferences()
            prefs.spanish = true
            var data: [String: NSNumber] = ["supportsPacks": 1, "suggested": 128]
            let legacy = try XCTUnwrap(ProtectionSnapshot.Packs(data, prefs: prefs))
            XCTAssertNil(legacy.spanish)
            XCTAssertNil(legacy.suggested)
            data["spanish"] = 42
            data["china"] = 0
            let packs = try XCTUnwrap(ProtectionSnapshot.Packs(data, prefs: prefs))
            XCTAssertEqual(packs.suggested, "spanish")
            XCTAssertEqual(packs.china, false)
            XCTAssertEqual(packs.spanish, true)
            let lists = ProtectionSnapshot.listStatus(data, packs: packs)
            XCTAssertTrue(lists.details.contains("EasyList Spanish · Revision 42"))
            XCTAssertFalse(lists.details.contains("EasyList China"))
        }

        func testListHealthKeepsFallbackExplicit() {
            var state: [String: NSNumber] = ["ready": 1, "failed": 1, "revision": 0]
            state["extraLists"] = 5
            let fallback = ProtectionSnapshot.listStatus(state)
            XCTAssertTrue(fallback.summary.hasPrefix("2 lists"))
            XCTAssertTrue(fallback.details.contains("Packaged"))
            XCTAssertTrue(fallback.details.contains("remain active"))
            XCTAssertTrue(fallback.details.contains("off in General"))
            XCTAssertTrue(fallback.canUpdate)
            state["checking"] = 1
            state["revision"] = 42
            let busy = ProtectionSnapshot.listStatus(state)
            XCTAssertTrue(busy.details.contains("Revision 42"))
            XCTAssertEqual(busy.summary, "Updating lists…")
            XCTAssertTrue(busy.details.contains("Germany"))
            XCTAssertFalse(busy.canUpdate)
        }

        func testProtectionChangesRequireDurableStorage() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("workspace.json")
            let store = AvenStore(engine: nil, stateURL: file, monitorDownloadFiles: false)
            XCTAssertTrue(store.changeBlocking { $0.hideElements = false })
            let reopened = AvenStore(engine: nil, stateURL: file, monitorDownloadFiles: false)
            XCTAssertFalse(reopened.preferences.contentBlocking.hideElements)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            XCTAssertFalse(reopened.changeBlocking { $0.hideElements = true })
            XCTAssertFalse(reopened.preferences.contentBlocking.hideElements)
        }

        func testOriginalLinkRequiresDocumentCapability() throws {
            _ = NSApplication.shared
            for available in [false, true] {
                let view = LoricaSurface.Container(page: true)
                defer { view.close() }
                let host = try XCTUnwrap(view.host)
                var site = ProtectionSnapshot.Site(
                    host: "shop.example", allowAds: false, allowTrackers: false,
                    blockedAds: 0, blockedTrackers: 0, blockedRequests: 0)
                site.canRepair = true
                site.repair = .init(
                    ["canReveal": 0, "canReload": 0, "revealed": 0, "adsPaused": 0],
                    originalHost: available ? "source.example" : nil)
                var last: String?
                host.onIntent = { data in
                    let intent = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                    last = intent?["op"] as? String
                }
                view.apply(
                    .init(
                        ads: true, trackers: true, hiding: true, exceptionCount: 0, site: site, lists: nil, error: nil))
                view.setFrameSize(host.sizeThatFits(width: 252))
                settle(view)
                try button(view, "Site not working?").performClick(nil)
                view.setFrameSize(host.sizeThatFits(width: 252))
                settle(view)
                if available {
                    try button(view, "Open original link").performClick(nil)
                    settle(view)
                    XCTAssertEqual(last, "openOriginal")
                } else {
                    XCTAssertFalse(
                        descendants(view).compactMap { $0 as? NSButton }.contains {
                            ($0.accessibilityLabel() ?? $0.title).hasPrefix("Open original link")
                        })
                }
            }
        }

        func testDisclosureRequiresCurrentDocument() throws {
            _ = NSApplication.shared
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            defer { store.shutdown() }
            store.navigate("https://news.example/")
            let tab = try XCTUnwrap(store.selectedTab)
            let page = QuickViewTestPage(tab.id.uuidString)
            page.url = tab.url
            store.pages[tab.id] = page
            let panel = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 304, height: 620),
                styleMask: .borderless, backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            let navigation = PageActions.Navigation()
            let actions = PageActions(store: store, confirmPlayback: { _ in }, dismiss: {}, navigation: navigation)
            let view = NSHostingView(rootView: actions.transaction { $0.disablesAnimations = true })
            panel.contentView = view
            settle(view)
            let target = try XCTUnwrap(actions.protectionDetail)
            XCTAssertFalse(panel.isVisible)
            XCTAssertNil(navigation.detail)
            XCTAssertFalse(descendants(view).contains { $0 is LoricaSurface.Container })
            navigation.detail = target
            settle(view)
            let controls = try XCTUnwrap(descendants(view).first { $0 is LoricaSurface.Container })
            try button(controls, "Back").performClick(nil)
            settle(view)
            XCTAssertNil(navigation.detail)
            XCTAssertFalse(descendants(view).contains { $0 is LoricaSurface.Container })
            navigation.detail = target
            settle(view)
            let failed = try XCTUnwrap(descendants(view).compactMap { $0 as? LoricaSurface.Container }.first)
            // Lorica rejects a negative exception count. Its Back control disappears with the host.
            failed.apply(
                .init(
                    ads: true, trackers: true, hiding: true, exceptionCount: -1, site: nil, lists: nil, error: nil))
            settle(view)
            XCTAssertNil(failed.host)
            try button(failed, "Back").performClick(nil)
            settle(view)
            XCTAssertNil(navigation.detail)
            navigation.detail = target
            settle(view)
            XCTAssertTrue(descendants(view).contains { $0 is LoricaSurface.Container })
            page.profileDocument = "different"
            store.pageDidChange(page.identifier)
            settle(view)
            XCTAssertNil(navigation.detail)
            XCTAssertFalse(descendants(view).contains { $0 is LoricaSurface.Container })
            XCTAssertFalse(panel.isVisible)
        }

        func testPanelSizingAndBack() throws {
            _ = NSApplication.shared
            let view = LoricaSurface.Container(page: true)
            defer { view.close() }
            let host = try XCTUnwrap(view.host)
            var site = ProtectionSnapshot.Site(
                host: "news.example", allowAds: false, allowTrackers: false, blockedAds: 14,
                blockedTrackers: 8, blockedRequests: 18)
            site.canRepair = true
            site.repair = .init(
                ["canReveal": 1, "canReload": 1, "revealed": 0, "adsPaused": 0],
                originalHost: "shop.example")
            site.hiddenElements = 6
            site.destinations = [
                .init(host: "news.example", ads: 12, trackers: 4, requests: 12),
                .init(host: "tracker.example", ads: 2, trackers: 4, requests: 6),
            ]
            var actions = [String]()
            host.onIntent = { data in
                let intent = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                if let op = intent?["op"] as? String { actions.append(op) }
            }
            view.apply(
                .init(
                    ads: true, trackers: true, hiding: true, exceptionCount: 0, site: site,
                    lists: .init(["revision": 42, "ready": 1, "automatic": 1]), error: nil))
            func fit() {
                let size = host.sizeThatFits(width: 276)
                view.setFrameSize(size)
                settle(view)
                XCTAssertGreaterThan(size.height, 120)
                XCTAssertNil(view.window)
            }
            fit()
            try button(view, "Blocked requests").performClick(nil)
            fit()
            try button(view, "Back").performClick(nil)
            fit()
            try button(view, "Site not working?").performClick(nil)
            fit()
            try button(view, "Change site settings").performClick(nil)
            fit()
            try button(view, "Back").performClick(nil)
            settle(view)
            XCTAssertEqual(actions, ["inspect", "inspect", "back"])
        }

        func testProfileDefaultsFollowTheInvokingWindow() throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let primary = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            defer { primary.shutdown() }
            let first = primary.selectedProfileID
            let work = try XCTUnwrap(primary.createProfile("Work"))
            let windows = RegularWindows(primary: primary)
            let other = primary.makeRegularWindowStore()
            windows.add(other)
            defer { other.shutdown() }
            let window = other.settingsWindowID
            other.addSpace(name: "Work", profileID: work)
            XCTAssertEqual(LoricaControls.permissionProfile(primary, browserID: window), work)
            XCTAssertEqual(LoricaControls.permissionProfile(primary, browserID: primary.settingsWindowID), first)
            other.addSpace(name: "Personal", profileID: first)
            XCTAssertEqual(LoricaControls.permissionProfile(primary, browserID: window), first)
            windows.remove(other)
            XCTAssertNil(LoricaControls.permissionProfile(primary, browserID: window))
            XCTAssertNil(LoricaControls.permissionProfile(primary, browserID: nil))
        }

        func testPermissionsRequireCapabilitiesAndHostConfirmation() throws {
            _ = NSApplication.shared
            let view = LoricaSurface.Container(page: true)
            defer { view.close() }
            let host = try XCTUnwrap(view.host)
            var state = ProtectionSnapshot(
                ads: true, trackers: true, hiding: true, exceptionCount: 0,
                site: .init(
                    host: "shop.news.example", allowAds: false, allowTrackers: false,
                    blockedAds: 0, blockedTrackers: 0, blockedRequests: 0),
                lists: nil, error: nil)
            var intents = [String]()
            host.onIntent = {
                if let data = try? JSONSerialization.jsonObject(with: $0) as? [String: Any],
                    let action = data["op"] as? String
                {
                    intents.append(action)
                }
            }
            func mount() {
                view.apply(state)
                view.setFrameSize(host.sizeThatFits(width: 276))
                settle(view)
            }
            func switches() -> [NSSwitch] { descendants(view).compactMap { $0 as? NSSwitch } }
            mount()
            try button(view, "Site controls").performClick(nil)
            mount()
            XCTAssertEqual(switches().count, 3)
            state.permissions = .init([
                "siteCookies": false, "scripts": true, "upgrade": true,
                "forget": false, "domain": "news.example",
            ])
            mount()
            XCTAssertEqual(switches().count, 1)
            try button(view, "Site controls").performClick(nil)
            mount()
            XCTAssertEqual(switches().count, 6)
            let forget = try XCTUnwrap(switches().last)
            forget.state = .on
            XCTAssertTrue(forget.sendAction(forget.action, to: forget.target))
            settle(view)
            XCTAssertEqual(intents, ["forget"])
            XCTAssertEqual(switches().last?.state, .off)
            state.permissions = .init(["forget": true, "domain": "news.example", "failed": true])
            mount()
            XCTAssertEqual(switches().count, 3)
            XCTAssertEqual(switches().last?.state, .on)
            XCTAssertTrue(
                descendants(view).contains { ($0 as? NSTextField)?.stringValue.contains("signed out") == true })
            XCTAssertEqual(intents, ["forget"])
        }

        func testMountedSettingsAndPage() throws {
            _ = NSApplication.shared
            for page in [false, true] {
                let view = LoricaSurface.Container(page: page)
                defer { view.close() }
                let host = try XCTUnwrap(view.host)
                let site: ProtectionSnapshot.Site? =
                    page
                    ? .init(
                        host: "news.example", allowAds: false, allowTrackers: false, blockedAds: 2,
                        blockedTrackers: 4, blockedRequests: 5) : nil
                let state = ProtectionSnapshot(
                    ads: true, trackers: true, hiding: true, exceptionCount: 1, site: site,
                    lists: .init(["revision": 42, "ready": 1, "automatic": 1]), error: nil)
                var actions = [String]()
                host.onIntent = {
                    if let object = try? JSONSerialization.jsonObject(with: $0) as? [String: Any],
                        let op = object["op"] as? String
                    {
                        actions.append(op)
                    }
                }
                view.apply(state)
                let width: CGFloat = page ? 252 : 410
                func fit() {
                    view.setFrameSize(host.sizeThatFits(width: width))
                    settle(view)
                }
                fit()
                let initial = view.frame.height
                XCTAssertGreaterThan(initial, 60)
                XCTAssertNil(view.window)
                if page {
                    XCTAssertEqual(try button(view, "Back").accessibilityLabel(), "Back, Aven Armour, news.example")
                }
                let first = try button(view, page ? "Blocked requests" : "Protection level")
                first.performClick(nil)
                fit()
                if !page {
                    let toggle = try XCTUnwrap(descendants(view).compactMap { $0 as? NSSwitch }.first)
                    toggle.state = .off
                    XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
                    settle(view)
                    XCTAssertEqual(actions, ["ads"])
                    actions.removeAll()
                }
                try button(view, "Back").performClick(nil)
                fit()
                if page {
                    try button(view, "Site controls").performClick(nil)
                    fit()
                    XCTAssertGreaterThan(view.frame.height, initial)
                    try button(view, "Privacy settings").performClick(nil)
                    settle(view)
                    XCTAssertEqual(actions, ["inspect", "inspect", "privacy"])
                } else {
                    try button(view, "Filter lists").performClick(nil)
                    fit()
                    try button(view, "Update now").performClick(nil)
                    settle(view)
                    XCTAssertEqual(actions, ["update"])
                }
            }
        }
    }
#endif
