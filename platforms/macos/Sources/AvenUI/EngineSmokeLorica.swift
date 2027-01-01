import AppKit
import AvenBridge
import AvenKit
import SwiftUI

extension EngineSmoke {
    struct ProtectionFailure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    private func hidden(_ page: AVPage) async -> Int {
        await withCheckedContinuation { result in
            let dispatched: Void? = page.countHiddenElements?(document: page.profileDocument ?? "") {
                result.resume(returning: $0)
            }
            if dispatched == nil { result.resume(returning: -1) }
        }
    }

    func checkFrameLimit(_ page: AVPage, base: URL) async throws {
        for count in [16, 17] {
            page.load(base.appendingPathComponent("cosmetic-\(count)"))
            guard await waitFor({ page.title == "frames-\(count)" && !page.loading }),
                await hidden(page) == (count == 16 ? 16 : -1)
            else { throw ProtectionFailure("Frame limit at \(count)") }
        }
    }

    func checkSiteProtection(_ page: AVPage) async throws {
        guard Self.isHeadless, let token = page.profileDocument else {
            throw ProtectionFailure("Missing document controls")
        }
        func reveal(_ value: Bool, _ document: String) -> Bool {
            page.revealAutomaticElements?(value, document: document) == true
        }
        func reload(_ document: String) -> Bool {
            page.reloadAllowingAdsOnce?(document: document) == true
        }
        guard page.blockedRequests == 3, page.blockedAds == 2, page.blockedTrackers == 2,
            page.blockedDestinations?["cosmetic.aven.test"] == [2, 1, 2],
            page.blockedDestinations?["tracker.aven.test"] == [0, 1, 1]
        else {
            throw ProtectionFailure("Overlapping requests (ads \(page.blockedAds), trackers \(page.blockedTrackers))")
        }
        let initial = await hidden(page)
        guard initial == 4 else { throw ProtectionFailure("Expected four hidden elements, got \(initial)") }
        checks.append("cosmetic-counts")
        let saved = shortcutStore.preferences.contentBlocking
        #if AVEN_LORICA
            try await exerciseProtectionViews(page)
            checks.append("aven-lorica-controls-v1")
        #else
            guard reveal(true, token),
                await waitFor({ page.title == "visible" }), await hidden(page) == 0,
                reveal(false, token), await waitFor({ page.title == "hidden" }), reload(token)
            else { throw ProtectionFailure("Document repairs unavailable") }
        #endif
        guard await waitFor({ page.profileDocument != token && !page.loading && page.title == "visible" })
        else { throw ProtectionFailure("One-reload exception did not commit (\(page.title))") }
        let after = await hidden(page)
        guard page.siteRepairState?["adsPaused"] == 1, page.blockedRequests == 2,
            page.blockedAds == 0, page.blockedTrackers == 2, after == 0
        else {
            let paused = page.siteRepairState?["adsPaused"]?.boolValue == true
            throw ProtectionFailure(
                "Reload paused \(paused), requests \(page.blockedRequests ?? 0), ads \(page.blockedAds), "
                    + "trackers \(page.blockedTrackers), hidden \(after)")
        }
        guard !reveal(true, token), !reload(token)
        else { throw ProtectionFailure("Accepted stale document") }
        let temporary = page.profileDocument
        page.reload()
        guard await waitFor({ page.profileDocument != temporary && !page.loading && page.title == "hidden" }),
            page.siteRepairState?["adsPaused"] == 0, page.blockedRequests == 3, await hidden(page) == 4,
            shortcutStore.preferences.contentBlocking == saved
        else { throw ProtectionFailure("Temporary changes survived reload") }
        checks.append("cosmetic-repairs")
    }

    #if AVEN_LORICA
        func checkPermissions(_ page: AVPage, base: URL) async throws {
            let profile = shortcutStore.selectedProfileID.uuidString
            func open(
                _ target: AVPage, _ action: String, _ title: String, origin: URL? = nil, line: Int = #line
            ) async throws {
                let previous = target.profileDocument
                target.load((origin ?? base).appendingPathComponent("navigation-" + action))
                guard await waitFor({ target.profileDocument != previous && !target.loading && target.title == title })
                else {
                    let reason = target.failure ?? "No load error"
                    throw ProtectionFailure("Permissions \(line) expected \(title), got \(target.title). \(reason)")
                }
            }
            func set(_ target: AVPage, _ op: String, _ on: Bool) throws {
                guard let token = target.profileDocument,
                    target.setSitePermission?(op, value: on, document: token) == true
                else { throw ProtectionFailure("Could not apply \(op)") }
            }
            func sibling(_ id: UUID) async throws -> AVPage {
                let page: AVPage? = await withCheckedContinuation { continuation in
                    shortcutStore.createNetworkPage(
                        UUID().uuidString, profile: id, space: shortcutStore.space.id
                    ) { result, _ in
                        continuation.resume(returning: result)
                    }
                }
                guard let page else { throw ProtectionFailure("Missing sibling") }
                return page
            }
            // A redirect can set cookies before any document commits.
            try await open(page, "cookie-redirect", "redirected")
            try await open(page, "read", "stored-10")
            try await open(page, "save", "stored-11")
            guard let originalCookies = engine.profilePermissions?(profile)?["thirdPartyCookies"] as? Bool
            else { throw ProtectionFailure("Missing cookie default") }
            for block in [false, true, originalCookies] {
                guard engine.setProfilePermission?("thirdPartyCookies", value: block, profile: profile) == true
                else { throw ProtectionFailure("Could not change cookie default") }
                try await open(page, "embed", block ? "embed-off" : "embed-on")
                if block {
                    try await open(page, "save", "stored-11", origin: fixture)
                    try set(page, "siteCookies", true)
                    try set(page, "siteCookies", false)
                    try await open(page, "read", "stored-11", origin: fixture)
                    try await open(page, "embed", "embed-off")
                }
            }
            let before = page.profileDocument ?? ""
            try set(page, "scripts", true)
            try await open(page, "read", "scripts-off")
            guard page.setSitePermission?("forget", value: true, document: before) == false else {
                throw ProtectionFailure("Expired document changed settings")
            }
            try set(page, "inherit", false)
            try await open(page, "read", "stored-11")
            guard engine.setProfilePermission?("scripts", value: true, profile: profile) == true else {
                throw ProtectionFailure("Could not change script default")
            }
            try await open(page, "read", "scripts-off")
            try set(page, "scripts", false)
            try await open(page, "read", "stored-11")
            try set(page, "inherit", false)
            try await open(page, "read", "scripts-off")
            guard engine.setProfilePermission?("scripts", value: false, profile: profile) == true else {
                throw ProtectionFailure("Could not restore script default")
            }
            try set(page, "siteCookies", true)
            try await open(page, "read", "storage-off")
            try set(page, "inherit", false)
            try await open(page, "read", "stored-11")
            guard let second = shortcutStore.createProfile("Permission isolation fixture") else {
                throw ProtectionFailure("Missing test profile")
            }
            let other = try await sibling(second)
            defer { engine.closePage(other.identifier) }
            try await open(other, "save", "stored-11")
            let peer = try await sibling(shortcutStore.selectedProfileID)
            try await open(peer, "read", "stored-11")
            try set(page, "forget", true)
            try await open(peer, "blob", "blob-ready")
            let token = page.profileDocument
            page.load(fixture.appendingPathComponent("cosmetic-control"))
            guard await waitFor({ page.profileDocument != token && !page.loading }) else {
                throw ProtectionFailure("Unable to leave site")
            }
            try await open(peer, "read", "stored-11")
            engine.closePage(peer.identifier)
            try await open(page, "read", "stored-00")
            try await open(other, "read", "stored-11")
            try await open(page, "read", "stored-11", origin: fixture)
            try await open(page, "cookie-redirect", "redirected")
            try await open(page, "read", "stored-00")
            try await open(page, "save", "stored-11")
            try await open(page, "sandbox", "opaque-page")
            try await open(page, "read", "stored-11")
            try await open(page, "sandbox", "opaque-page")
            try set(page, "forget", false)
            guard engine.setProfilePermission?("upgrade", value: true, profile: profile) == true,
                let url = URL(string: "http://upgrade.aven.test/navigation-read")
            else { throw ProtectionFailure("Missing HTTPS upgrade") }
            defer { _ = engine.setProfilePermission?("upgrade", value: false, profile: profile) }
            let original = page.profileDocument
            page.load(url)
            guard await waitFor({ page.profileDocument != original && page.failure != nil && !page.loading })
            else { throw ProtectionFailure("Expected rejected TLS certificate") }
        }

        func checkNavigationPrivacy(_ page: AVPage, base: URL) async throws {
            let shop = "shop.destination.test"
            func source(_ suffix: String) async throws {
                page.load(base.appendingPathComponent("navigation-" + suffix))
                guard await waitFor({ page.title == "ready" && !page.loading }) else {
                    throw ProtectionFailure("Navigation fixture unavailable")
                }
                // Allow the renderer to lay out the link before delivering a real gesture.
                try await Task.sleep(for: .milliseconds(150))
            }
            func follow(_ suffix: String, _ expected: String) async throws {
                try await source(suffix)
                let before = page.profileDocument
                guard page.clickNavigationFixture?() == true,
                    await waitFor({
                        if suffix == "skip" { return page.failure != nil && !page.loading }
                        return page.profileDocument != before && page.title == expected && !page.loading
                    })
                else { throw ProtectionFailure("Navigation fixture \(suffix) expected \(expected), got \(page.title)") }
            }
            engine.applyProtection?(true, trackers: true, exceptions: [:], packs: 0)
            defer { engine.applyProtection?(true, trackers: true, exceptions: [:], packs: 0) }
            try await follow("start", "clean")
            guard page.committedURL?.fragment == "part", page.originalLinkHost == shop,
                let before = page.profileDocument, page.openOriginalLink?(document: "stale") == false
            else { throw ProtectionFailure("Missing original or stale document accepted") }
            page.goBack()
            guard await waitFor({ page.title == "ready" && !page.loading }) else {
                throw ProtectionFailure("Back did not restore the source")
            }
            page.goForward()
            guard await waitFor({ page.title == "clean" && !page.loading }),
                (page.originalLinkHost ?? nil) == nil, page.openOriginalLink?(document: before) == false
            else { throw ProtectionFailure("History changed the link or retained a stale retry") }
            try await follow("start", "clean")
            try await exerciseProtectionViews(page, original: true)
            guard await waitFor({ page.title == "original" && !page.loading }),
                (page.originalLinkHost ?? nil) == nil
            else { throw ProtectionFailure("Retry was cleaned again") }
            try await follow("chain", "redirected")
            let history = try await shortcutStore.commandBarHistory(matching: "loricachain")
            guard (page.originalLinkHost ?? nil) == nil,
                let urls = page.navigationHistory?["urls"] as? [String],
                urls.contains(where: { $0.hasSuffix("/navigation-loricachain-final") }),
                !urls.contains(where: { $0.contains("gclid=discarded") }),
                history.contains(where: { $0.url == page.committedURL }),
                !history.contains(where: { $0.url.absoluteString.contains("gclid=discarded") })
            else { throw ProtectionFailure("Redirect inherited retry or incorrect history") }
            try await follow("same", "original")
            try await follow("signed", "signed")
            try await follow("form", "posted-with-id")
            engine.applyProtection?(true, trackers: true, exceptions: [shop: 2], packs: 0)
            try await follow("start", "original")
            engine.applyProtection?(true, trackers: false, exceptions: [:], packs: 0)
            try await follow("start", "original")
            engine.applyProtection?(true, trackers: true, exceptions: [:], packs: 0)
            try await follow("hop", "initial?first")
            try await follow("hop", "repeat?again")
            try await follow("identity", "session-kept")
            try await follow("order", "session-kept")
            try await source("tab")
            let existing = Set(shortcutStore.pages.keys)
            func child() -> (key: UUID, value: AVPage)? {
                shortcutStore.pages.first { !existing.contains($0.key) }
            }
            guard page.clickNavigationFixture?() == true,
                await waitFor({
                    guard let tab = child()?.value else { return false }
                    return !tab.loading && tab.title == "clean" && tab.originalLinkHost == shop
                }), let tab = child(), page.title == "ready"
            else { throw ProtectionFailure("New tab did not protect the link (\(child()?.value.title ?? "no tab"))") }
            shortcutStore.closeTab(tab.key)
            guard await waitFor({ self.shortcutStore.selectedPage === page }) else {
                throw ProtectionFailure("Source tab did not return")
            }
            // Both hosts are confined to the fixture's rejected TLS endpoint.
            // The runner checks which host was actually contacted.
            try await follow("skip", "rejected test certificate")
        }

        func exerciseProtectionViews(_ page: AVPage, packs: Bool = false, original: Bool = false) async throws {
            let rect = NSRect(x: 0, y: 0, width: 304, height: 760)
            let panel = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            var dismissed = false
            let navigation = PageActions.Navigation()
            let actions = PageActions(
                store: shortcutStore, confirmPlayback: { _ in }, dismiss: { dismissed = true }, navigation: navigation)
            let view = NSHostingView(rootView: actions.background(Color(nsColor: .windowBackgroundColor)))
            view.sizingOptions = [.intrinsicContentSize]
            panel.contentView = view
            panel.setContentSize(rect.size)
            func descendants(_ parent: NSView) -> [NSView] {
                [parent] + parent.subviews.flatMap(descendants)
            }
            func button(_ label: String) -> NSButton? {
                guard let root = panel.contentView else { return nil }
                root.layoutSubtreeIfNeeded()
                return descendants(root).compactMap { $0 as? NSButton }.first {
                    $0.title == label || ($0.accessibilityLabel() ?? "").hasPrefix(label)
                }
            }
            func click(_ label: String) async throws {
                guard await waitFor({ button(label)?.isEnabled == true }), let control = button(label) else {
                    throw ProtectionFailure("Missing or disabled control \(label)")
                }
                control.performClick(nil)
                try await Task.sleep(for: .milliseconds(180))
            }
            func toggle(_ state: NSControl.StateValue, at index: Int = 0) throws {
                guard let root = panel.contentView,
                    let toggle = descendants(root).compactMap({ $0 as? NSSwitch }).dropFirst(index).first,
                    toggle.isEnabled
                else { throw ProtectionFailure("Missing protection switch") }
                toggle.state = state
                guard toggle.sendAction(toggle.action, to: toggle.target) else {
                    throw ProtectionFailure("Protection switch failed")
                }
            }
            func capture(_ name: String) async throws {
                guard let folder = ProcessInfo.processInfo.environment["AVEN_LORICA_RENDERS"],
                    let root = panel.contentView, !panel.isVisible
                else { return }
                if root === view {
                    panel.setContentSize(rect.size)
                    view.frame.size = rect.size
                }
                try await Task.sleep(for: .milliseconds(180))
                root.layoutSubtreeIfNeeded()
                if root === view {
                    let fitted = NSSize(width: rect.width, height: ceil(view.intrinsicContentSize.height))
                    panel.setContentSize(fitted)
                    view.frame.size = fitted
                    try await Task.sleep(for: .milliseconds(100))
                    root.layoutSubtreeIfNeeded()
                }
                func render(_ bounds: NSRect, as filename: String) throws {
                    guard let bitmap = root.bitmapImageRepForCachingDisplay(in: bounds) else {
                        throw ProtectionFailure("Missing bitmap")
                    }
                    root.cacheDisplay(in: bounds, to: bitmap)
                    let url = URL(fileURLWithPath: folder).appendingPathComponent(filename + ".png")
                    guard let png = bitmap.representation(using: .png, properties: [:]) else {
                        throw ProtectionFailure("Missing PNG data")
                    }
                    try png.write(to: url, options: .withoutOverwriting)
                }
                try render(root.bounds, as: name)
                if root !== view, let controls = descendants(root).first(where: { $0 is LoricaSurface.Container }) {
                    // Include the native SettingsGroup title and card around the live Eidos view.
                    let frame = root.convert(controls.bounds, from: controls)
                    let group = NSRect(
                        x: root.bounds.minX, y: frame.minY - (root.isFlipped ? 44 : 20),
                        width: root.bounds.width, height: frame.height + 64)
                    try render(group.integral.intersection(root.bounds), as: name + "-group")
                }
            }
            func showPrivacy(height: CGFloat) {
                let size = NSSize(width: 550, height: height)
                panel.setContentSize(size)
                let privacy = ContentBlockingSettings(
                    store: shortcutStore, browserID: shortcutStore.settingsWindowID)
                panel.contentView = NSHostingView(rootView: privacy.background(Color(nsColor: .windowBackgroundColor)))
                panel.setContentSize(size)
            }
            func openProtection() async throws {
                // Unpresented SwiftUI buttons have no accessibility children. Enter via the same route as the row.
                guard let target = actions.protectionDetail else { throw ProtectionFailure("Missing document") }
                navigation.detail = target
                guard await waitFor({ button("Site not working?") != nil })
                else { throw ProtectionFailure("Site protection disclosure did not open") }
                try await Task.sleep(for: .milliseconds(250))
            }
            if !packs {
                try await Task.sleep(for: .milliseconds(250))
                if !original { try await capture("overview") }
                try await openProtection()
                if !original, engine.filterListStatus?["dnsAliases"] != nil {
                    try await click("Advanced protection")
                    try await capture("advanced-panel")
                    try await click("Back")
                }
            }
            if original {
                try await click("Site not working?")
                try await capture("original")
                try await click("Open original link")
                guard dismissed else { throw ProtectionFailure("Retry did not dismiss") }
                return
            }
            if packs {
                showPrivacy(height: 750)
                try await click("Filter lists")
                func choose(_ index: Int, _ value: Bool, _ expected: UInt8) async throws {
                    try toggle(value ? .on : .off, at: index)
                    guard await waitFor({ self.shortcutStore.preferences.contentBlocking.selectedLists == expected })
                    else { throw ProtectionFailure("List selection at \(index) failed") }
                }
                try await click("Regional lists")
                try await choose(2, true, 1)
                try await choose(3, true, 9)
                try await choose(0, true, 25)
                try await choose(1, true, 57)
                try await choose(4, true, 121)
                try await choose(5, true, 249)
                try await choose(6, true, 251)
                guard engine.filterListStatus?["automatic"] == 0, page.title == "packs-0000000" else {
                    throw ProtectionFailure("Unexpected automatic download")
                }
                try await click("Update now")
                try await capture("checking")
                guard await waitFor({ self.engine.filterListStatus?["checking"] == 0 }, iterations: 2400),
                    engine.filterListStatus?["failed"] == 0,
                    await waitFor({ page.title == "packs-1111111" }), await hidden(page) == 7,
                    await waitFor({ button("Update now")?.isEnabled == true })
                else {
                    throw ProtectionFailure(
                        "Verified pack activation: \(page.title) \(String(describing: engine.filterListStatus))")
                }
                try await capture("regions")
                try await click("Regional lists")
                try await capture("active")
                try await click("List details")
                try await capture("expanded")
                try await click("List details")
                try await click("Back")
                try await capture("summary")
                try await click("Protection level")
                try await capture("custom")
                func verify(_ flags: String) async throws {
                    guard await waitFor({ page.title == "packs-" + flags }) else {
                        throw ProtectionFailure("Expected \(flags), got \(page.title)")
                    }
                }
                try await choose(3, false, 249)
                try await verify("1111110")
                try await click("Back")
                try await click("Filter lists")
                try await click("Regional lists")
                try await choose(0, false, 233)
                try await verify("1101110")
                try await choose(1, false, 201)
                try await verify("1100110")
                try await choose(4, false, 137)
                try await verify("1100010")
                try await choose(5, false, 9)
                try await verify("1100000")
                try await choose(2, false, 8)
                try await verify("0100000")
                try await choose(3, false, 0)
                try await verify("0000000")
                try await click("Regional lists")
                try await choose(0, true, 2)
                try await verify("0000001")
                try await choose(0, false, 0)
                try await verify("0000000")
                return
            }
            try await capture("page")
            try await click("Site controls")
            try await capture("controls")
            let document = page.profileDocument ?? ""
            func siteUpgrade() -> Bool? {
                page.sitePermissions?(document: document)?["upgrade"] as? Bool
            }
            guard siteUpgrade() == false else { throw ProtectionFailure("Unexpected HTTPS default") }
            try toggle(.on, at: 4)
            guard await waitFor({ siteUpgrade() == true }) else {
                throw ProtectionFailure("Site upgrade did not apply")
            }
            try toggle(.on, at: 5)
            guard await waitFor({ page.sitePermissions?(document: document)?["forget"] as? Bool == true })
            else { throw ProtectionFailure("Forget did not apply") }
            try await capture("custom-controls")
            try toggle(.off, at: 5)
            guard await waitFor({ page.sitePermissions?(document: document)?["forget"] as? Bool == false })
            else { throw ProtectionFailure("Forget did not cancel") }
            try await click("Reset permissions")
            guard siteUpgrade() == false else { throw ProtectionFailure("Site reset did not inherit") }
            try await click("Back")
            try await click("Back")
            guard await waitFor({ button("Blocked requests") == nil }) else {
                throw ProtectionFailure("Site protection did not return to Page Actions")
            }
            try await openProtection()
            let original = shortcutStore.preferences.contentBlocking
            try toggle(.off)
            guard await waitFor({ page.title == "visible" }),
                shortcutStore.preferences.contentBlocking.exception(for: "cosmetic.aven.test").allowTrackers,
                page.siteRepairState?["canReload"] == 0
            else { throw ProtectionFailure("Site switch did not apply") }
            try toggle(.on)
            guard await waitFor({ page.title == "hidden" }), shortcutStore.preferences.contentBlocking == original
            else {
                throw ProtectionFailure("Site switch did not reset")
            }
            try await click("Blocked requests")
            guard
                await waitFor({
                    descendants(view).contains { ($0 as? NSTextField)?.stringValue == "4" }
                })
            else { throw ProtectionFailure("Missing live count") }
            try await capture("requests")
            try await click("Back")
            try await click("Site not working?")
            try await capture("repair")
            try toggle(.on)
            guard await waitFor({ page.title == "visible" }), page.blockedRequests == 3 else {
                throw ProtectionFailure("Reveal changed manual or network policy")
            }
            try toggle(.off)
            guard await waitFor({ page.title == "hidden" }) else { throw ProtectionFailure("Restore failed") }
            let before = page.profileDocument
            try await click("Allow ads for one reload")
            guard dismissed else { throw ProtectionFailure("Reload did not dismiss") }

            guard
                await waitFor({
                    page.profileDocument != before && !page.loading && page.siteRepairState?["adsPaused"] == 1
                })
            else { throw ProtectionFailure("Temporary reload did not settle") }
            showPrivacy(height: 670)
            try await capture("privacy")
            if let settings = engine.filterListStatus, settings["dnsAliases"] != nil {
                try await click("Advanced protection")
                try await capture("advanced-settings")
                if ProcessInfo.processInfo.environment["AVEN_SMOKE_LORICA_ADVANCED"] == "control" {
                    guard settings["dnsAliases"] == 0, settings["webGLActive"] == 0 else {
                        throw ProtectionFailure("Unexpected advanced defaults")
                    }
                    try toggle(.on)
                    try toggle(.on, at: 1)
                    guard
                        await waitFor({
                            self.engine.filterListStatus?["dnsAliases"] == 1
                                && self.engine.filterListStatus?["webGLActive"] == 0
                                && UserDefaults.standard.bool(forKey: "AvenReduceWebGL")
                        })
                    else { throw ProtectionFailure("Advanced settings did not apply") }
                    try await capture("advanced-pending")
                    try toggle(.off)
                    try toggle(.off, at: 1)
                    guard
                        await waitFor({
                            self.engine.filterListStatus?["dnsAliases"] == 0
                                && !UserDefaults.standard.bool(forKey: "AvenReduceWebGL")
                        })
                    else { throw ProtectionFailure("Advanced settings did not reset") }
                }
                try await click("Back")
            }
            try await click("Site permissions")
            try await capture("permissions")
            let id = shortcutStore.selectedProfileID.uuidString
            func blocked() -> Bool? {
                engine.profilePermissions?(id)?["thirdPartyCookies"] as? Bool
            }
            guard let previous = blocked() else { throw ProtectionFailure("Missing profile cookies") }
            try toggle(previous ? .off : .on)
            guard await waitFor({ blocked() == !previous }) else { throw ProtectionFailure("Cookie control failed") }
            try toggle(previous ? .on : .off)
            guard await waitFor({ blocked() == previous }) else { throw ProtectionFailure("Cookie reset failed") }
            try await click("Back")
            try await click("Protection level")
            try await capture("level")
            try toggle(.off)
            guard await waitFor({ !self.shortcutStore.preferences.contentBlocking.blockAds }),
                shortcutStore.preferences.contentBlocking.blockTrackers
            else { throw ProtectionFailure("Privacy switch did not apply") }
            try await click("Use Standard")
            guard shortcutStore.preferences.contentBlocking == original else {
                throw ProtectionFailure("Privacy reset failed")
            }
            try await click("Back")
            try await click("Filter lists")
            try await capture("lists")
            try await click("Back")
        }
    #endif
}
