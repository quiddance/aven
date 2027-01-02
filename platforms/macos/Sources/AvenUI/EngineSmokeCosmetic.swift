import AppKit
import AvenBridge
import AvenKit
import Foundation

extension EngineSmoke {
    func checkCosmeticFiltering() async {
        let host = "cosmetic.aven.test"
        var parts = URLComponents(url: fixture.appendingPathComponent("cosmetic"), resolvingAgainstBaseURL: false)
        parts?.host = host
        guard Self.isHeadless, let address = parts?.url else { return finish(error: "Invalid cosmetic fixture") }

        engine.setContentBlockingAds(true, trackers: true, exceptions: [:])
        let css = "html, body {background:transparent!important} #manual {display:none!important}"
        engine.setTransparencyStyles([:], overrides: [host: css], opaqueHosts: [])
        defer {
            engine.setContentBlockingAds(true, trackers: true, exceptions: [:])
            engine.setTransparencyStyles([:], overrides: [:], opaqueHosts: [])
        }
        shortcutStore.navigate(address.absoluteString)
        guard await waitFor({ self.shortcutStore.selectedPage?.committedURL == address }),
            let page = shortcutStore.selectedPage
        else { return finish(error: "Cosmetic fixture did not commit") }

        func ready(_ state: String) async -> Bool {
            await waitFor { page.title == state && !page.loading }
        }
        guard await ready("hidden") else { return finish(error: "Initial cosmetic state: \(page.title)") }
        checks.append("aven-local-headless-cosmetic-v1")
        engine.setContentBlockingAds(true, trackers: true, exceptions: [host: 1])
        guard await ready("visible") else { return finish(error: "Site exception: \(page.title)") }
        engine.setContentBlockingAds(true, trackers: true, exceptions: [:])
        guard await ready("hidden") else { return finish(error: "Exception removal: \(page.title)") }
        checks.append("cosmetic-policy")
        do {
            try await checkSiteProtection(page)
        } catch {
            return finish(error: "Site protection: \(error)")
        }
        parts?.fragment = "same"
        guard let same = parts?.url else { return finish(error: "Invalid fragment") }
        page.load(same)
        guard await ready("hidden-same") else { return finish(error: "Same-document state: \(page.title)") }
        page.load(fixture.appendingPathComponent("cosmetic-control"))
        guard await ready("control") else { return finish(error: "Generic exception: \(page.title)") }
        engine.setContentBlockingAds(false, trackers: true, exceptions: [:])
        page.goBack()
        guard await ready("visible-same") else { return finish(error: "Restored page: \(page.title)") }
        engine.setContentBlockingAds(true, trackers: true, exceptions: [:])
        guard await ready("hidden-same") else { return finish(error: "Restored policy: \(page.title)") }
        checks.append("cosmetic-navigation")
        let base = address.deletingLastPathComponent()
        page.load(base.appendingPathComponent("cosmetic-reload"))
        guard await ready("repair-ready"), let token = page.profileDocument,
            page.reloadAllowingAdsOnce?(document: token) == true, await ready("redirected"),
            page.siteRepairState?["adsPaused"] == 0, page.blockedAds == 1
        else { return finish(error: "Repair redirect: \(page.title)") }
        page.load(base.appendingPathComponent("cosmetic-form"))
        guard await ready("posted"), let form = page.profileDocument, page.siteRepairState?["canReload"] == 0,
            page.reloadAllowingAdsOnce?(document: form) == false
        else { return finish(error: "Repair form submission: \(page.title)") }
        do {
            try await checkFrameLimit(page, base: base)
            #if AVEN_LORICA
                if ProcessInfo.processInfo.environment["AVEN_SMOKE_LORICA_PACKS"] == "1" {
                    page.load(base.appendingPathComponent("optional-lists"))
                    guard await ready("packs-0000000") else { return finish(error: "Initial packs: \(page.title)") }
                    try await exerciseProtectionViews(page, packs: true)
                    checks.append("aven-lorica-packs-v1")
                }
                try await checkNavigationPrivacy(page, base: base)
                checks.append("aven-lorica-navigation-v1")
                try await checkPermissions(page, base: base)
                checks.append("aven-lorica-permissions-v1")
            #endif
        } catch {
            return finish(error: "Protection boundary: \(error)")
        }
        checks.append("cosmetic-repair-boundaries")
        if let mode = ProcessInfo.processInfo.environment["AVEN_SMOKE_LORICA_ADVANCED"], !mode.isEmpty {
            guard await checkPrivateProtection(page, base: base, mode: mode) else { return }
            checks.append("lorica-private")
        }
        finish(error: nil)
    }

    private func checkPrivateProtection(_ regular: AVPage, base: URL, mode: String) async -> Bool {
        guard let owner = window.windowController as? AvenWindowController,
            let profile = shortcutStore.privateWindowProfile,
            engine.filterListStatus?["dnsAliases"]?.boolValue == ["aliases", "both"].contains(mode),
            engine.filterListStatus?["webGLActive"]?.boolValue == ["webgl", "both"].contains(mode)
        else { finish(error: "Missing protection state or private profile"); return false }
        regular.load(base.appendingPathComponent("navigation-save"))
        guard await waitFor({ regular.title == "stored-11" }) else {
            finish(error: "Regular storage unavailable"); return false
        }
        let session: AVEngine? = await withCheckedContinuation { continuation in
            engine.createPrivateSession(profile: profile.id.uuidString) { session, _ in
                continuation.resume(returning: session)
            }
        }
        guard let session else { finish(error: "Missing private session"); return false }
        let browser = AvenWindowController(engine: session, privateProfile: profile, owner: owner)
        defer { browser.shutdown() }
        let store = browser.store
        store.navigate(base.appendingPathComponent("navigation-read").absoluteString)
        guard store.isPrivate, browser.window?.isVisible == false,
            await waitFor({ store.selectedPage?.title == "stored-00" }),
            let page = store.selectedPage, page.blockedDestinations?.isEmpty != false
        else { finish(error: "Private storage or response check failed"); return false }
        page.load(fixture.appendingPathComponent("cosmetic-control"))
        guard await waitFor({ page.title == "control" }) else {
            finish(error: "Private graphics check failed"); return false
        }
        // Keep the loopback generic-hiding control separate. Use a real
        // site key for graphics, with local-only resolution in both windows.
        var parts = URLComponents(url: fixture.appendingPathComponent("lorica-scope"), resolvingAgainstBaseURL: false)
        parts?.host = "probe.graphics.test"
        guard let scoped = parts?.url else { finish(error: "Invalid scope fixture"); return false }
        for target in [regular, page] {
            target.load(scoped)
            guard await waitFor({ target.committedURL == scoped && target.title == "scoped" && !target.loading }) else {
                finish(error: "Scoped graphics fixture failed"); return false
            }
        }
        checks.append("lorica-scope-fixture")
        if ProcessInfo.processInfo.environment["AVEN_SMOKE_LORICA_LIVE"] == "1" {
            for target in [regular, page] {
                for host in ["example.com", "example.org"] {
                    let url = URL(string: "https://" + host + "/")!
                    target.load(url)
                    guard
                        await waitFor(
                            { target.committedURL == url && target.title == "Example Domain" && !target.loading },
                            iterations: 180)
                    else { finish(error: "Public HTTPS navigation failed for " + host); return false }
                }
            }
            checks.append("lorica-live-https")
        }
        return true
    }
}
