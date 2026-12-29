import AppKit
import AvenBridge
import AvenKit
import Security
import SecurityInterface
import SwiftUI

@MainActor
final class EngineSmoke {
    static let headlessProtocol = "aven-local-headless-v1"
    static let headlessVPNProtocol = "aven-local-headless-vpn-v1"
    static var isHeadless: Bool {
        headlessEnabled(arguments: ProcessInfo.processInfo.arguments)
    }
    static func headlessEnabled(arguments: [String]) -> Bool {
        let suites = arguments.filter { $0.hasPrefix("--aven-smoke-") && $0.hasSuffix("-only") }
        var allowed = [
            "--aven-smoke-headless", "--aven-smoke-arc-import-only", "--aven-smoke-history-only",
            "--aven-smoke-vpn-only", "--aven-smoke-glance-colors-only", "--aven-smoke-folio-only",
            "--aven-smoke-pdf-only", "--aven-smoke-full-page-only", "--aven-smoke-cosmetic-only",
        ]
        #if AVEN_EXAMPLE_MODULES
            allowed.append("--aven-smoke-module-settings-only")
        #endif
        let fields = [
            "--aven-smoke-result=", "--aven-smoke-url=", "--aven-smoke-bad-tls-url=", "--aven-smoke-vpn-gateway=",
            "--aven-smoke-vpn-direct-url=",
        ]
        guard
            arguments.filter({ $0.hasPrefix("--aven-smoke-") }).allSatisfy({ argument in
                allowed.contains(argument) || fields.contains(where: argument.hasPrefix)
            })
        else { return false }
        return arguments.contains("--aven-smoke-headless")
            && arguments.contains { $0.hasPrefix("--aven-smoke-result=") }
            && suites.count == 1 && allowed.contains(suites[0])
    }

    let engine: AVEngine
    let window: NSWindow
    let shortcutStore: AvenStore
    private let hoverPreview: LinkHoverPreview
    let resultURL: URL
    let fixture: URL
    let badTLS: URL
    let firstProfile: String
    var first: AVPage?
    var second: AVPage?
    var host: NSView?
    var profileStore: AvenStore?
    var downloadID: String?
    var renamedDownload: URL?
    var step = 0
    var checks = ["bridge-version"]
    private(set) var isFinishing = false
    private let splitDrag: TabDragSession
    var deadline = Date().addingTimeInterval(60)

    init?(
        engine: AVEngine, window: NSWindow, shortcutStore: AvenStore, hoverPreview: LinkHoverPreview,
        drag: TabDragSession
    ) {
        let arguments = ProcessInfo.processInfo.arguments
        guard
            let result = arguments.first(where: { $0.hasPrefix("--aven-smoke-result=") })?.split(
                separator: "=", maxSplits: 1
            ).last,
            let address = arguments.first(where: { $0.hasPrefix("--aven-smoke-url=") })?.split(
                separator: "=", maxSplits: 1
            ).last,
            let fixture = URL(string: String(address)), fixture.host == "127.0.0.1",
            let tls = arguments.first(where: { $0.hasPrefix("--aven-smoke-bad-tls-url=") })?.split(
                separator: "=", maxSplits: 1
            ).last,
            let badTLS = URL(string: String(tls)), badTLS.scheme == "https", badTLS.host == "127.0.0.1"
        else { return nil }
        self.engine = engine; self.window = window; self.fixture = fixture; self.badTLS = badTLS
        self.shortcutStore = shortcutStore
        firstProfile = shortcutStore.space.profileID.uuidString
        self.hoverPreview = hoverPreview
        splitDrag = drag
        resultURL = URL(fileURLWithPath: String(result))
    }

    func start() {
        guard engine.bridgeVersion == AVBridgeVersion else { finish(error: "Bridge ABI mismatch"); return }
        // Keep the physical cursor from changing scripted hover states.
        window.ignoresMouseEvents = true
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--aven-smoke-quick-view-hover-only") || arguments.contains("--aven-smoke-tab-media-only")
            || arguments.contains("--aven-smoke-tab-switch-only") || arguments.contains("--aven-smoke-error-page-only")
            || arguments.contains("--aven-smoke-extension-actions-only")
        {
            // Presentation fixtures need a fixed viewport, including against AX resize requests.
            window.styleMask.remove(.resizable)
            window.contentMinSize = NSSize(width: 1180, height: 780)
            window.contentMaxSize = NSSize(width: 1180, height: 780)
        }
        window.setContentSize(NSSize(width: 1180, height: 780))
        if let area = NSScreen.screens.first?.visibleFrame {
            window.setFrameOrigin(
                NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        }
        Task {
            if arguments.contains("--aven-smoke-folio-only") {
                #if AVEN_FOLIO
                    await checkFolioSplit()
                #else
                    finish(error: "Folio unavailable")
                #endif
                return
            }
            if arguments.contains("--aven-smoke-cosmetic-only") {
                await checkCosmeticFiltering()
                return
            }
            if arguments.contains("--aven-smoke-full-page-only") {
                await checkFullPageCapture()
                return
            }
            if arguments.contains("--aven-smoke-pdf-only") {
                await checkPDFViewer()
                return
            }

            #if AVEN_EXAMPLE_MODULES
                if arguments.contains("--aven-smoke-module-settings-only") {
                    await checkModuleSettings()
                    return
                }
            #endif
            if arguments.contains("--aven-smoke-glance-colors-only") {
                await checkGlanceColors()
                return
            }
            if arguments.contains("--aven-smoke-error-page-only") {
                await checkNetworkErrorPage()
                return
            }
            if arguments.contains("--aven-smoke-extension-actions-only") {
                shortcutStore.navigate(extensionFixture.absoluteString)
                guard await waitFor({ self.shortcutStore.selectedPage != nil }),
                    let page = shortcutStore.selectedPage
                else { finish(error: "Missing extension source page"); return }
                if await checkExtensionActions(page: page, store: shortcutStore) { finish(error: nil) }
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-dock-only") {
                await checkDockWindows()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-fullscreen-only") {
                await checkContentFullscreen()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-glance-focus-only") {
                await checkGlanceFocus()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-tab-switch-only") {
                await checkWarmTabSwitching()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-renderer-stability-only") {
                await checkRendererStability()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-vpn-only") {
                await checkSpaceVPN()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-private-storage-only") {
                await checkPrivateStorage()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-arc-import-only") {
                await checkArcCredentialImport()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-media-panel-only") {
                await checkMediaPanel()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-protected-page-only") {
                await checkProtectedPage()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-developer-mode-only") {
                await checkDeveloperMode()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-quick-view-hover-only") {
                await checkLinkHoverPreview()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-website-profiles-only") {
                await checkWebsiteProfileBindings()
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-history-only") {
                guard await checkNetworkRequestCleanup(), await checkHeadlessPlayback() else { return }
                guard shortcutStore.createProfile("History isolation") != nil else {
                    finish(error: "Could not create the history isolation profile"); return
                }
                if await checkCommandBarHistory(shortcutStore) {
                    if await checkTabOpenerNavigation() { finish(error: nil) }
                }
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--aven-smoke-roadmap-only") {
                await checkRoadmapFeatures()
                return
            }
            let tabMediaOnly = ProcessInfo.processInfo.arguments.contains("--aven-smoke-tab-media-only")
            let meetingOnly = ProcessInfo.processInfo.arguments.contains("--aven-smoke-meeting-pip-only")
            if tabMediaOnly || meetingOnly || ProcessInfo.processInfo.arguments.contains("--aven-smoke-pip-only") {
                shortcutStore.navigate(fixture.appendingPathComponent("next").absoluteString)
                guard await waitFor({ shortcutStore.selectedPage?.title.hasPrefix("next-") == true }),
                    let page = shortcutStore.selectedPage
                else { finish(error: "Media smoke could not open its source tab"); return }
                let passed =
                    if tabMediaOnly {
                        await checkTabMedia(store: shortcutStore, page: page)
                    } else if meetingOnly {
                        await checkMeetingPictureInPicture(store: shortcutStore, page: page, verifyDevices: false)
                    } else {
                        await checkPictureInPicture(store: shortcutStore, page: page, verifyDevices: false)
                    }
                if passed {
                    finish(error: nil)
                }
                return
            }
            guard await checkPrivateBrowsing() else { return }
            deadline = Date().addingTimeInterval(60)
            startRendererChecks()
        }
    }

    private func checkArcCredentialImport() async {
        guard let first = shortcutStore.createProfile("Arc fixture first"),
            let second = shortcutStore.createProfile("Arc fixture second")
        else { finish(error: "Could not create Arc fixture profiles"); return }
        func passwords(_ value: String, profile: UUID) async throws -> (Int, Int, String?) {
            let csv = Data("url,username,password\r\nhttps://arc-import.example.test/,fixture,\(value)\r\n".utf8)
            return try await ArcPasswordImport.withAnonymousCSV(csv) { file in
                await withCheckedContinuation { continuation in
                    engine.importPasswords(file, profile: profile.uuidString) {
                        continuation.resume(returning: ($0, $1, $2))
                    }
                }
            }
        }
        do {
            let initial = try await passwords("fixture-original", profile: first)
            guard initial.0 == 1, initial.2 == nil else {
                finish(error: "Chromium could not import the anonymous password descriptor"); return
            }
            checks.append("arc-password-anonymous-descriptor")
            let conflict = try await passwords("fixture-replacement", profile: first)
            guard conflict.0 == 0, conflict.1 == 1, conflict.2 == nil else {
                finish(error: "Password import did not keep an existing login on conflict"); return
            }
            checks.append("arc-password-conflicts-kept")
            let separate = try await passwords("fixture-original", profile: second)
            guard separate.0 == 1, separate.2 == nil else {
                finish(error: "Password import crossed fixture profile boundaries"); return
            }
            checks.append("arc-password-profile-isolation")
            let file = resultURL.deletingLastPathComponent().appendingPathComponent("arc-cookie-fixture.json")
            defer { try? FileManager.default.removeItem(at: file) }
            try JSONSerialization.data(withJSONObject: [
                [
                    "domain": "arc-import.example.test", "name": "fixture", "value": "fixture-session", "path": "/",
                    "hostOnly": true, "secure": true, "httpOnly": true, "sameSite": "lax",
                    "expirationDate": Date().addingTimeInterval(3600).timeIntervalSince1970,
                ]
            ]).write(to: file)
            let cookies = try BrowserCookieImport(file: file)
            let imported = try await shortcutStore.importCookies(cookies, into: first)
            let existing = try await shortcutStore.importCookies(cookies, into: first)
            let isolated = try await shortcutStore.importCookies(cookies, into: second)
            guard imported.imported == 1, existing.imported == 0, isolated.imported == 1 else {
                finish(error: "Cookie import did not preserve existing cookies and profile isolation"); return
            }
            checks.append("arc-cookie-profile-isolation")
            var source = LiveFolderSource(service: .feeds)
            source.feeds = [fixture.appendingPathComponent("live-folder-feed")]
            try await shortcutStore.liveFolders.configure(source, spaceID: shortcutStore.space.id, secret: "", user: "")
            guard let folder = shortcutStore.space.folders.first(where: { $0.live?.service == .feeds }),
                await waitFor({ self.shortcutStore.liveFolders.statuses[folder.id]?.refreshing == false }),
                shortcutStore.liveFolders.statuses[folder.id]?.error == nil
            else { finish(error: "Native feed refresh did not finish"); return }
            let items = shortcutStore.space.tabs.filter { $0.folderID == folder.id }
            guard items.map(\.title) == ["Aven fixture article"],
                items.allSatisfy({ shortcutStore.pages[$0.id] == nil })
            else { finish(error: "Native feed refresh did not create unloaded pins"); return }
            checks.append("live-folder-native-feed-refresh")
            finish(error: nil)
        } catch { finish(error: "Arc native import fixture failed: \(error.localizedDescription)") }
    }

    private func checkMediaPanel() async {
        guard ProcessInfo.processInfo.environment["AVEN_MEDIA_FIXTURE_DIR"] != nil else {
            finish(error: "Missing Media fixture directory"); return
        }
        let board = NSPasteboard(name: .init("AvenSmoke-\(ProcessInfo.processInfo.processIdentifier)"))
        let store = shortcutStore
        let library = store.mediaLibrary
        store.navigate(fixture.appendingPathComponent("media-panel").absoluteString)
        activateTestWindow()
        guard
            await waitFor({
                store.selectedPage?.title == "media-entry-ready"
                    && store.selectedPage?.screenshotViewport.isEmpty == false
            }),
            let page = store.selectedPage
        else { finish(error: "Media source page did not load"); return }
        let width = page.screenshotViewport.width
        board.clearContents()
        board.setString("Media fixture text", forType: .string)
        store.clipboard.activate(for: store)
        store.performCommand(.media)
        guard
            await waitFor({
                store.librarySection == .media && page.screenshotViewport.width < width
                    && !page.screenshotViewport.isEmpty
            }),
            store.selectedPage === page
        else { finish(error: "Media did not resize and retain the live page"); return }
        checks += ["media-live-page", "media-page-resize"]
        guard await store.pasteMediaText("Media fixture text"), await waitFor({ page.title == "media-entry-inserted" })
        else {
            finish(error: "Media text did not reach the focused input through a trusted edit"); return
        }
        checks.append("media-text-insertion")
        guard board.string(forType: .string) == "Media fixture text" else {
            finish(error: "Media text insertion changed the clipboard"); return
        }
        checks.append("media-clipboard-preserved")
        await library.refresh()
        guard let item = library.files.first, item.title == "media-fixture.svg" else {
            finish(error: "Media did not discover the isolated file fixture"); return
        }
        checks.append("media-file-discovery")
        library.preview = item
        guard store.dismissActiveFeature(), library.preview == nil, store.librarySection == .media else {
            finish(error: "Dismissing the Media preview closed its panel"); return
        }
        store.performCommand(.media)
        guard await waitFor({ store.librarySection == nil && page.screenshotViewport.width == width }),
            store.selectedPage === page
        else {
            finish(error: "Closing Media did not restore the page layout"); return
        }
        checks.append("media-preview-dismissal")
        if ProcessInfo.processInfo.arguments.contains("--aven-smoke-stay-open") {
            let image = NSImage(size: NSSize(width: 160, height: 100))
            image.lockFocus()
            NSColor.systemTeal.setFill(); NSRect(x: 0, y: 0, width: 160, height: 100).fill()
            image.unlockFocus()
            if let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                let png = bitmap.representation(using: .png, properties: [:])
            {
                board.clearContents(); board.setData(png, forType: .png); store.clipboard.capture()
            }
        }
        finish(error: nil)
    }

    private func checkProtectedPage() async {
        shortcutStore.navigate(fixture.appendingPathComponent("next").absoluteString)
        guard await waitFor({ self.shortcutStore.selectedPage?.title.hasPrefix("next-") == true }),
            let page = shortcutStore.selectedPage
        else {
            finish(error: "Protected-page fixture did not load"); return
        }
        page.accessLocked = true
        guard page.accessLocked, page.screenshotViewport.isEmpty, page.audioMuted,
            cachedFrameID(page) == nil, page.hasDisplayFrame == false,
            page.nativeView.isAccessibilityHidden()
        else {
            finish(error: "Locking did not hide and mute the page"); return
        }
        page.setVisible(true)
        page.focus()
        page.perform(.developerTools)
        guard page.screenshotViewport.isEmpty else {
            finish(error: "A locked page became visible"); return
        }
        let image = await withCheckedContinuation { continuation in
            page.captureScreenshot(in: .zero) { continuation.resume(returning: $0) }
        }
        guard image == nil else { finish(error: "A locked page returned a screenshot"); return }
        page.accessLocked = false
        page.setVisible(true)
        guard !page.accessLocked, !page.audioMuted, !page.nativeView.isAccessibilityHidden(),
            await waitFor({ !page.screenshotViewport.isEmpty }), shortcutStore.selectedPage === page
        else {
            finish(error: "Unlocking did not resume the same page"); return
        }
        checks += [
            "protected-page-hidden", "protected-page-muted", "protected-page-capture-denied", "protected-page-resumed",
        ]
        finish(error: nil)
    }

    private func checkDeveloperMode() async {
        let address = fixture.appendingPathComponent("developer-capture")
        shortcutStore.navigate(address.absoluteString)
        activateTestWindow()
        guard
            await waitFor({
                self.shortcutStore.selectedPage?.title == "Aven Capture Fixture"
                    && self.shortcutStore.selectedPage?.screenshotViewport.isEmpty == false
            }), let page = shortcutStore.selectedPage, shortcutStore.developerMode
        else { finish(error: "Localhost did not open in Developer Mode"); return }
        let view = page.screenshotViewport
        guard await sendShortcut(.init("d", .control), keyCode: 2) else {
            finish(error: "Could not send Control-D to the browser"); return
        }
        guard await waitFor({ !self.shortcutStore.developerMode && page.screenshotViewport.height > view.height })
        else { finish(error: "Toggling Developer Mode did not reclaim toolbar space"); return }
        guard await sendShortcut(.init("d", .control), keyCode: 2) else {
            finish(error: "Could not send Control-D to the browser"); return
        }
        guard await waitFor({ self.shortcutStore.developerMode && page.screenshotViewport.height == view.height })
        else { finish(error: "Developer Mode did not restore its toolbar"); return }
        checks.append("developer-toolbar")

        let element: CGRect? = await withCheckedContinuation { continuation in
            page.screenshotElement(at: CGPoint(x: 0.3, y: 0.3)) { result in
                continuation.resume(returning: result?.rectValue)
            }
        }
        guard let element, abs(element.minX - 0.2) < 0.01, abs(element.minY - 0.2) < 0.01,
            abs(element.width - 0.4) < 0.01, abs(element.height - 0.4) < 0.01
        else { finish(error: "Capture did not find the element at its viewport coordinates"); return }
        func bitmap(_ rect: CGRect) async -> NSBitmapImageRep? {
            let data: Data? = await withCheckedContinuation { continuation in
                page.captureScreenshot(in: rect) { image in
                    Task { @MainActor in continuation.resume(returning: image?.tiffRepresentation) }
                }
            }
            return data.flatMap { NSBitmapImageRep(data: $0) }
        }
        let full = await bitmap(CGRect(x: 0, y: 0, width: 1, height: 1))
        let cropped = await bitmap(element)
        guard let full, let cropped else {
            finish(error: "Chromium did not return capture images (full: \(full != nil), cropped: \(cropped != nil))")
            return
        }
        let color = cropped.colorAt(x: cropped.pixelsWide / 2, y: cropped.pixelsHigh / 2)?.usingColorSpace(.sRGB)
        guard
            abs(Double(cropped.pixelsWide) / Double(full.pixelsWide) - 0.4) < 0.02,
            abs(Double(cropped.pixelsHigh) / Double(full.pixelsHigh) - 0.4) < 0.02,
            let color, color.redComponent > 0.8, color.redComponent - color.greenComponent > 0.4
        else {
            finish(
                error:
                    "Capture size \(full.size) → \(cropped.size), viewport \(view), center \(String(describing: color))"
            )
            return
        }
        checks.append("developer-screenshot")

        window.ignoresMouseEvents = false
        shortcutStore.selectingScreenshotRegion = true
        try? await Task.sleep(for: .milliseconds(180))
        let point = page.nativeView.convert(NSPoint(x: view.width * 0.3, y: view.height * 0.3), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { finish(error: "Could not click the capture fixture"); return }
            NSApp.sendEvent(event)
        }
        guard await waitFor({ !self.shortcutStore.selectingScreenshotRegion }) else {
            finish(error: "Clicking an element did not finish region selection"); return
        }
        let anchor = page.nativeView.convert(captureRect(element, in: view), to: nil)
        var menuFrame: CGRect?
        guard
            await waitFor({
                guard let region = (self.window as? AvenPopoverWindow)?.popoverRegion,
                    region.dismiss != nil, !region.bounds.isEmpty
                else { return false }
                let frame = region.convert(region.bounds, to: nil)
                menuFrame = frame
                let sideGap = min(abs(frame.minX - anchor.maxX), abs(frame.maxX - anchor.minX))
                return sideGap < 64 && abs(frame.midY - anchor.midY) < 100
            })
        else {
            finish(
                error: "Region preview did not open next to its capture (\(String(describing: menuFrame)), \(anchor))")
            return
        }
        checks.append("developer-region-interaction")
        guard await sendShortcut(.escape, keyCode: 53),
            await waitFor({ (self.window as? AvenPopoverWindow)?.popoverRegion?.dismiss == nil })
        else { finish(error: "Escape did not dismiss the region capture menu"); return }
        shortcutStore.performCommand(.developerMode)
        guard await waitFor({ !self.shortcutStore.developerMode && page.screenshotViewport.height > view.height })
        else {
            finish(error: "Could not dismiss the capture preview"); return
        }
        shortcutStore.performCommand(.developerMode)
        guard await waitFor({ self.shortcutStore.developerMode && page.screenshotViewport.size == view.size }) else {
            finish(error: "The toolbar did not return after capture"); return
        }
        window.ignoresMouseEvents = true

        page.perform(.networkInspector)
        guard
            await waitFor({ page.screenshotViewport.height < view.height || page.screenshotViewport.width < view.width }
            )
        else { finish(error: "Network Inspector did not dock beside the page"); return }
        page.perform(.performancePanel)
        page.perform(.sourcesPanel)
        page.perform(.javaScriptConsole)
        page.perform(.developerTools)
        guard await waitFor({ page.screenshotViewport.size == view.size })
        else { finish(error: "DevTools did not close after opening panels"); return }
        checks.append("developer-tools")
        window.ignoresMouseEvents = false
        guard await checkSitePermissions(store: shortcutStore, page: page) else { return }
        guard await checkDeveloperSplitPanes(page: page) else { return }
        finish(error: nil)
    }

    private func checkDeveloperSplitPanes(page: AVPage) async -> Bool {
        let store = shortcutStore
        guard let firstID = store.selectedTab?.id else { return false }
        store.navigate(fixture.appendingPathComponent("next").absoluteString)
        guard await waitFor({ store.selectedTab?.id != firstID && store.selectedPage?.loading == false }),
            let secondID = store.selectedTab?.id, let second = store.selectedPage
        else { finish(error: "Could not open the second developer pane"); return false }
        store.performCommand(.developerMode)
        store.applySplit([firstID, secondID], layout: .sideBySide, focus: secondID)
        guard
            await waitFor({
                page.nativeView.window === self.window && second.nativeView.window === self.window
                    && page.screenshotViewport.width > 100
                    && page.screenshotViewport.height + 20 < second.screenshotViewport.height
            })
        else { finish(error: "Each split did not reserve space for its own developer header"); return false }
        let developerSize = page.screenshotViewport.size
        let ordinarySize = second.screenshotViewport.size
        guard page.nativeView.superview?.layer?.cornerRadius == 0,
            second.nativeView.superview?.layer?.cornerRadius == 0
        else { finish(error: "The page still owns rounding inside the pane container"); return false }
        store.selectTab(firstID)
        guard
            await waitFor({
                page.screenshotViewport.size == developerSize && second.screenshotViewport.size == ordinarySize
            })
        else { finish(error: "Focusing a developer pane changed another pane's header"); return false }
        checks.append("developer-pane-isolation")
        store.selectTab(secondID)
        store.performCommand(.developerMode)
        guard await waitFor({ abs(page.screenshotViewport.height - second.screenshotViewport.height) < 1 })
        else { finish(error: "The second pane did not show its own developer header"); return false }
        store.performCommand(.developerMode)
        guard
            await waitFor({
                page.screenshotViewport.size == developerSize && second.screenshotViewport.size == ordinarySize
            })
        else { finish(error: "Hiding one developer header changed the other pane"); return false }
        checks.append("developer-pane-toolbar-layout")
        return true
    }

    private func checkLinkHoverPreview() async {
        let store = shortcutStore
        let controller = hoverPreview
        guard let quickView = controller.coordinator else { finish(error: "Quick View is unavailable"); return }
        activateTestWindow()
        let links = fixture.appendingPathComponent("quick-view-hover")
        let seed = fixture.appendingPathComponent("private-write")
        guard let work = store.createProfile("Bound"), store.setWebsiteProfile(work, for: "localhost")
        else { finish(error: "Could not set up the preview profiles"); return }
        var components = URLComponents(url: seed, resolvingAgainstBaseURL: false)
        components?.host = "localhost"
        guard let boundSeed = components?.url else { finish(error: "Invalid preview fixture"); return }
        store.navigate(boundSeed.absoluteString)
        guard await waitFor({ store.selectedPage?.url == boundSeed && store.selectedPage?.loading == false })
        else { finish(error: "Could not seed the bound profile for the preview"); return }
        let stylePage = fixture.appendingPathComponent("quick-view-style")
        let css = "html, body { background: transparent !important; --aven-test-style: applied; }"
        engine.setTransparencyStyles([:], overrides: ["127.0.0.1": css], opaqueHosts: [])
        store.navigate(stylePage.absoluteString)
        guard await waitFor({ store.selectedPage?.title == "quick-view-custom-style" }) else {
            finish(error: "A regular tab did not apply the custom style fixture")
            return
        }
        store.navigate(links.absoluteString)
        guard
            await waitFor({ store.selectedPage?.title == "quick-view-hover" && store.selectedPage?.loading == false }),
            let source = store.selectedPage
        else { finish(error: "Could not load the source links"); return }
        activateTestWindow()
        guard await waitFor({ source.nativeView.window === window && window.isKeyWindow }) else {
            finish(error: "The source links did not mount in the active fixture window")
            return
        }
        let initialFrame = window.frame
        guard
            await waitFor({
                window.frame.size == NSSize(width: 1180, height: 780)
                    && source.screenshotViewport.width >= 364 && source.screenshotViewport.height >= 252
            })
        else {
            finish(
                error:
                    "Quick View fixture could not establish its viewport: \(initialFrame) → \(window.frame), source \(source.screenshotViewport), "
                    + "limits \(window.minSize)…\(window.maxSize), content limits \(window.contentMinSize)…\(window.contentMaxSize), "
                    + "aspect \(window.aspectRatio)/\(window.contentAspectRatio), root \(String(describing: window.contentView?.frame))"
            )
            return
        }
        let initialTabCount = store.space.tabs.count
        controller.detach()
        controller.attach(to: window, observePointer: false)
        guard let deliverHover = store.hoveredLinkChanged else {
            finish(error: "Quick View did not observe the browser window")
            return
        }
        var hoveredURL: URL?
        var hitView: String?
        var overFixtureLink = false
        var trace = [String]()
        let previewChanges = controller.$preview.sink { value in
            trace.append(value.map { "preview \($0.url.path) \($0.page?.title ?? "pending")" } ?? "dismissed")
        }
        defer { previewChanges.cancel() }
        store.hoveredLinkChanged = { tab, url in
            // AppKit can report a leave for the physical cursor while the fixture holds a synthetic position.
            if url == nil, overFixtureLink { return }
            hoveredURL = url
            trace.append(url.map { "link \($0.path)" } ?? "left link")
            deliverHover(tab, url)
        }
        defer { store.hoveredLinkChanged = deliverHover }

        func move(y: CGFloat, flags: NSEvent.ModifierFlags = [], overLink: Bool = true) {
            if !window.isKeyWindow { activateTestWindow() }
            overFixtureLink = overLink
            let native = source.nativeView
            let point = native.convert(NSPoint(x: 40, y: native.isFlipped ? y : native.bounds.height - y), to: nil)
            if let event = NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
            {
                // Feed both consumers of a mouse move without sampling the physical cursor.
                controller.updatePointer(at: point, modifiers: flags)
                let expectedLink = y < 50 ? "/quick-view-style" : "/website-profile-redirect"
                if overLink, let hoveredURL, hoveredURL.path == expectedLink,
                    let tab = UUID(uuidString: source.identifier)
                {
                    deliverHover(tab, hoveredURL)
                }
                if let root = window.contentView,
                    let hit = root.hitTest(root.superview?.convert(point, from: nil) ?? point),
                    hit.isDescendant(of: native)
                {
                    hitView = String(describing: type(of: hit))
                    hit.mouseMoved(with: event)
                }
            }
        }
        func clickPreview(y: CGFloat, modifiers: NSEvent.ModifierFlags) -> Bool {
            let native = source.nativeView
            let point = native.convert(NSPoint(x: 40, y: native.isFlipped ? y : native.bounds.height - y), to: nil)
            return [NSEvent.EventType.leftMouseDown, .leftMouseUp].allSatisfy { type in
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: modifiers,
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    )
                else { return false }
                return controller.handle(event)
            }
        }
        guard
            await waitFor({
                move(y: 32)
                return hoveredURL?.path == "/quick-view-style"
            })
        else {
            finish(error: "Chromium did not report the first hovered link. Hit view: \(hitView ?? "none").")
            return
        }
        try? await Task.sleep(for: .milliseconds(550))
        guard controller.preview == nil else { finish(error: "Preview opened without a modifier"); return }
        guard
            await waitFor({
                move(y: 32, flags: .shift)
                return controller.preview?.page?.title == "quick-view-native-style-large-viewport"
                    && controller.preview?.page?.nativeView.window === window
            }),
            let previewPage = controller.preview?.page, previewPage.nativeView.window === window,
            previewPage.audioMuted, store.selectedPage === source, store.space.tabs.count == initialTabCount
        else {
            finish(
                error: "Shift hover did not display a muted preview. "
                    + "Page: \(controller.preview?.page?.title ?? "none"), "
                    + "viewport: \(String(describing: controller.preview?.page?.screenshotViewport)), "
                    + "native: \(String(describing: controller.preview?.page?.nativeView.frame)), "
                    + "zoom: \(String(describing: controller.preview?.page?.zoomFactor)), "
                    + "window: \(String(describing: window.contentView?.bounds.size)), "
                    + "frame: \(window.frame), initial frame: \(initialFrame), "
                    + "source: \(source.screenshotViewport.size), "
                    + "host: \(String(describing: controller.preview?.page?.nativeView.superview?.bounds.size)), "
                    + "link: \(hoveredURL?.path ?? "none"), hit view: \(hitView ?? "none"). "
                    + "\(trace.suffix(12))")
            return
        }
        let native = previewPage.nativeView
        let previewSize = native.convert(native.bounds, to: nil).size
        guard abs(previewSize.width - 348) < 1, abs(previewSize.height - 204) < 1,
            abs(previewPage.zoomFactor - 0.4) < 0.001, abs(source.zoomFactor - 1) < 0.001
        else {
            finish(error: "The live page occupied \(previewSize) inside the 348 × 204 Quick View card")
            return
        }
        checks.append("quick-view-preview-fills-card")
        move(y: 32)
        try? await Task.sleep(for: .milliseconds(450))
        guard controller.preview?.page === previewPage else {
            finish(error: "Releasing Shift dismissed a preview while the pointer was still over the link")
            return
        }
        move(y: 240, overLink: false)
        guard await waitFor({ controller.preview == nil }) else {
            finish(error: "Moving off the link inside the same page did not dismiss the preview"); return
        }
        checks.append("quick-view-hover-trigger")

        guard
            await waitFor({
                move(y: 32, flags: .shift)
                return controller.preview?.page?.title == "quick-view-native-style-large-viewport"
            }), let original = controller.preview?.page
        else {
            finish(error: "Could not reopen the small preview for expansion")
            return
        }
        guard clickPreview(y: 32, modifiers: .shift) else {
            finish(error: "Shift-click did not activate the small preview")
            return
        }
        guard
            await waitFor({
                quickView.quickView?.page === original && quickView.quickView?.contentRevealed == true
            }), let expanded = quickView.quickView, !original.audioMuted, controller.preview == nil,
            abs(original.zoomFactor - 1) < 0.001,
            store.selectedPage === source, store.space.tabs.count == initialTabCount
        else {
            finish(error: "Shift-click did not transfer the live page into full Quick View")
            return
        }
        checks.append("quick-view-expand-live-page")
        engine.setTransparencyStyles(["127.0.0.1": css], overrides: ["127.0.0.1": css], opaqueHosts: [])
        try? await Task.sleep(for: .milliseconds(150))
        guard original.title.hasPrefix("quick-view-native-style"), original.ignoresSiteStyles else {
            finish(error: "Full Quick View inherited regular-tab styling")
            return
        }
        quickView.close(expanded.id)
        guard await waitFor({ quickView.quickView == nil }) else {
            finish(error: "Expanded Quick View did not close")
            return
        }
        quickView.open(stylePage, asQuickView: true)
        guard
            await waitFor({
                quickView.quickView?.page?.title.hasPrefix("quick-view-native-style") == true
                    && quickView.quickView?.contentRevealed == true
            }), let directlyOpened = quickView.quickView
        else {
            finish(error: "A directly opened Quick View inherited regular-tab styling")
            return
        }
        quickView.close(directlyOpened.id)
        guard await waitFor({ quickView.quickView == nil }) else {
            finish(error: "Directly opened Quick View did not close")
            return
        }
        checks.append("quick-view-style-isolation")

        store.updatePreferences { $0.quickViewHoverModifier = .option }
        move(y: 240, overLink: false)
        // Let the settings change and the renderer's mouse-leave notification settle before hovering the next link.
        try? await Task.sleep(for: .milliseconds(150))
        guard
            await waitFor({
                move(y: 82, flags: .shift)
                return hoveredURL?.path == "/website-profile-redirect"
            })
        else {
            finish(error: "Chromium did not report the second hovered link.")
            return
        }
        try? await Task.sleep(for: .milliseconds(550))
        guard controller.preview == nil else { finish(error: "Preview ignored the configured modifier"); return }
        guard
            await waitFor({
                move(y: 82, flags: .option)
                return controller.preview?.page?.title == "bound-cookie-on-first-request"
            }), let boundPage = controller.preview?.page,
            store.selectedPage === source, store.space.tabs.count == initialTabCount
        else {
            finish(
                error: "Quick View did not finish the profile redirect. "
                    + "Page: \(controller.preview?.page?.title ?? "none"), "
                    + "address: \(controller.preview?.url.absoluteString ?? "none"), "
                    + "link: \(hoveredURL?.path ?? "none"). \(trace.suffix(12))")
            return
        }
        move(y: 82)
        guard clickPreview(y: 82, modifiers: .shift),
            await waitFor({
                quickView.quickView?.page === boundPage
                    && quickView.quickView?.record.profileID == work
                    && quickView.quickView?.contentRevealed == true
            }), controller.preview == nil
        else {
            finish(error: "Expanding with a custom hover modifier lost the assigned profile or reloaded the page")
            return
        }
        checks.append("quick-view-hover-profile-isolation")
        finish(error: nil)
    }

    private func checkWebsiteProfileBindings() async {
        let store = shortcutStore
        let space = store.space
        var target = URLComponents(url: fixture, resolvingAgainstBaseURL: false)
        target?.host = "localhost"
        guard let target = target?.url else { finish(error: "Invalid website profile fixture"); return }
        let seed = target.appendingPathComponent("private-regular")
        let read = target.appendingPathComponent("private-read")
        store.navigate(seed.absoluteString)
        guard await waitFor({ store.selectedPage?.url == seed && store.selectedPage?.loading == false }),
            let original = store.selectedPage
        else { finish(error: "Could not seed the Space profile’s cookies and local storage"); return }
        original.load(read)
        guard await waitFor({ original.title == "regular-regular" && !original.loading }) else {
            finish(error: "The Space profile could not read its seeded data"); return
        }

        guard let work = store.createProfile("Bound"), store.setWebsiteProfile(work, for: "localhost") else {
            finish(error: "Could not bind fixture host"); return
        }
        store.navigate(read.absoluteString)
        guard await waitFor({ store.selectedPage?.title == "empty-empty" && store.selectedPage?.loading == false }),
            let bound = store.selectedPage, store.selectedProfileID == work, store.space.id == space.id
        else { finish(error: "The bound tab did not open in its own Chromium profile"); return }
        let write = target.appendingPathComponent("private-write")
        bound.load(write)
        guard await waitFor({ bound.url == write && !bound.loading }) else {
            finish(error: "Could not write the bound profile’s data"); return
        }
        bound.load(read)
        guard await waitFor({ bound.title == "private-private" && !bound.loading }) else {
            finish(error: "Could not seed the bound profile’s cookies and local storage"); return
        }
        checks.append("website-profile-storage-isolation")

        store.navigate(fixture.appendingPathComponent("website-profile-redirect").absoluteString)
        guard
            await waitFor({
                store.selectedPage?.title == "bound-cookie-on-first-request" && store.selectedPage?.loading == false
            }), store.selectedProfileID == work, store.space.id == space.id
        else { finish(error: "The redirect reached its target in the wrong Chromium profile"); return }
        checks.append("website-profile-redirect-before-request")

        store.setWebsiteProfile(nil, for: "localhost")
        original.load(read)
        guard await waitFor({ original.title == "regular-regular" && !original.loading }) else {
            finish(error: "The bound tab modified the Space profile’s storage"); return
        }
        bound.load(read)
        guard await waitFor({ bound.title == "private-private" && !bound.loading }) else {
            finish(error: "Removing the rule changed an open tab’s storage context"); return
        }
        finish(error: nil)
    }

    private func checkRoadmapFeatures() async {
        let store = shortcutStore
        guard !window.styleMask.contains(.titled), window.toolbar == nil, window.canBecomeKey,
            window.contentView?.layer?.cornerRadius == BrowserShape.cornerRadius
        else { finish(error: "The browser window did not initialize with its borderless frame"); return }
        let start = fixture.appendingPathComponent("viewport-size")
        let article = fixture.appendingPathComponent("reader-article")
        let end = fixture.appendingPathComponent("shortcuts")
        store.navigate(start.absoluteString)
        guard await waitFor({ store.selectedPage?.url == start && store.selectedPage?.loading == false }),
            let page = store.selectedPage, let tab = store.selectedTab
        else { finish(error: "Initial roadmap fixture did not load"); return }
        if store.developerMode { store.performCommand(.developerMode) }
        guard await checkRapidResize(page) else { return }
        page.load(article)
        guard await waitFor({ page.title == "Aven Reader Fixture" && !page.loading && store.readerAvailable }) else {
            finish(error: "Reader did not automatically detect the article"); return
        }
        page.load(end)
        guard await waitFor({ page.url == end && !page.loading }) else {
            finish(error: "Forward-history fixture did not load"); return
        }
        page.goBack()
        guard await waitFor({ page.url == article && !page.loading && page.canGoForward && store.readerAvailable })
        else {
            finish(error: "Could not set up the saved history position"); return
        }
        activateTestWindow()
        window.ignoresMouseEvents = false
        func click(_ point: NSPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                {
                    NSApp.sendEvent(event)
                }
            }
        }
        guard let content = window.contentView else {
            finish(error: "Reader fixture is missing its content view"); return
        }
        let readerLeading = page.nativeView.convert(page.nativeView.bounds, to: nil).minX
        func addressBar(hovered: Bool) -> some View {
            AddressBar(store: store).environment(\.sidebarControlsVisible, hovered)
                .transaction { $0.disablesAnimations = true }
        }
        let bar = NSHostingView(rootView: addressBar(hovered: false))
        bar.frame = NSRect(x: 16, y: 120, width: 300, height: 36)
        content.addSubview(bar)
        let readerButton = bar.convert(NSPoint(x: bar.bounds.maxX - 79, y: bar.bounds.midY), to: nil)
        click(readerButton)
        guard store.readerArticle == nil else {
            bar.removeFromSuperview()
            finish(error: "Reader opened from a hidden address-bar button"); return
        }
        bar.rootView = addressBar(hovered: true)
        bar.layoutSubtreeIfNeeded()
        click(readerButton)
        bar.removeFromSuperview()
        guard
            await waitFor({
                store.readerArticle?.blocks.contains { $0.text.contains("observatory records") } == true
            }),
            store.readerArticle?.blocks.contains(where: { $0.text.contains("Unrelated navigation") }) == false
        else { finish(error: "The address bar’s Reader button did not open the article"); return }
        guard await waitFor({ page.nativeView.window == nil && NSApp.keyWindow === self.window }) else {
            finish(error: "Reader did not replace the native page in the active window"); return
        }
        let bounds = content.convert(content.bounds, to: nil)
        let readerWidth = bounds.maxX - readerLeading
        let rightInset = ReaderView.columnInset(in: readerWidth)
        let exit = NSPoint(x: bounds.maxX - rightInset - 13, y: bounds.maxY - ReaderView.toolbarHeight / 2)
        click(exit)
        guard await waitFor({ store.readerArticle == nil }) else {
            let target = content.superview?.hitTest(exit).map { String(describing: type(of: $0)) } ?? "no hit"
            finish(error: "Clicking Exit Reader did not restore the page at \(exit) (\(target), bounds \(bounds))")
            return
        }
        window.ignoresMouseEvents = true
        store.setSidebarPosition(.right)
        guard
            await waitFor({
                let pane = page.nativeView.convert(page.nativeView.bounds, to: nil)
                return page.nativeView.window === self.window && pane.minX < 1 && abs(pane.width - readerWidth) < 1
            })
        else { finish(error: "Reader fixture could not move the sidebar to the right"); return }
        let rightPane = page.nativeView.convert(page.nativeView.bounds, to: nil)
        store.toggleReader()
        guard await waitFor({ page.nativeView.window == nil }), let topRegion = topHoverRegion(content) else {
            finish(error: "Reader fixture could not find the right-sidebar window controls"); return
        }
        let top = window.convertToScreen(topRegion.convert(topRegion.bounds, to: nil))
        topRegion.sample(at: NSPoint(x: top.midX, y: top.maxY - 2))
        guard await waitFor({ self.window.standardWindowButton(.closeButton)?.isHiddenOrHasHiddenAncestor == false })
        else {
            finish(error: "The native traffic lights did not appear alongside Reader"); return
        }
        window.ignoresMouseEvents = false
        let rightExit = NSPoint(
            x: rightPane.maxX - ReaderView.columnInset(in: rightPane.width) - 13,
            y: rightPane.maxY - ReaderView.toolbarHeight / 2)
        click(rightExit)
        guard await waitFor({ store.readerArticle == nil }) else {
            let target = content.superview?.hitTest(rightExit).map { String(describing: type(of: $0)) } ?? "no hit"
            finish(error: "Right-sidebar Reader exit did not respond at \(rightExit) (\(target), pane \(rightPane))")
            return
        }
        window.ignoresMouseEvents = true
        let rightControls = window.standardWindowButton(.zoomButton)?.superview
        store.setSidebarPosition(.left)
        checks.append("reader-mode")

        guard let minimize = window.standardWindowButton(.miniaturizeButton),
            let zoom = window.standardWindowButton(.zoomButton),
            await waitFor({
                zoom.superview !== rightControls && !minimize.isHiddenOrHasHiddenAncestor
                    && !zoom.isHiddenOrHasHiddenAncestor
            })
        else { finish(error: "The standalone window buttons did not return to the sidebar"); return }
        minimize.performClick(nil)
        guard await waitFor({ self.window.isMiniaturized }) else {
            finish(error: "The standalone minimize button did not minimize the window"); return
        }
        window.deminiaturize(nil)
        activateTestWindow()
        zoom.performClick(nil)
        guard
            await waitFor({
                self.window.styleMask.contains(.fullScreen) && content.layer?.cornerRadius == 0
            })
        else {
            finish(error: "The standalone green button did not enter full screen"); return
        }
        window.toggleFullScreen(nil)
        guard
            await waitFor({
                !self.window.styleMask.contains(.fullScreen) && content.layer?.cornerRadius == BrowserShape.cornerRadius
            })
        else {
            finish(error: "The borderless window did not exit full screen"); return
        }
        activateTestWindow()

        guard let controller = window.windowController as? AvenWindowController else {
            finish(error: "Missing native browser window controller"); return
        }
        controller.openRegularWindow(tabID: tab.id)
        guard await waitFor({ page.nativeView.window != nil && page.nativeView.window !== self.window }),
            let mirroredWindow = page.nativeView.window, window.isVisible, store.pages[tab.id] === page
        else { finish(error: "The live tab did not move to the second window"); return }
        window.makeKeyAndOrderFront(nil)
        guard await waitFor({ page.nativeView.window === self.window }) else {
            finish(error: "The original window could not reclaim the live tab"); return
        }
        mirroredWindow.performClose(nil)
        guard await waitFor({ !mirroredWindow.isVisible }),
            await sendShortcut(ShortcutBinding("n"), keyCode: 45),
            await waitFor({
                NSApp.keyWindow !== self.window && NSApp.keyWindow?.windowController is AvenWindowController
            }),
            let newWindow = NSApp.keyWindow, let newBrowser = newWindow.windowController as? AvenWindowController,
            newBrowser.store.commandBarPresented, newBrowser.store.selectedTab == nil,
            await sendShortcut(ShortcutBinding("w"), keyCode: 13, in: newWindow),
            await waitFor({ !newWindow.isVisible }), store.pages[tab.id] === page
        else { finish(error: "A new window did not show the command bar or close cleanly with Command-W"); return }
        checks.append("mirrored-windows")

        guard let snapshot = page.navigationHistory, let urls = snapshot["urls"] as? [String],
            let index = snapshot["selectedIndex"] as? Int,
            urls == [start.absoluteString, article.absoluteString, end.absoluteString],
            index == 1
        else { finish(error: "Chromium did not expose the expected navigation history"); return }
        let profile = store.space.profileID.uuidString
        let restored: AVPage? = await withCheckedContinuation { continuation in
            engine.createPage(UUID().uuidString, profile: profile) { page, _ in continuation.resume(returning: page) }
        }
        guard let restored else { finish(error: "Could not create a restored page"); return }
        first = restored
        guard restored.restoreNavigation(urls, selectedIndex: index),
            await waitFor({
                restored.title == "Aven Reader Fixture" && restored.canGoBack && restored.canGoForward
                    && !restored.loading
            })
        else { finish(error: "Chromium did not restore the middle history entry"); return }
        restored.goForward()
        guard await waitFor({ restored.url == end && !restored.loading }) else {
            finish(error: "Forward did not work after Chromium session restore"); return
        }
        checks.append("navigation-restore")

        func settings(_ id: String, _ changes: [String: Any] = [:]) async -> [String: Any]? {
            await withCheckedContinuation { continuation in
                engine.profileSettings(id, changes: changes) { snapshot, _ in continuation.resume(returning: snapshot) }
            }
        }
        let original = await settings(profile)
        let updated = await settings(profile, ["offerToSavePasswords": false, "fillAddresses": false])
        let separate = await settings(UUID().uuidString)
        guard original?["automaticSignIn"] as? Bool == false,
            original?["offerToSavePasswords"] as? Bool == true,
            updated?["offerToSavePasswords"] as? Bool == false, updated?["fillAddresses"] as? Bool == false,
            separate?["offerToSavePasswords"] as? Bool == true
        else { finish(error: "Autofill preferences did not stay isolated by profile"); return }
        checks.append("native-autofill-settings")
        guard await sendShortcut(ShortcutBinding("w"), keyCode: 13),
            await waitFor({ !self.window.isVisible }), store.tab(tab.id) == nil
        else { finish(error: "Command-W did not close the window after its last tab"); return }
        finish(error: nil)
    }

    private func checkRapidResize(_ page: AVPage) async -> Bool {
        let native = page.nativeView
        func matchesViewport(_ size: NSSize) -> Bool {
            guard native.window === window, native.bounds.size == size else { return false }
            return page.title == "viewport:\(Int(size.width.rounded(.up)))x\(Int(size.height.rounded(.up)))"
        }
        let original = window.frame
        let wide = NSSize(width: 1080, height: 740)
        let minimum = AvenView.minimumWindowSize
        // Keep the window manager from overriding the fixture's dimensions.
        window.orderOut(nil)
        defer {
            window.setFrame(original, display: false)
            window.orderFront(nil)
        }
        func resize(_ size: NSSize) {
            window.setContentSize(size)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        resize(wide)
        guard
            await waitFor({
                window.frame.size == wide && native.bounds.width > wide.width / 2 && matchesViewport(native.bounds.size)
            })
        else {
            finish(error: "Resize fixture reported \(page.title) in a \(native.bounds.size) view")
            return false
        }
        let wideViewport = native.bounds.size
        resize(minimum)
        guard await waitFor({ native.bounds.width < wideViewport.width && matchesViewport(native.bounds.size) })
        else {
            finish(error: "Chromium reported \(page.title) in a \(native.bounds.size) native view after shrinking")
            return false
        }
        for index in 0..<24 {
            let width = index.isMultiple(of: 2) ? wide.width - CGFloat(index) : minimum.width + CGFloat(index)
            resize(NSSize(width: width, height: minimum.height + CGFloat(index)))
            try? await Task.sleep(for: .milliseconds(8))
        }
        resize(wide)
        guard await waitFor({ matchesViewport(wideViewport) }) else {
            finish(error: "Chromium stayed at \(page.title) after the window returned to \(wideViewport)")
            return false
        }
        checks.append("rapid-window-resize")
        return true
    }

    private func startRendererChecks() {
        shortcutStore.createNetworkPage(
            UUID().uuidString, profile: shortcutStore.space.profileID, space: shortcutStore.space.id
        ) { [self] page, error in
            MainActor.assumeIsolated {
                guard let page else { finish(error: error ?? "Page creation failed"); return }
                first = page
                let host = NSHostingView(
                    rootView: PageHost(page: page).frame(maxWidth: .infinity, maxHeight: .infinity))
                host.frame = NSRect(x: 260, y: 8, width: 800, height: 600)
                window.contentView!.addSubview(host)
                self.host = host
                page.setVisible(true)
                Task {
                    guard await checkInitialTransparency() else { return }
                    page.load(fixture.appendingPathComponent("start"))
                    poll()
                }
            }
        }
    }

    private func checkPrivateBrowsing() async -> Bool {
        func fail(_ message: String) -> Bool { finish(error: message); return false }
        func address(_ path: String) -> String { fixture.appendingPathComponent(path).absoluteString }
        func privateBrowser() -> AvenWindowController? {
            NSApp.windows.compactMap { $0.windowController as? AvenWindowController }
                .first { $0.store.isPrivate && $0.window?.isVisible == true }
        }
        func openPrivate() async -> AvenWindowController? {
            guard await sendShortcut(ShortcutBinding("N"), keyCode: 45),
                await waitFor({ privateBrowser()?.window?.isKeyWindow == true })
            else { return nil }
            return privateBrowser()
        }
        shortcutStore.navigate(address("private-regular"))
        guard
            await waitFor({
                shortcutStore.selectedPage?.title == "empty-empty"
                    && shortcutStore.selectedPage?.loading == false
            }), let regularID = shortcutStore.selectedTab?.id
        else { return fail("The regular privacy fixture did not load") }
        shortcutStore.selectedPage?.load(fixture.appendingPathComponent("private-read"))
        guard
            await waitFor({
                shortcutStore.selectedPage?.title == "regular-regular"
                    && shortcutStore.selectedPage?.loading == false
            })
        else { return fail("The regular privacy fixture could not store cookies and local storage") }
        guard await waitFor({ shortcutStore.selectedPage?.extensionActions.isEmpty == false }),
            let regularExtension = shortcutStore.selectedPage?.extensionActions.first?["id"] as? String
        else { return fail("The extension fixture did not load in the regular profile") }
        let saved = try? Data(contentsOf: shortcutStore.workspaceURL)
        guard let privateBrowser = await openPrivate(), let privateWindow = privateBrowser.window,
            privateWindow.title == "Aven — Private Browsing", privateWindow.titleVisibility == .hidden,
            privateWindow.styleMask == window.styleMask, !privateWindow.styleMask.contains(.titled),
            privateWindow.toolbar == nil,
            privateWindow.appearance?.name == .darkAqua,
            privateBrowser.store.space.tabs.isEmpty, !engine.remoteDebuggingAllowed
        else { return fail("Command-Shift-N did not open a distinct private window") }
        privateWindow.setContentSize(AvenView.minimumWindowSize)
        let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        guard
            await waitFor({
                buttonTypes.allSatisfy {
                    guard let button = privateWindow.standardWindowButton($0) else { return false }
                    return button.superview is WindowControlsView && !button.isHiddenOrHasHiddenAncestor
                }
            })
        else { return fail("Private Browsing did not render the regular sidebar window controls") }
        privateBrowser.store.navigate(address("private-write"))
        guard
            await waitFor({
                privateBrowser.store.selectedPage?.title == "empty-empty"
                    && privateBrowser.store.selectedPage?.loading == false
            })
        else { return fail("Private browsing saw data from the regular profile") }
        guard
            await waitFor({
                guard let view = privateBrowser.store.selectedPage?.nativeView else { return false }
                return view.window === privateWindow && !view.bounds.isEmpty && !view.isHiddenOrHasHiddenAncestor
            })
        else { return fail("The private page did not render in the regular browser layout") }
        privateBrowser.store.navigate(address("private-read"))
        guard
            await waitFor({
                privateBrowser.store.selectedPage?.title == "private-private"
                    && privateBrowser.store.space.tabs.count == 2
            })
        else { return fail("Private tabs did not share their temporary session") }
        guard let privatePage = privateBrowser.store.selectedPage, privatePage.extensionActions.isEmpty else {
            return fail("A regular-only extension appeared in a private window")
        }
        let extensionDenied = await withCheckedContinuation { continuation in
            privatePage.performExtensionAction(regularExtension) { popup, failure in
                continuation.resume(returning: popup == nil && failure != nil)
            }
        }
        guard extensionDenied else { return fail("Private browsing invoked a regular-only extension") }
        guard let saved, (try? Data(contentsOf: shortcutStore.workspaceURL)) == saved else {
            return fail("Private browsing modified the regular workspace file")
        }
        privateWindow.performClose(nil)
        guard await waitFor({ !privateWindow.isVisible }) else { return fail("The private window did not close") }
        try? await Task.sleep(for: .milliseconds(600))
        guard let reopened = await openPrivate(), let reopenedWindow = reopened.window else {
            return fail("A fresh private session did not open after closing the first one")
        }
        reopened.store.navigate(address("private-read"))
        guard await waitFor({ reopened.store.selectedPage?.title == "empty-empty" }) else {
            return fail("Private cookies or local storage survived window close")
        }
        reopenedWindow.performClose(nil)
        guard await waitFor({ !reopenedWindow.isVisible }) else {
            return fail("The fresh private window did not close")
        }
        shortcutStore.selectedPage?.load(fixture.appendingPathComponent("private-read"))
        guard await waitFor({ shortcutStore.selectedPage?.title == "regular-regular" }) else {
            return fail("Closing the private session changed regular site storage")
        }
        shortcutStore.closeTab(regularID)
        activateTestWindow()
        checks.append("private-browsing-isolation")
        checks.append("private-extension-consent")
        return true
    }

    private func poll() {
        guard Date() < deadline else {
            let page = profileStore?.selectedPage ?? first
            let native = page?.nativeView
            finish(
                error:
                    "Timeout at step \(step): \(page?.title ?? "no page"), bounds \(String(describing: native?.bounds)), hidden \(String(describing: native?.isHiddenOrHasHiddenAncestor)), window \(String(describing: native?.window)), parent \(String(describing: native?.superview))"
            )
            return
        }
        if let failure = first?.failure ?? second?.failure ?? profileStore?.error
            ?? profileStore?.selectedPage?.failure,
            (step != 5 && step != 51) || !failure.contains("ERR_CERT_")
        {
            finish(error: failure); return
        }
        switch step {
        case 0
        where first?.title == "script-ready" && first?.loading == false && first?.loadingProgress == 0
            && first?.favicon != nil:
            guard first?.connectionSecurity != .secure, first?.hasCertificate == false else {
                finish(error: "An HTTP connection was reported secure"); return
            }
            first?.perform(.showCertificate)
            guard window.attachedSheet == nil else {
                finish(error: "An HTTP page displayed an unrelated certificate"); return
            }
            checks += ["native-load-progress", "native-connection-security"]
            guard let native = first?.nativeView, native.window === window,
                native.bounds.width >= 600, native.bounds.height >= 400,
                !native.isHiddenOrHasHiddenAncestor, window.isVisible
            else {
                finish(error: "SwiftUI page host has missing or incorrect bounds"); return
            }
            guard
                NSApp.mainMenu?.items.filter({ !$0.isHidden }).map(\.title) == [
                    "Aven", "File", "Edit", "View", "Spaces", "Tabs", "Archive", "Extensions", "Window", "Help",
                ]
            else {
                finish(error: "Aven's application menu structure is incomplete or an upstream menu surfaced"); return
            }
            for (type, x) in zip(
                [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton], [18.0, 41.0, 64.0])
            {
                guard let button = window.standardWindowButton(type), !button.isHidden else {
                    finish(error: "Native window button is missing"); return
                }
                let bounds = button.convert(button.bounds, to: nil)
                guard abs(bounds.midX - x) <= 0.5, abs(window.frame.height - bounds.midY - 26) <= 0.5 else {
                    finish(error: "Native window buttons lost header alignment after resize"); return
                }
            }
            checks.append("native-header-alignment")
            guard checkShortcutMenus() else { return }
            checks += [
                "renderer-javascript", "native-view-host", "swiftui-host-layout", "native-window-visible",
                "native-menu-surface", "favicon",
            ]
            step = 1; first?.load(fixture.appendingPathComponent("next"))
        case 1 where first?.title == "next-one" && first?.loading == false:
            checks.append("same-profile-cookies")
            guard first?.canGoBack == true else { finish(error: "Navigation history is missing"); return }
            step = 2; first?.goBack()
        case 2 where first?.title == "script-ready" && first?.loading == false:
            checks.append("navigation"); step = 3
            guard let profile = shortcutStore.createProfile("Renderer isolation fixture") else {
                finish(error: "Could not register the renderer isolation profile"); return
            }
            shortcutStore.createNetworkPage(
                UUID().uuidString, profile: profile, space: shortcutStore.space.id
            ) { [self] page, error in
                MainActor.assumeIsolated {
                    guard let page else { finish(error: error ?? "Second profile failed"); return }
                    second = page; page.load(fixture.appendingPathComponent("next")); step = 4
                }
            }
        case 4 where second?.title == "next-empty" && second?.loading == false:
            checks.append("profile-isolation"); step = 5; first?.load(badTLS)
        case 5 where first?.failure?.contains("ERR_CERT_") == true && first?.loading == false:
            guard first?.connectionSecurity != .secure else {
                finish(error: "Invalid TLS connection was reported secure"); return
            }
            checks.append("certificate-errors")
            step = 51
            Task {
                guard let page = first, await checkCertificate(page: page) else { return }
                host?.removeFromSuperview(); host = nil
                if let first { engine.closePage(first.identifier) }
                if let second { engine.closePage(second.identifier) }
                first = nil; second = nil
                let store = shortcutStore
                profileStore = store
                store.navigate(fixture.appendingPathComponent("next").absoluteString)
                step = 6
            }
        case 6 where profileStore?.selectedPage?.title == "next-one" && profileStore?.selectedPage?.loading == false:
            if let store = profileStore { store.addProfile(name: "Isolated", assigningTo: store.space.id) }
            step = 7
        case 7 where profileStore?.selectedPage?.title == "next-empty" && profileStore?.selectedPage?.loading == false:
            if let store = profileStore {
                store.assignProfile(UUID(uuidString: firstProfile)!, toSpace: store.space.id)
            }
            step = 8
        case 8 where profileStore?.selectedPage?.title == "next-one" && profileStore?.selectedPage?.loading == false:
            checks.append("space-profile-reassignment")
            guard let store = profileStore, let selected = store.selectedTab else {
                finish(error: "Missing profile tab"); return
            }
            store.toggleMute(selected.id)
            guard store.selectedPage?.audioMuted == true else {
                finish(error: "Chromium did not mute the page"); return
            }
            store.toggleMute(selected.id)
            guard store.selectedPage?.audioMuted == false else {
                finish(error: "Chromium did not unmute the page"); return
            }
            checks.append("page-audio-muting")
            store.openInSplit(selected.id)
            window.setContentSize(NSSize(width: 1180, height: 780))
            step = 9
        case 9 where profileStore?.visibleTabIDs.count == 2:
            guard let store = profileStore else { break }
            activateTestWindow()
            guard NSApp.isActive, window.isKeyWindow else { break }
            let pages = store.visibleTabIDs.compactMap { store.pages[$0] }
            if pages.count == 2
                && pages.allSatisfy({
                    $0.title == "next-one" && !$0.loading
                        && $0.nativeView.window === window && $0.nativeView.bounds.width > 200
                        && $0.nativeView.bounds.height > 200 && !$0.nativeView.isHiddenOrHasHiddenAncestor
                })
            {
                checks.append("split-view-hosts")
                pages[1].focus(); step = 10
            }
        case 10 where profileStore?.space.selectedTabID == profileStore?.space.splitTabIDs?.last:
            guard let store = profileStore else { break }
            checks.append("split-page-focus")
            store.performCommand(.addSplit)
            guard store.commandBarAddsSplit, store.visibleTabIDs.count == 2 else {
                finish(error: "Add Split did not present the command bar"); return
            }
            store.navigate(fixture.appendingPathComponent("next").absoluteString, addingSplit: true)
            guard let focus = store.selectedTab?.id, store.visibleTabIDs.count == 3 else {
                finish(error: "Command bar navigation did not create a third tile"); return
            }
            store.applySplit(store.visibleTabIDs, layout: .leadingColumn, focus: focus)
            step = 110
        case 110:
            guard let store = profileStore else { break }
            let pages = store.visibleTabIDs.compactMap { store.pages[$0] }
            guard pages.count == 3, pages.allSatisfy({ $0.nativeView.window === window && !$0.loading }),
                pages[0].nativeView.bounds.height > 1.8 * pages[1].nativeView.bounds.height,
                pages[1].nativeView.bounds.height > 200,
                abs(pages[1].nativeView.bounds.height - pages[2].nativeView.bounds.height) < 1
            else { break }
            checks.append("split-three-native-tiles")
            store.performCommand(.addSplit)
            store.navigate(fixture.appendingPathComponent("next").absoluteString, addingSplit: true)
            step = 111
        case 111:
            guard let store = profileStore else { break }
            let pages = store.visibleTabIDs.compactMap { store.pages[$0] }
            guard pages.count == 4,
                pages.allSatisfy({
                    $0.nativeView.window === window && !$0.loading && !$0.nativeView.isHiddenOrHasHiddenAncestor
                        && $0.nativeView.bounds.width > 200 && $0.nativeView.bounds.height > 200
                        && abs($0.nativeView.bounds.height - pages[0].nativeView.bounds.height) < 1
                        && abs($0.nativeView.bounds.width - pages[0].nativeView.bounds.width) < 1
                })
            else { break }
            guard !store.canAddSplit else { finish(error: "Four tiles did not reach the split limit"); return }
            checks.append("split-four-native-tiles")
            Task {
                guard await checkSplitGripDrag(store), await checkSidebarSplitDrops(store) else { return }
                while store.space.splitTabIDs != nil { store.closeSplit() }
                store.selectedPage?.load(fixture.appendingPathComponent("download"))
                step = 11
                poll()
            }
            return
        case 11 where profileStore?.downloads.active.first?.received ?? 0 > 0:
            guard let store = profileStore, let item = store.downloads.active.first, item.total > 0 else { break }
            downloadID = item.id
            checks.append("download-progress")
            store.downloadAction("pause", item: item); step = 12
        case 12 where profileStore?.downloads.active.first?.paused == true:
            guard let store = profileStore, let item = store.downloads.active.first else { break }
            store.downloadAction("resume", item: item); step = 13
        case 13 where profileStore?.downloads.items.first(where: { $0.id == downloadID })?.state == .complete:
            guard let store = profileStore, let item = store.downloads.items.first(where: { $0.id == downloadID })
            else { break }
            guard item.received == 2 * 1024 * 1024, !item.blocked, FileManager.default.fileExists(atPath: item.path)
            else { finish(error: "Downloaded file did not complete safely"); return }
            checks += ["download-pause-resume", "download-completion"]
            store.downloads.filter.query = "aven download fixture"
            step = 14
        case 14 where profileStore?.downloads.items.contains(where: { $0.id == downloadID }) == true:
            guard let store = profileStore, let item = store.downloads.items.first(where: { $0.id == downloadID })
            else { break }
            checks.append("download-index-search")
            let renamed = URL(fileURLWithPath: item.path).deletingLastPathComponent().appendingPathComponent(
                "renamed-fixture.txt")
            do { try FileManager.default.moveItem(at: URL(fileURLWithPath: item.path), to: renamed) } catch {
                finish(error: "Could not rename download fixture: \(error)"); return
            }
            renamedDownload = renamed
            store.downloads.filter.query = "renamed"
            step = 15
        case 15 where profileStore?.downloads.items.first(where: { $0.id == downloadID })?.name == "renamed-fixture.txt":
            guard let store = profileStore, let renamedDownload else { break }
            do { try FileManager.default.removeItem(at: renamedDownload) } catch {
                finish(error: "Could not remove download fixture: \(error)"); return
            }
            step = 16
        case 16 where profileStore?.downloads.items.contains(where: { $0.id == downloadID }) == false:
            checks.append("download-file-sync")
            deadline = Date().addingTimeInterval(60)
            profileStore?.selectedPage?.load(fixture.appendingPathComponent("protected-media")); step = 17
        case 17 where profileStore?.selectedPage?.title == "protected-media-ready":
            checks.append("protected-content-default")
            checks += Self.mediaChecks
            profileStore?.commandBarEditsCurrentTab = true
            profileStore?.navigate("chrome://version"); step = 18
        case 17 where profileStore?.selectedPage?.title.hasPrefix("protected-media-error:") == true:
            finish(error: profileStore?.selectedPage?.title ?? "Protected-media fixture failed"); return
        case 18
        where profileStore?.selectedPage?.url?.scheme == "chrome" && profileStore?.selectedPage?.url?.host == "version"
            && profileStore?.selectedPage?.loading == false && profileStore?.selectedPage?.title.isEmpty == false
            && profileStore?.selectedPage?.title != "protected-media-ready":
            checks.append("internal-page-navigation")
            profileStore?.navigate(
                resultURL.deletingLastPathComponent().appendingPathComponent("navigation.html").absoluteString);
            step = 19
        case 19
        where profileStore?.selectedPage?.title == "local-page-ready" && profileStore?.selectedPage?.loading == false:
            checks.append("local-file-navigation")
            profileStore?.navigate("view-source:" + fixture.appendingPathComponent("start").absoluteString); step = 20
        case 20
        where profileStore?.selectedPage?.url?.scheme == "view-source" && profileStore?.selectedPage?.loading == false
            && profileStore?.selectedPage?.title.isEmpty == false
            && profileStore?.selectedPage?.title != "local-page-ready":
            checks.append("source-navigation")
            profileStore?.navigate("chrome://settings/content/siteDetails?site=" + fixture.absoluteString); step = 21
        case 21
        where profileStore?.selectedPage?.url?.host == "settings" && profileStore?.selectedPage?.loading == false
            && profileStore?.selectedPage?.title.isEmpty == false:
            checks.append("site-settings-navigation")
            profileStore?.navigate("chrome://extensions"); step = 22
        case 22
        where profileStore?.selectedPage?.url?.host == "extensions" && profileStore?.selectedPage?.loading == false
            && profileStore?.selectedPage?.title.isEmpty == false:
            checks.append("extension-manager-navigation")
            profileStore?.navigate(fixture.appendingPathComponent("next").absoluteString); step = 23
        case 23
        where profileStore?.selectedPage?.title.hasPrefix("next-") == true
            && profileStore?.selectedPage?.loading == false:
            Task { await checkSidebarLayout() }; return
        default: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in poll() }
    }

    private func topHoverRegion(_ view: NSView) -> WindowHoverRegion.HoverView? {
        if let hover = view as? WindowHoverRegion.HoverView, case .topPanel = hover.region { return hover }
        return view.subviews.lazy.compactMap(topHoverRegion).first
    }

    private func checkSidebarLayout() async {
        guard let store = profileStore, let page = store.selectedPage, let root = window.contentView else {
            finish(error: "Sidebar layout fixture is missing its page"); return
        }
        // The loopback fixture enables Developer Mode, whose toolbar reserves viewport height.
        let restoreDeveloperMode = store.developerMode
        if restoreDeveloperMode { store.performCommand(.developerMode) }
        func bounds() -> NSRect { page.nativeView.convert(page.nativeView.bounds, to: root) }
        let controls = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap {
            window.standardWindowButton($0)
        }
        func checkControls(visible: Bool, centerFromTop: CGFloat = 26) async -> Bool {
            guard
                await waitFor({
                    guard controls.count == 3,
                        controls.allSatisfy({ $0.isHiddenOrHasHiddenAncestor != visible })
                    else { return false }
                    return !visible
                        || controls.allSatisfy({ button in
                            let rect = button.convert(button.bounds, to: root)
                            let top = root.isFlipped ? rect.midY - root.bounds.minY : root.bounds.maxY - rect.midY
                            return button.superview is WindowControlsView && button.window === window
                                && rect.midX >= root.bounds.minX && rect.midX < root.bounds.minX + 77
                                && abs(top - centerFromTop) < 1
                        })
                })
            else {
                finish(
                    error:
                        "Native controls: expected visible=\(visible), side=\(store.sidebarPosition.rawValue), pinned=\(store.sidebarVisible), revealed=\(store.sidebarRevealed), library=\(String(describing: store.librarySection)), hidden=\(controls.map(\.isHiddenOrHasHiddenAncestor))"
                ); return false
            }
            return true
        }
        store.toggleSidebar()
        // A fractional inset during collapse is still moving. Compare hover against the final viewport.
        guard await waitFor({ bounds().equalTo(root.bounds) }) else {
            finish(error: "Collapsed sidebar did not leave an edge-to-edge page"); return
        }
        let full = root.bounds
        guard await checkControls(visible: false) else { return }
        for position in [SidebarPosition.left, .right] {
            store.setSidebarPosition(position)
            try? await Task.sleep(for: .milliseconds(150))
            guard await checkControls(visible: false) else { return }
            let point = NSPoint(x: position == .left ? full.minX + 40 : full.maxX - 40, y: full.midY)
            let target = root.convert(point, to: root.superview)
            guard root.hitTest(target)?.isDescendant(of: page.nativeView) == true else {
                finish(error: "Collapsed sidebar blocked the page at \(position.rawValue)"); return
            }
            if position == .right {
                guard let region = topHoverRegion(root), abs(region.bounds.width - full.width) < 1 else {
                    finish(error: "Top strip did not fill the web area with its sidebar hidden"); return
                }
            }
            store.setSidebarRevealed(true)
            try? await Task.sleep(for: .milliseconds(150))
            guard store.sidebarRevealed, bounds().equalTo(full), page.nativeView.window === window else {
                finish(
                    error:
                        "Hover sidebar at \(position.rawValue): revealed=\(store.sidebarRevealed), pageBounds=\(bounds()), expected=\(full), attached=\(page.nativeView.window === window), window=\(window.frame)"
                ); return
            }
            guard await checkControls(visible: position == .left) else { return }
            if position == .right {
                guard
                    await waitFor({
                        guard let region = topHoverRegion(root) else { return false }
                        return abs(region.bounds.width - (full.width - 326)) < 1
                    })
                else {
                    finish(error: "Top strip overlapped the revealed right sidebar"); return
                }
            }
            guard let hit = root.hitTest(target), !hit.isDescendant(of: page.nativeView) else {
                finish(error: "Hover sidebar did not intercept page clicks at \(position.rawValue)"); return
            }
            store.setSidebarRevealed(false)
        }
        store.toggleSidebar()
        guard
            await waitFor({
                abs(bounds().width - (full.width - 326)) < 1 && abs(bounds().minX - full.minX) < 1
            })
        else {
            finish(error: "Pinned right sidebar did not reserve its own space"); return
        }
        guard await checkControls(visible: false) else { return }
        guard let topRegion = topHoverRegion(root) else {
            finish(error: "Right sidebar has no top-edge window-controls region"); return
        }
        let topFrame = window.convertToScreen(topRegion.convert(topRegion.bounds, to: nil))
        let beforeTopReveal = bounds()
        guard abs(topFrame.width - beforeTopReveal.width) < 1, abs(topFrame.height - 32) < 1 else {
            finish(error: "Top strip does not fit the compact web-area header: \(topFrame)"); return
        }
        topRegion.sample(at: NSPoint(x: topFrame.minX + 120, y: topFrame.maxY - 2))
        guard await checkControls(visible: true, centerFromTop: 16) else { return }
        let afterTopReveal = bounds()
        guard abs(afterTopReveal.minX - beforeTopReveal.minX) < 1,
            abs(afterTopReveal.minY - beforeTopReveal.minY) < 1,
            abs(afterTopReveal.width - beforeTopReveal.width) < 1,
            abs(afterTopReveal.height - beforeTopReveal.height) < 1
        else {
            finish(error: "Top window controls changed the web viewport: \(beforeTopReveal) → \(afterTopReveal)");
            return
        }
        topRegion.sample(at: NSPoint(x: topFrame.minX + 20, y: topFrame.midY))
        guard await checkControls(visible: true, centerFromTop: 16) else { return }
        topRegion.sample(at: NSPoint(x: topFrame.midX, y: topFrame.minY - 20))
        guard await checkControls(visible: false) else { return }
        let pagePoint = window.convertPoint(fromScreen: NSPoint(x: topFrame.minX + 180, y: topFrame.midY))
        guard root.hitTest(root.convert(pagePoint, from: nil))?.isDescendant(of: page.nativeView) == true else {
            finish(error: "Hidden top strip blocked the web page"); return
        }
        let previewFile = resultURL.deletingLastPathComponent().appendingPathComponent("library-preview.txt")
        let imageFile = resultURL.deletingLastPathComponent().appendingPathComponent("library-preview.png")
        do {
            try Data("Aven file preview fixture".utf8).write(to: previewFile)
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0)!
            for x in 0..<2 { for y in 0..<2 { bitmap.setColor(.systemBlue, atX: x, y: y) } }
            try bitmap.representation(using: .png, properties: [:])!.write(to: imageFile)
        } catch { finish(error: "Could not create library preview fixtures: \(error)"); return }
        store.downloads.filter = DownloadFilter()
        let records = [previewFile, imageFile].map {
            DownloadRecord(
                id: store.space.profileID.uuidString + ":" + UUID().uuidString, profile: store.space.profileID,
                name: $0.lastPathComponent, path: $0.path, source: "https://example.test/preview",
                mime: $0 == imageFile ? "image/png" : "text/plain", state: .complete, started: Date())
        }
        records.forEach { store.downloads.receive($0) }
        func preview(_ view: NSView) -> NSView? {
            if view.identifier?.rawValue == "AvenFilePreview" {
                return view.window === window && view.bounds.width > 100 && view.bounds.height > 100 ? view : nil
            }
            return view.subviews.lazy.compactMap(preview).first
        }
        func downloadFrame(_ view: NSView, id: String) -> NSRect? {
            if let target = view as? DownloadDragTarget.Target, target.target?.row.id == id,
                target.target?.compact == false, target.window === window, !target.isHiddenOrHasHiddenAncestor
            {
                // SwiftUI can initially report the entire scroll viewport as the row's visible rect.
                let rect = target.bounds.intersection(target.visibleRect)
                guard !rect.isEmpty, rect.height <= 55 else { return nil }
                return target.convert(rect, to: nil)
            }
            return view.subviews.lazy.compactMap { downloadFrame($0, id: id) }.first
        }
        var leftPreviewBounds = [LibrarySection: NSRect]()
        for position in [SidebarPosition.left, .right] {
            store.setSidebarPosition(position)
            for section in [LibrarySection.downloads, .media, .spaces] {
                store.librarySection = section
                try? await Task.sleep(for: .milliseconds(350))
                guard await checkControls(visible: true), page.nativeView.window === window,
                    topHoverRegion(root) == nil, page.nativeView.isHiddenOrHasHiddenAncestor == (section == .spaces)
                else {
                    finish(error: "Unexpected page visibility or controls in \(section.rawValue)")
                    return
                }
                let webArea = bounds()
                if section.sharesPage {
                    let center = NSPoint(x: webArea.midX, y: webArea.midY)
                    guard webArea.minX > full.minX, abs(webArea.maxX - full.maxX) < 1,
                        root.hitTest(center)?.isDescendant(of: page.nativeView) == true
                    else {
                        finish(error: "Library did not leave the page interactive on the right")
                        return
                    }
                }
                if section == .downloads {
                    let record = records[0]
                    guard await waitFor({ store.downloads.items.contains(where: { $0.id == record.id }) }) else {
                        finish(error: "Library preview fixture was not indexed"); return
                    }
                    guard let row = store.downloads.items.first(where: { $0.id == record.id }) else {
                        finish(error: "Downloads row disappeared")
                        return
                    }
                    var lastFrame: NSRect?
                    guard
                        await waitFor({
                            root.layoutSubtreeIfNeeded()
                            let current = downloadFrame(root, id: row.id)
                            defer { lastFrame = current }
                            return current != nil && current == lastFrame
                        }), let frame = lastFrame
                    else {
                        finish(error: "Downloads row did not settle in the visible drawer"); return
                    }
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        guard
                            let event = NSEvent.mouseEvent(
                                with: type, location: NSPoint(x: frame.midX, y: frame.midY), modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                        else {
                            finish(error: "Could not create a download click")
                            return
                        }
                        // The drag target's hit test needs the current AppKit mouse event.
                        NSApp.postEvent(event, atStart: false)
                    }
                    guard await waitFor({ store.downloads.selection?.id == row.id }) else {
                        finish(error: "Download click missed the row at \(frame) on the \(position.rawValue)"); return
                    }
                    guard store.mediaLibrary.preview == nil, preview(root) == nil else {
                        finish(error: "Selecting a download opened a preview")
                        return
                    }
                    guard await sendShortcut(ShortcutBinding(" ", modifiers: 0), keyCode: 49),
                        await waitFor({ preview(root) != nil }), let filePreview = preview(root)
                    else {
                        finish(error: "Downloads Quick View is missing")
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(350))
                    let rect = filePreview.convert(filePreview.bounds, to: root)
                    guard rect.minX < root.bounds.midX, rect.maxX > root.bounds.midX else {
                        finish(error: "Download preview did not open over the window")
                        return
                    }
                    if position == .left {
                        leftPreviewBounds[section] = rect
                    } else if leftPreviewBounds[section] != rect {
                        finish(error: "Library preview layout changed with the sidebar preference"); return
                    }
                    guard store.dismissActiveFeature(), store.librarySection == .downloads,
                        store.downloads.selection?.id == row.id, await waitFor({ preview(root) == nil })
                    else {
                        finish(error: "Closing Quick View did not return to the selected download")
                        return
                    }
                } else if preview(root) != nil {
                    finish(error: "Downloads preview remained visible after switching sections"); return
                }
            }
            store.librarySection = nil
            try? await Task.sleep(for: .milliseconds(350))
            guard await checkControls(visible: position == .left), !page.nativeView.isHiddenOrHasHiddenAncestor,
                store.selectedPage === page, preview(root) == nil
            else {
                finish(error: "Returning from the library did not restore the same web page"); return
            }
            let expectedX = position == .left ? full.minX + 326 : full.minX
            guard abs(bounds().minX - expectedX) < 1, abs(bounds().width - (full.width - 326)) < 1 else {
                finish(error: "Returning from the library did not restore the preferred sidebar side"); return
            }
        }
        checks.append("sidebar-auto-hide-layout")
        let frame = NSRect(x: 100, y: 100, width: 326, height: 600)
        guard WindowHoverRegion.HoverView.contains(NSPoint(x: 88, y: 300), frame: frame, region: .sidebar(.left)),
            !WindowHoverRegion.HoverView.contains(NSPoint(x: 70, y: 300), frame: frame, region: .sidebar(.left)),
            !WindowHoverRegion.HoverView.contains(NSPoint(x: 440, y: 300), frame: frame, region: .sidebar(.left)),
            WindowHoverRegion.HoverView.contains(NSPoint(x: 440, y: 300), frame: frame, region: .sidebar(.right)),
            !WindowHoverRegion.HoverView.contains(NSPoint(x: 88, y: 300), frame: frame, region: .sidebar(.right))
        else {
            finish(error: "Sidebar edge corridor extended into the page or failed outside the window"); return
        }
        checks += ["sidebar-library-layout", "sidebar-hover-corridor"]
        if restoreDeveloperMode { store.performCommand(.developerMode) }
        guard await checkWindowBackground(store) else { return }
        await checkPageCommands(store)
    }

    private func checkWindowBackground(_ store: AvenStore) async -> Bool {
        guard !window.isOpaque, window.backgroundColor.alphaComponent == 0, window.alphaValue == 1,
            let root = window.contentView
        else {
            finish(error: "Window background is opaque or changes page opacity"); return false
        }
        func hasBlur(_ view: NSView) -> Bool {
            if let effect = view as? NSVisualEffectView, effect.identifier?.rawValue == "AvenWindowBackground" {
                return effect.material == .sidebar && effect.blendingMode == .behindWindow && effect.state == .active
            }
            return view.subviews.contains(where: hasBlur)
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            guard await waitFor({ hasBlur(root) }) else {
                finish(error: "Native behind-window blur is missing"); return false
            }
            do {
                try store.setBackgroundOpacity(1)
                guard await waitFor({ !hasBlur(root) }) else {
                    finish(error: "Opaque appearance did not remove the blur"); return false
                }
                try store.setBackgroundOpacity(nil)
                guard await waitFor({ hasBlur(root) }) else {
                    finish(error: "Resetting appearance did not restore the blur"); return false
                }
            } catch { finish(error: "Could not change the background appearance: \(error)"); return false }
        }
        checks.append("window-translucency")
        return true
    }

    private func checkShortcutMenus() -> Bool {
        func flatten(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(flatten) ?? []) }
        }
        guard let menu = NSApp.mainMenu else { finish(error: "Missing shortcut menu"); return false }
        guard !flatten(menu).contains(where: { $0.identifier?.rawValue == BrowserCommand.newDocument.rawValue }) else {
            finish(error: "The removed New Document command is still in the menu"); return false
        }
        for command in BrowserCommand.allCases
        where command.isAvailableOnMac && !command.isContextualShortcut
            && !BrowserCommand.legacySpaceEditorCommands.contains(command)
        {
            guard let item = flatten(menu).first(where: { $0.identifier?.rawValue == command.rawValue }),
                item.keyEquivalent == (command.defaults.first?.key ?? ""),
                item.keyEquivalentModifierMask == (command.defaults.first?.flags ?? [])
            else {
                finish(error: "Shortcut menu does not match the catalog: \(command.rawValue)"); return false
            }
            if [.undo, .redo, .cut, .copy, .paste, .selectAll].contains(command), item.target != nil {
                finish(error: "Editing shortcut bypassed the native responder chain"); return false
            }
        }
        do {
            try shortcutStore.setShortcut(.newTab, binding: ShortcutBinding("t", [.command, .option]))
            guard let item = flatten(menu).first(where: { $0.identifier?.rawValue == BrowserCommand.newTab.rawValue }),
                item.keyEquivalentModifierMask == [.command, .option]
            else {
                finish(error: "Shortcut remapping did not update the menu immediately"); return false
            }
            try shortcutStore.setShortcut(.zoomIn, binding: nil)
            guard
                !flatten(menu).contains(where: {
                    $0.representedObject as? String == BrowserCommand.zoomIn.rawValue && !$0.keyEquivalent.isEmpty
                })
            else {
                finish(error: "Disabling a shortcut retained an old alias"); return false
            }
            shortcutStore.resetAllShortcuts()
        } catch { finish(error: "Shortcut remapping failed: \(error)"); return false }
        checks.append("shortcut-menu-bindings")
        return true
    }

    func waitFor(_ condition: () -> Bool, iterations: Int = 80) async -> Bool {
        for _ in 0..<iterations {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func checkPageCommands(_ store: AvenStore) async {
        guard let page = store.selectedPage else { finish(error: "Missing page command fixture"); return }
        guard await checkContentBlocking(page: page) else { return }
        page.load(fixture.appendingPathComponent("shortcuts"))
        guard await waitFor({ page.title.hasPrefix("shortcut-page-") && !page.loading }) else {
            finish(error: "Page command fixture did not load"); return
        }
        store.performCommand(.find); store.findQuery = "needle"
        guard await waitFor({ page.findMatchCount == 3 && (1...3).contains(page.findActiveMatch) }) else {
            finish(
                error:
                    "Find expected an active match of 3; received \(page.findActiveMatch) of \(page.findMatchCount), query=\(store.findQuery), presented=\(store.findPresented), URL=\(page.url?.absoluteString ?? "nil")"
            ); return
        }
        // Chromium starts from the current selection, which need not be the first match.
        let initialMatch = page.findActiveMatch
        store.performCommand(.findNext)
        guard await waitFor({ page.findActiveMatch == initialMatch % 3 + 1 }) else {
            finish(error: "Find Next did not advance"); return
        }
        store.performCommand(.findPrevious)
        guard await waitFor({ page.findActiveMatch == initialMatch }) else {
            finish(error: "Find Previous did not go back"); return
        }
        store.dismissFind()
        guard page.findMatchCount == 0 else { finish(error: "Find highlights were not cleared"); return }
        checks.append("find-in-page")
        let originalZoom = page.zoomFactor
        store.performCommand(.zoomIn)
        guard await waitFor({ page.zoomFactor > originalZoom }) else {
            finish(error: "Zoom In did not reach Chromium"); return
        }
        store.performCommand(.zoomOut)
        guard await waitFor({ abs(page.zoomFactor - originalZoom) < 0.001 }) else {
            finish(error: "Zoom Out did not restore scale"); return
        }
        store.performCommand(.zoomIn); store.performCommand(.resetZoom)
        guard await waitFor({ abs(page.zoomFactor - originalZoom) < 0.001 }) else {
            finish(error: "Actual Size did not reset zoom"); return
        }
        checks.append("page-zoom")
        let title = page.title
        store.performCommand(.forceReload)
        guard await waitFor({ page.title != title && page.title.hasPrefix("shortcut-page-") && !page.loading }) else {
            finish(error: "Force Reload did not request the fixture again"); return
        }
        checks.append("force-reload")
        await checkSettingsAndGlance()
    }

    private func checkDeveloperTools() async -> Bool {
        let store = shortcutStore
        guard let controller = window.windowController as? AvenWindowController else {
            finish(error: "Missing developer tools fixture"); return false
        }
        engine.eventSink = store
        store.navigate(fixture.appendingPathComponent("shortcuts").absoluteString)
        guard
            await waitFor({
                guard let page = store.selectedPage else { return false }
                return page.title.hasPrefix("shortcut-page-") && !page.loading && page.nativeView.window === self.window
            }), let page = store.selectedPage
        else {
            finish(error: "Developer tools fixture did not load"); return false
        }
        guard await checkFeatureDismissal(store) else { return false }
        let remapped = ShortcutBinding("i", [.control, .option])
        for binding in [ShortcutBinding("i", [.command, .option]), remapped] {
            do { try store.setShortcut(.developerTools, binding: binding) } catch {
                finish(error: "Could not set the inspector shortcut: \(error)"); return false
            }
            guard await sendShortcut(binding, keyCode: 34),
                await waitFor({
                    guard page.nativeView.subviews.count == 2, let tools = page.nativeView.subviews.first,
                        let responder = self.window.firstResponder as? NSView
                    else { return false }
                    return responder === tools || responder.isDescendant(of: tools)
                }),
                await sendShortcut(binding, keyCode: 34),
                await waitFor({ page.nativeView.subviews.count == 1 })
            else { finish(error: "\(binding.display) did not close the focused inspector"); return false }
        }
        store.resetAllShortcuts()
        let existing = Set(NSApp.windows.map(\.windowNumber))
        let inspectedTitle = page.title
        let originalBounds = page.nativeView.frame
        store.performCommand(.developerTools)
        guard
            await waitFor({
                let host = page.nativeView
                guard host.subviews.count == 2, let inspected = host.subviews.last else { return false }
                return inspected.bounds.width < host.bounds.width - 20
                    || inspected.bounds.height < host.bounds.height - 20
            }), page.nativeView.window === window, page.nativeView.frame == originalBounds,
            !NSApp.windows.contains(where: { !existing.contains($0.windowNumber) && $0.isVisible })
        else { finish(error: "Developer Tools did not dock inside the existing web area"); return false }
        let originalWindowFrame = window.frame
        window.setContentSize(NSSize(width: 1050, height: 760))
        guard
            await waitFor({
                guard let tools = page.nativeView.subviews.first else { return false }
                return page.nativeView.subviews.count == 2 && tools.bounds.size == page.nativeView.bounds.size
            })
        else { finish(error: "Docked Developer Tools did not follow web-area resizing"); return false }
        window.setFrame(originalWindowFrame, display: true)
        guard let originalID = store.selectedTab?.id else { finish(error: "Inspected tab was lost"); return false }
        store.performCommand(.viewSource)
        guard
            await waitFor({
                store.selectedTab?.id != originalID && store.selectedPage?.url?.scheme == "view-source"
                    && store.selectedPage?.loading == false && store.selectedPage?.nativeView.window === self.window
            }), let sourceID = store.selectedTab?.id, sourceID != originalID,
            page.nativeView.isHiddenOrHasHiddenAncestor,
            !NSApp.windows.contains(where: { !existing.contains($0.windowNumber) && $0.isVisible })
        else { finish(error: "View Source did not open in an Aven tab in the same window"); return false }
        store.closeTab(sourceID)
        store.selectTab(originalID)
        guard
            await waitFor({
                store.selectedPage === page && !page.nativeView.isHiddenOrHasHiddenAncestor
                    && page.nativeView.subviews.count == 2
            })
        else { finish(error: "Returning from source lost the inspected page or its tools"); return false }
        checks.append("source-command-inline")
        store.performCommand(.developerTools)
        guard await waitFor({ page.nativeView.subviews.count == 1 }), window.isVisible,
            page.nativeView.window === window, page.title == inspectedTitle
        else { finish(error: "Closing docked tools removed or reloaded the browser page"); return false }
        checks.append("developer-tools-inline")
        return await checkRemoteDebugging(page: page)
    }

    private func checkFeatureDismissal(_ store: AvenStore) async -> Bool {
        let custom = ShortcutBinding("x", .control)
        store.performCommand(.openLocation)
        guard await sendShortcut(.escape, keyCode: 53), !store.commandBarPresented else {
            finish(error: "Escape did not dismiss the Command Bar"); return false
        }
        do { try store.setShortcut(.dismissFeature, binding: custom) } catch {
            finish(error: "Could not remap feature dismissal: \(error)"); return false
        }
        defer { store.resetAllShortcuts() }
        store.performCommand(.openLocation)
        guard await sendShortcut(.escape, keyCode: 53), store.commandBarPresented,
            await sendShortcut(custom, keyCode: 7), !store.commandBarPresented
        else { finish(error: "The Command Bar ignored its remapped dismissal binding"); return false }
        store.performCommand(.find)
        guard await sendShortcut(custom, keyCode: 7), !store.findPresented else {
            finish(error: "The remapped shortcut did not close Find"); return false
        }
        for section in LibrarySection.allCases {
            store.librarySection = section
            guard await sendShortcut(custom, keyCode: 7), store.librarySection == nil else {
                finish(error: "The remapped shortcut did not leave the library"); return false
            }
        }
        let selectedTab = store.selectedTab?.id
        store.cycleRecentTabs()
        guard !store.recentTabIDs.isEmpty, await sendShortcut(custom, keyCode: 7),
            store.recentTabIDs.isEmpty, store.selectedTab?.id == selectedTab
        else { finish(error: "The remapped shortcut did not cancel the tab switcher"); return false }
        return true
    }

    private func checkSplitShortcuts() async -> Bool {
        let store = shortcutStore
        guard let first = store.selectedTab?.id, let page = store.selectedPage,
            let second = store.duplicateTab(first), let third = store.duplicateTab(first)
        else {
            finish(error: "Missing split shortcut fixture"); return false
        }
        store.applySplit([first, second, third], layout: .leadingColumn, focus: first)
        guard
            await waitFor({
                guard let other = store.pages[second] else { return false }
                return other.nativeView.bounds.height > 0
                    && page.nativeView.bounds.height > 1.8 * other.nativeView.bounds.height
            })
        else {
            finish(error: "The shortcut fixture did not lay out its tall pane"); return false
        }
        let height = page.nativeView.bounds.height
        let binding = ShortcutBinding("b", [.control, .option])
        func trigger(_ command: BrowserCommand) async throws -> Bool {
            try store.setShortcut(command, binding: binding)
            defer { try? store.resetShortcut(command) }
            return await sendShortcut(binding, keyCode: 11)
        }

        do {
            let moves: [(BrowserCommand, SplitLayout, [UUID])] = [
                (.rotateSplits, .leadingColumn, [third, first, second]),
                (.moveSplitDown, .bottomRow, [third, second, first]),
                (.moveSplitRight, .trailingColumn, [third, second, first]),
                (.moveSplitUp, .topRow, [first, third, second]),
                (.moveSplitLeft, .leadingColumn, [first, third, second]),
            ]
            for (command, layout, order) in moves {
                guard try await trigger(command), store.space.splitLayout == layout,
                    store.visibleTabIDs == order, store.selectedPage === page
                else {
                    finish(error: "The configured \(command.title) shortcut did not move its pane"); return false
                }
                if command == .rotateSplits,
                    !(await waitFor({
                        page.nativeView.window === self.window && page.nativeView.bounds.height < height * 0.75
                    }))
                {
                    finish(error: "Rotation did not resize the live tall pane into its square slot"); return false
                }
            }
            guard try await trigger(.closeSplit), store.tab(first) != nil, store.visibleTabIDs == [third, second] else {
                finish(error: "The configured Unsplit Pane shortcut did not retain its tab"); return false
            }
            guard let other = store.pages[second],
                await clickWebPage(other, x: 70, y: 100),
                await waitFor({ store.selectedTab?.id == second }),
                await sendShortcut(ShortcutBinding("w"), keyCode: 13),
                await waitFor({ store.tab(second) == nil && store.visibleTabIDs == [third] })
            else {
                finish(error: "Command-W did not close the pane focused by clicking its web content"); return false
            }
        } catch {
            finish(error: "Could not configure the split shortcuts: \(error)"); return false
        }
        checks.append("split-shortcut-commands")
        return true
    }

    private func answerDebuggingPrompt(allow: Bool) async -> Bool {
        guard await waitFor({ self.window.attachedSheet?.isKeyWindow == true }),
            let sheet = window.attachedSheet, sheet.title == "Allow a debugging connection to Aven?"
        else { return false }
        // AvenPrompt uses SwiftUI controls and deliberately delays enabling Allow.
        try? await Task.sleep(for: .milliseconds(800))
        return clickPermissionButton(in: sheet, allow: allow)
    }

    private func clickPermissionButton(in sheet: NSWindow, allow: Bool) -> Bool {
        guard sheet.sheetParent === window, sheet.isVisible, sheet.isKeyWindow,
            NSStringFromClass(type(of: sheet)).hasSuffix("AvenPromptPanel")
        else { return false }
        let point = NSPoint(x: sheet.frame.width - (allow ? 44 : 125), y: 40)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: sheet.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { return false }
            sheet.sendEvent(event)
        }
        return true
    }

    private func checkRemoteDebugging(page: AVPage) async -> Bool {
        guard !engine.remoteDebuggingEnabled, engine.remoteDebuggingAddress.isEmpty,
            engine.remoteDebuggingAllowed
        else { finish(error: "Remote debugging did not start disabled and available"); return false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 5
        let client = URLSession(configuration: configuration)
        defer { engine.remoteDebuggingEnabled = false; client.invalidateAndCancel() }
        engine.remoteDebuggingEnabled = true
        guard await waitFor({ !self.engine.remoteDebuggingAddress.isEmpty }),
            let endpoint = URL(string: "ws://\(engine.remoteDebuggingAddress)/devtools/browser"),
            ["127.0.0.1", "[::1]", "::1"].contains(endpoint.host ?? "")
        else { finish(error: "Runtime debugging did not bind a loopback endpoint"); return false }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard await waitFor({ NSApp.keyWindow === self.window || NSApp.mainWindow === self.window }) else {
            finish(error: "No Aven window was available for debugging approval"); return false
        }
        let denied = client.webSocketTask(with: endpoint)
        denied.resume()
        guard await answerDebuggingPrompt(allow: false) else {
            finish(error: "A CDP client did not present a working Deny action"); return false
        }
        do {
            _ = try await denied.receive()
            finish(error: "A denied debugger received a protocol message"); return false
        } catch let error as URLError where error.code == .timedOut {
            finish(error: "The debugger timed out waiting for a denial"); return false
        } catch {}
        guard await waitFor({ self.window.attachedSheet == nil }) else {
            finish(error: "The denial sheet did not close"); return false
        }
        let socket = client.webSocketTask(with: endpoint)
        socket.resume()
        guard await answerDebuggingPrompt(allow: true) else {
            finish(error: "The second CDP client did not present a fresh Allow action"); return false
        }
        func command(_ id: Int, _ method: String, _ params: [String: Any] = [:], session: String? = nil) async throws
            -> [String: Any]
        {
            var request: [String: Any] = ["id": id, "method": method, "params": params]
            if let session { request["sessionId"] = session }
            let data = try JSONSerialization.data(withJSONObject: request)
            try await socket.send(.string(String(decoding: data, as: UTF8.self)))
            for _ in 0..<30 {
                let response = try await socket.receive()
                let bytes: Data
                switch response {
                case .data(let data): bytes = data
                case .string(let text): bytes = Data(text.utf8)
                @unknown default: continue
                }
                if let result = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                    result["id"] as? Int == id
                {
                    return result
                }
            }
            throw URLError(.cannotParseResponse)
        }
        do {
            let targets = try await command(1, "Target.getTargets")
            guard let result = targets["result"] as? [String: Any],
                let items = result["targetInfos"] as? [[String: Any]],
                let target = items.first(where: {
                    $0["url"] as? String == page.url?.absoluteString && $0["type"] as? String == "page"
                        && $0["title"] as? String == page.title
                }),
                let targetID = target["targetId"] as? String
            else { finish(error: "CDP did not discover Aven's native page target"); return false }
            let attached = try await command(2, "Target.attachToTarget", ["targetId": targetID, "flatten": true])
            guard let session = (attached["result"] as? [String: Any])?["sessionId"] as? String else {
                finish(error: "CDP did not attach to the Aven page"); return false
            }
            let evaluated = try await command(
                3, "Runtime.evaluate", ["expression": "document.title", "returnByValue": true], session: session)
            guard let result = evaluated["result"] as? [String: Any],
                let value = (result["result"] as? [String: Any])?["value"] as? String, value == page.title
            else { finish(error: "CDP could not inspect the actual Aven document"); return false }
        } catch { finish(error: "CDP round trip failed: \(error)"); return false }
        engine.remoteDebuggingEnabled = false
        guard await waitFor({ self.engine.remoteDebuggingAddress.isEmpty }) else {
            finish(error: "Disabling remote debugging left its server listening"); return false
        }
        do {
            for _ in 0..<4 { _ = try await socket.receive() }
            finish(error: "Disabling remote debugging left an approved connection active"); return false
        } catch {
            if (error as? URLError)?.code == .timedOut {
                finish(error: "An approved connection did not close when debugging stopped"); return false
            }
        }
        engine.remoteDebuggingEnabled = true
        guard await waitFor({ !self.engine.remoteDebuggingAddress.isEmpty }) else {
            finish(error: "Runtime debugging could not restart after stopping"); return false
        }
        engine.remoteDebuggingEnabled = false
        guard await waitFor({ self.engine.remoteDebuggingAddress.isEmpty }) else {
            finish(error: "The restarted debugging server did not stop"); return false
        }
        checks += ["remote-debugging-runtime", "remote-debugging-approval", "remote-debugging-protocol"]
        return true
    }

    private func checkSettingsAndGlance() async {
        guard let store = profileStore else { finish(error: "Settings fixture is missing"); return }
        guard await checkCommandBarHistory(store) else { return }
        func settings(_ id: String, _ changes: [String: Any] = [:]) async -> ([String: Any]?, String?) {
            await withCheckedContinuation { continuation in
                engine.profileSettings(id, changes: changes) { snapshot, failure in
                    continuation.resume(returning: (snapshot, failure))
                }
            }
        }
        let profile = store.space.profileID.uuidString
        let original = await settings(profile)
        guard original.1 == nil, let initial = original.0,
            let providers = initial["searchEngines"] as? [[String: String]],
            let keyword = providers.first(where: { $0["keyword"] != initial["searchKeyword"] as? String })?["keyword"]
        else {
            finish(error: "Native profile settings did not expose search engines"); return
        }
        let suggestionQuery = "aven privacy fixture"
        let suggestionURL = engine.suggestionURL(for: suggestionQuery, profile: profile)
        guard initial["searchKeyword"] as? String == "duckduckgo.com",
            initial["searchSuggestions"] as? Bool == true,
            engine.searchURL(for: suggestionQuery, profile: profile)?.host == "duckduckgo.com",
            suggestionURL?.host == "duckduckgo.com"
        else { finish(error: "A new profile must use DuckDuckGo with search suggestions enabled"); return }
        let disabled = await settings(profile, ["searchSuggestions": false])
        guard disabled.1 == nil, disabled.0?["searchSuggestions"] as? Bool == false,
            engine.suggestionURL(for: suggestionQuery, profile: profile) == nil
        else { finish(error: "The profile’s search suggestion opt-out did not block requests"); return }
        let reenabled = await settings(profile, ["searchSuggestions": true])
        guard reenabled.1 == nil, reenabled.0?["searchSuggestions"] as? Bool == true,
            engine.suggestionURL(for: suggestionQuery, profile: profile) == suggestionURL
        else { finish(error: "The profile’s search suggestion opt-in did not restore requests"); return }
        let directory = resultURL.deletingLastPathComponent().appendingPathComponent("Custom Downloads")
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) } catch {
            finish(error: error.localizedDescription); return
        }
        let updated = await settings(
            profile,
            [
                "searchKeyword": keyword, "searchSuggestions": false, "downloadPath": directory.path,
                "askDownloadLocation": true,
            ])
        guard updated.1 == nil, updated.0?["searchKeyword"] as? String == keyword,
            updated.0?["downloadPath"] as? String == directory.path,
            updated.0?["searchSuggestions"] as? Bool == false, updated.0?["askDownloadLocation"] as? Bool == true,
            engine.searchURL(for: "aven settings fixture", profile: profile) != nil,
            engine.suggestionURL(for: suggestionQuery, profile: profile) == nil
        else { finish(error: updated.1 ?? "Profile settings did not reach Chromium"); return }
        let isolatedProfile =
            store.workspace.profiles.first { $0.id.uuidString != profile }?.id.uuidString ?? UUID().uuidString
        let isolated = await settings(isolatedProfile)
        guard isolated.0?["downloadPath"] as? String != directory.path else {
            finish(error: "Download preferences leaked between profiles"); return
        }
        guard initial["automaticSignIn"] as? Bool == false,
            initial["offerToSavePasswords"] as? Bool == true
        else { finish(error: "Unexpected local password settings defaults"); return }
        let autofillDisabled = await settings(
            profile, ["offerToSavePasswords": false, "fillAddresses": false, "fillPaymentMethods": false])
        let isolatedAutofill = await settings(isolatedProfile)
        let restoredAutofill = await settings(
            profile, ["offerToSavePasswords": true, "fillAddresses": true, "fillPaymentMethods": true])
        let invalidAutofill = await settings(profile, ["automaticSignIn": "true"])
        guard autofillDisabled.1 == nil, autofillDisabled.0?["offerToSavePasswords"] as? Bool == false,
            autofillDisabled.0?["fillAddresses"] as? Bool == false,
            autofillDisabled.0?["fillPaymentMethods"] as? Bool == false,
            isolatedAutofill.0?["offerToSavePasswords"] as? Bool == true,
            restoredAutofill.0?["offerToSavePasswords"] as? Bool == true, invalidAutofill.1 != nil
        else { finish(error: "Autofill settings failed validation or profile isolation"); return }
        checks.append("native-autofill-settings")
        let rejected = await settings(profile, ["downloadPath": "relative/path"])
        guard rejected.0 == nil, rejected.1 != nil else {
            finish(error: "The native settings API accepted an invalid folder"); return
        }
        checks.append("native-profile-settings")
        guard let coordinator = (window.windowController as? AvenWindowController)?.glances else {
            finish(error: "Missing browser Quick View coordinator"); return
        }
        let count = store.space.tabs.count
        coordinator.open(fixture.appendingPathComponent("next"))
        guard
            await waitFor({
                guard let page = coordinator.sessions.values.first?.page else { return false }
                return !page.loading && page.title.hasPrefix("next-")
                    && page.nativeView.window?.title == "\(page.title) — Glance"
            }),
            let session = coordinator.sessions.values.first, let page = session.page,
            page.nativeView.bounds.width >= 400,
            page.nativeView.bounds.height >= 200, !page.nativeView.isHiddenOrHasHiddenAncestor
        else { coordinator.shutdown(); finish(error: "Glance did not load a native page"); return }
        let glanceWindow = page.nativeView.window
        coordinator.promote(session, to: store.space)
        guard store.selectedPage === page, store.space.tabs.count == count + 1, coordinator.sessions.isEmpty,
            await waitFor({
                page.nativeView.window === self.window && !page.nativeView.isHiddenOrHasHiddenAncestor
                    && self.window.isKeyWindow && glanceWindow?.isVisible == false
            })
        else { coordinator.shutdown(); finish(error: "Glance did not transfer focus and its live page"); return }
        checks.append("glance-page-transfer")
        coordinator.open(fixture.appendingPathComponent("next"), asQuickView: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard
            await waitFor({
                guard let preview = coordinator.quickView, let page = preview.page else { return false }
                return page.title.hasPrefix("next-") && !page.loading && preview.contentRevealed
                    && page.nativeView.window === self.window && coordinator.activeSession === preview
            }), let firstQuickView = coordinator.quickView
        else { coordinator.shutdown(); finish(error: "Initial Quick View did not finish presenting"); return }
        coordinator.open(fixture.appendingPathComponent("next"), asQuickView: true, sourceID: firstQuickView.id)
        guard
            await waitFor({
                guard let preview = coordinator.quickView, let page = preview.page else { return false }
                return preview.id != firstQuickView.id && page.title.hasPrefix("next-") && !page.loading
                    && preview.contentRevealed && page.nativeView.window === self.window
                    && coordinator.activeSession === preview
            }),
            coordinator.quickView?.sourceID == store.selectedTab?.id
        else { coordinator.shutdown(); finish(error: "Nested Quick View lost its source window"); return }
        guard
            await waitFor({
                coordinator.activeSession?.id == coordinator.quickView?.id
                    && coordinator.quickView?.page?.nativeView.window === self.window
            }),
            let escape = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)
        else { coordinator.shutdown(); finish(error: "Nested Quick View did not gain focus"); return }
        NSApp.postEvent(escape, atStart: true)
        guard await waitFor({ coordinator.quickView == nil }), store.selectedPage === page else {
            coordinator.shutdown(); finish(error: "Escape did not dismiss Quick View while preserving its source");
            return
        }
        checks.append("quick-view-dismissal")
        guard await checkQuickView(coordinator, source: page, store: store) else { coordinator.shutdown(); return }
        coordinator.shutdown()
        guard
            await waitFor({
                guard let root = self.window.contentView else { return false }
                let center = page.nativeView.convert(
                    NSPoint(x: page.nativeView.bounds.midX, y: page.nativeView.bounds.midY), to: root)
                let hit = root.hitTest(center)
                return hit === page.nativeView || hit?.isDescendant(of: page.nativeView) == true
            })
        else { finish(error: "The web page did not regain hit testing after Quick View closed"); return }
        var contextMenuOpened = false
        var contextMenuCorrect = false
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { notification in
            MainActor.assumeIsolated {
                guard let menu = notification.object as? NSMenu else { return }
                let titles = menu.items.map(\.title)
                contextMenuOpened = true
                contextMenuCorrect =
                    titles.contains("Reload") && titles.contains("Inspect")
                    && !titles.contains(where: {
                        $0.contains("Writing Tools") || $0.contains("Image Descriptions") || $0.contains("Gemini")
                    })
                RunLoop.main.perform(inModes: [.eventTracking, .default]) { menu.cancelTracking() }
            }
        }
        let point = page.nativeView.convert(
            NSPoint(x: page.nativeView.bounds.midX, y: page.nativeView.bounds.midY), to: nil)
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            {
                NSApp.postEvent(event, atStart: false)
            }
        }
        let appeared = await waitFor({ contextMenuOpened })
        NotificationCenter.default.removeObserver(observer)
        guard appeared, contextMenuCorrect else {
            finish(error: "The native web context menu is missing or contains excluded features"); return
        }
        checks.append("web-context-menu")
        guard await checkTabMedia(store: store, page: page) else { return }
        guard await checkPictureInPicture(store: store, page: page) else { return }
        guard await checkSitePermissions(store: store, page: page) else { return }
        guard await checkTransparency(page: page) else { return }
        page.load(extensionFixture)
        guard await checkExtensionActions(page: page, store: store) else { return }
        guard await checkDeveloperTools() else { return }
        guard await checkSplitShortcuts() else { return }
        finish(error: nil)
    }

    private func checkCommandBarHistory(_ store: AvenStore) async -> Bool {
        let profile = store.space.profileID.uuidString
        let url = fixture.appendingPathComponent("command-history")
        func visitAndClose(_ address: URL, title: String) async -> Bool {
            let created = await withCheckedContinuation { continuation in
                engine.createPage(UUID().uuidString, profile: profile) { page, _ in
                    continuation.resume(returning: page)
                }
            }
            guard let page = created, let root = window.contentView else { return false }
            let host = NSHostingView(rootView: PageHost(page: page))
            host.frame = root.bounds
            root.addSubview(host)
            defer { host.removeFromSuperview(); engine.closePage(page.identifier) }
            page.setVisible(true)
            page.load(address)
            return await waitFor({ page.title == title && !page.loading && page.favicon != nil })
        }
        guard await visitAndClose(url, title: "Aven historical page") else {
            finish(error: "Command-bar history page did not finish loading"); return false
        }
        func query(_ text: String, profile: String) async -> ([[String: Any]]?, String?) {
            await withCheckedContinuation { continuation in
                engine.history(matching: text, profile: profile) { rows, failure in
                    continuation.resume(returning: (rows, failure))
                }
            }
        }
        for text in ["historic", "command-history"] {
            let (rows, failure) = await query(text, profile: profile)
            guard failure == nil, rows?.contains(where: { $0["url"] as? String == url.absoluteString }) == true else {
                finish(error: "Closed-page history did not match its title or URL"); return false
            }
        }
        guard await visitAndClose(url, title: "Aven historical page"),
            let repeated = try? await store.commandBarHistory(matching: "command-history"),
            repeated.contains(where: { $0.url == url && $0.visitCount >= 2 })
        else {
            finish(error: "Command-bar history lost repeated visits"); return false
        }
        let recent = await query("", profile: profile)
        guard recent.0?.contains(where: { $0["url"] as? String == url.absoluteString }) == true else {
            finish(error: "Recent history omitted a closed page"); return false
        }
        let invalid = await query("historic", profile: UUID().uuidString)
        guard invalid.0 == nil, invalid.1 != nil else {
            finish(error: "Unknown history profile was accepted"); return false
        }
        guard let other = store.workspace.profiles.first(where: { $0.id.uuidString != profile }) else {
            finish(error: "History isolation fixture has no second profile"); return false
        }
        let isolated = await query("historic", profile: other.id.uuidString)
        guard isolated.1 == nil, isolated.0?.contains(where: { $0["url"] as? String == url.absoluteString }) == false
        else {
            finish(error: "Browsing history leaked between profiles"); return false
        }
        let favicon = await withCheckedContinuation { continuation in
            engine.favicon(for: url, profile: profile) { continuation.resume(returning: $0) }
        }
        guard favicon != nil else {
            finish(error: "A closed page's cached favicon was unavailable"); return false
        }
        for code in [404, 500] {
            let path = "command-history-\(code)"
            let address = fixture.appendingPathComponent(path)
            guard await visitAndClose(address, title: "Aven history error \(code)") else {
                finish(error: "HTTP \(code) history fixture did not finish loading"); return false
            }
            let (rows, failure) = await query(path, profile: profile)
            guard failure == nil, rows?.contains(where: { $0["url"] as? String == address.absoluteString }) == false
            else {
                finish(error: "HTTP \(code) page appeared in history suggestions"); return false
            }
        }
        guard await visitAndClose(url, title: "Aven historical page") else {
            finish(error: "Successful navigation after HTTP errors did not load"); return false
        }
        let recovered = await query("historic", profile: profile)
        guard recovered.1 == nil, recovered.0?.contains(where: { $0["url"] as? String == url.absoluteString }) == true
        else {
            finish(error: "Successful history recording stopped after HTTP errors"); return false
        }
        checks += ["command-history-search", "command-history-profile-isolation", "command-history-favicon"]
        checks += ["command-history-http-errors", "command-history-after-error"]
        return true
    }

    private func checkCertificate(page: AVPage) async -> Bool {
        func certificateView(in view: NSView?) -> SFCertificateView? {
            guard let view else { return nil }
            if let certificate = view as? SFCertificateView { return certificate }
            return view.subviews.lazy.compactMap { certificateView(in: $0) }.first
        }
        guard page.hasCertificate else {
            finish(error: "The failed TLS connection lost its certificate"); return false
        }
        page.perform(.showCertificate)
        guard await waitFor({ self.window.attachedSheet is SFCertificatePanel }),
            let panel = window.attachedSheet as? SFCertificatePanel
        else {
            finish(error: "Certificate inspection did not open a native sheet"); return false
        }
        defer { window.endSheet(panel); panel.orderOut(nil) }
        guard
            await waitFor({
                guard let view = certificateView(in: panel.contentView), let certificate = view.certificate() else {
                    return false
                }
                return SecCertificateCopySubjectSummary(certificate.takeUnretainedValue()) as String? == "localhost"
                    && !view.isEditable()
            })
        else {
            finish(error: "Certificate inspector did not show the current read-only server certificate"); return false
        }
        checks.append("native-certificate-inspection")
        return true
    }

    private var extensionFixture: URL { fixture.appendingPathComponent("extension-frames") }

    private func checkExtensionActions(page: AVPage, store: AvenStore) async -> Bool {
        guard
            await waitFor({
                page.url == self.extensionFixture && page.title == "Aven framed login fixture" && !page.loading
            })
        else { finish(error: "The framed extension fixture did not finish loading"); return false }
        func settings(_ id: String, _ changes: [String: Any] = [:]) async -> [String: Any]? {
            await withCheckedContinuation { continuation in
                engine.profileSettings(id, changes: changes) { snapshot, _ in continuation.resume(returning: snapshot) }
            }
        }
        let profile = store.space.profileID.uuidString
        let original = await settings(profile)
        let disabled = await settings(profile, ["passwordSuggestions": false])
        let separate = await settings(UUID().uuidString)
        let reread = await settings(profile)
        let invalidPreference = await settings(profile, ["passwordSuggestions": "false"])
        let restored = await settings(profile, ["passwordSuggestions": true])
        let disabledAgain = await settings(profile, ["passwordSuggestions": false])
        guard original?["passwordSuggestions"] as? Bool == true,
            disabled?["passwordSuggestions"] as? Bool == false,
            reread?["passwordSuggestions"] as? Bool == false,
            separate?["passwordSuggestions"] as? Bool == true,
            invalidPreference == nil, restored?["passwordSuggestions"] as? Bool == true,
            disabledAgain?["passwordSuggestions"] as? Bool == false,
            disabled?["offerToSavePasswords"] as? Bool == original?["offerToSavePasswords"] as? Bool,
            disabled?["automaticSignIn"] as? Bool == original?["automaticSignIn"] as? Bool,
            disabled?["fillAddresses"] as? Bool == original?["fillAddresses"] as? Bool,
            disabled?["fillPaymentMethods"] as? Bool == original?["fillPaymentMethods"] as? Bool
        else { finish(error: "Password suggestion setting failed validation or profile isolation"); return false }
        checks.append("native-password-suggestion-setting")
        guard
            await waitFor({
                page.extensionActions.count == 2
                    && page.extensionActions.contains { $0["badge"] as? String == "7" }
                    && page.extensionActions.contains { $0["badge"] as? String == "1" }
            })
        else { finish(error: "The profile's extension actions or badges were not exposed"); return false }
        guard let popupAction = page.extensionActions.first(where: { $0["name"] as? String == "Aven Popup Fixture" }),
            let buttonAction = page.extensionActions.first(where: { $0["name"] as? String == "Aven Button Fixture" }),
            let popupID = popupAction["id"] as? String, let buttonID = buttonAction["id"] as? String
        else { finish(error: "Missing installed extension tile identifiers"); return false }
        let comparison: AVPage? = await withCheckedContinuation { continuation in
            engine.createPage(UUID().uuidString, profile: UUID().uuidString) { page, _ in
                continuation.resume(returning: page)
            }
        }
        guard let comparison else { finish(error: "Could not create the extension profile fixture"); return false }
        defer { engine.closePage(comparison.identifier) }
        comparison.load(fixture.appendingPathComponent("foreign-profile"))
        guard await waitFor({ !comparison.loading && comparison.url?.path == "/foreign-profile" }) else {
            finish(error: "The isolated extension context page did not load"); return false
        }
        guard
            await waitFor({
                comparison.extensionActions.first(where: { $0["id"] as? String == buttonID })?["badge"] as? String
                    == "1"
            })
        else {
            finish(error: "The comparison profile did not load its independent extension state"); return false
        }
        for action in page.extensionActions {
            guard let icon = action["icon"] as? NSImage, icon.size.width > 0,
                action["enabled"] as? Bool == true
            else { finish(error: "Installed extension icons or enabled states were missing"); return false }
        }
        guard
            await waitFor({
                page.extensionActions.allSatisfy { action in
                    guard let icon = action["icon"] as? NSImage, let data = icon.tiffRepresentation,
                        let bitmap = NSBitmapImageRep(data: data),
                        let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?
                            .usingColorSpace(.deviceRGB)
                    else { return false }
                    return color.alphaComponent > 0.9 && color.saturationComponent > 0.4
                }
            })
        else { finish(error: "Extension icons retained blank or placeholder pixels after loading"); return false }
        func perform(_ id: String) async -> (AVExtensionPopup?, String?) {
            await withCheckedContinuation { continuation in
                page.performExtensionAction(id) { popup, failure in
                    continuation.resume(returning: (popup, failure))
                }
            }
        }
        let invalid = await perform("not-an-extension")
        guard invalid.0 == nil, invalid.1 != nil else {
            finish(error: "An invalid extension action was accepted"); return false
        }
        let result = await perform(popupID)
        guard let popup = result.0, result.1 == nil else {
            finish(error: result.1 ?? "The extension popup was not created"); return false
        }
        let popupWindow = AvenPopoverWindow(
            contentRect: NSRect(x: 100, y: 100, width: 800, height: 700),
            styleMask: [.titled], backing: .buffered, defer: false)
        popupWindow.isReleasedWhenClosed = false
        func show(_ popup: AVExtensionPopup) {
            popupWindow.contentView = NSHostingView(
                rootView: Color.clear.frame(width: 26, height: 28)
                    .avenPopover(isPresented: .constant(true)) {
                        ExtensionPopupContent(popup: popup) { popup.close() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .avenPopoverHost())
            popupWindow.makeKeyAndOrderFront(nil)
        }
        show(popup)
        defer { popup.close(); popupWindow.contentView = nil; popupWindow.close() }
        guard
            await waitFor({
                popup.title == "aven-popup-ready-7"
                    && popup.preferredSize.width == 240 && popup.preferredSize.height < 400
                    && popup.nativeView.bounds.size == popup.preferredSize
            })
        else {
            finish(
                error:
                    "The extension popup did not load its privileged content or resize: \(popup.title), \(popup.preferredSize)"
            )
            return false
        }
        page.accessLocked = true
        let locked = await waitFor({ popup.title == "aven-popup-hidden-source" })
        page.accessLocked = false
        page.setVisible(true)
        page.focus()
        guard locked, await waitFor({ popup.title == "aven-popup-ready-7" }) else {
            finish(error: "Extension frame access did not follow source lock/unlock: \(popup.title)")
            return false
        }
        let selected = store.selectedTab?.id
        let pagesBefore = Set(store.pages.keys)
        let sourceProfile = UUID(uuidString: page.identifier).flatMap { store.profile(forTab: $0) }
        func popupPoint() -> NSPoint {
            popup.nativeView.convert(
                NSPoint(x: 170, y: popup.nativeView.isFlipped ? 86 : popup.nativeView.bounds.height - 86), to: nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        popupWindow.makeKeyAndOrderFront(nil)
        guard
            await waitFor({
                guard NSApp.isActive, NSApp.keyWindow === popupWindow,
                    let root = popupWindow.contentView,
                    let target = root.hitTest(root.superview?.convert(popupPoint(), from: nil) ?? popupPoint())
                else { return false }
                return target === popup.nativeView || target.isDescendant(of: popup.nativeView)
            })
        else {
            let root = popupWindow.contentView
            let hit = root?.hitTest(root?.superview?.convert(popupPoint(), from: nil) ?? popupPoint())
            finish(
                error: "The extension popup did not become ready for pointer input: active=\(NSApp.isActive), "
                    + "key=\(NSApp.keyWindow === popupWindow), attached=\(popup.nativeView.window === popupWindow), "
                    + "point=\(popupPoint()), hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil")")
            return false
        }
        let point = popupPoint()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: popupWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { finish(error: "Could not create extension popup input"); return false }
            popupWindow.sendEvent(event)
        }
        guard
            await waitFor({
                guard popup.title == "aven-popup-created-tab", !popup.closed,
                    store.selectedTab?.id == selected,
                    Set(store.pages.keys).subtracting(pagesBefore).count == 1,
                    let created = store.pages.first(where: { !pagesBefore.contains($0.key) })
                else { return false }
                return created.value.url?.absoluteString == "chrome-extension://\(popupID)/context.html"
                    && sourceProfile != nil && store.profile(forTab: created.key) == sourceProfile
            }), let created = store.pages.first(where: { !pagesBefore.contains($0.key) })
        else {
            let created = store.pages.filter { !pagesBefore.contains($0.key) }
            finish(
                error: "Extension popup click/tab creation failed: \(popup.title), closed=\(popup.closed), "
                    + "selectionPreserved=\(store.selectedTab?.id == selected), sourceProfile=\(String(describing: sourceProfile)), "
                    + "newPages=\(created.map { [String(describing: $0.value.url), String(describing: store.profile(forTab: $0.key))] })"
            )
            return false
        }
        defer { store.closeTab(created.key) }
        checks.append("extension-popup-click-new-tab")
        popup.close()
        guard popup.closed else { finish(error: "Extension popup close did not release its host"); return false }
        let reopened = await perform(popupID)
        guard let secondPopup = reopened.0, reopened.1 == nil else {
            finish(error: "The extension popup could not reopen"); return false
        }
        defer { secondPopup.close() }
        show(secondPopup)
        guard
            await waitFor({
                secondPopup.title == "aven-popup-ready-7"
                    && secondPopup.preferredSize == popup.preferredSize
                    && secondPopup.nativeView.bounds.size == secondPopup.preferredSize
            })
        else {
            finish(error: "First and second extension popup sizes differ"); return false
        }
        secondPopup.close()
        popupWindow.close()
        store.selectTab(created.key)
        guard await waitFor({ created.value.title == "aven-contexts-ready" }) else {
            finish(error: "Extension worker context enumeration failed: \(created.value.title)"); return false
        }
        guard await checkExtensionPermissions(page: created.value) else { return false }
        if let selected { store.selectTab(selected) }
        let clicked = await perform(buttonID)
        guard clicked.0 == nil, clicked.1 == nil,
            await waitFor({
                page.extensionActions.first(where: { $0["id"] as? String == buttonID })?["badge"] as? String == "OK"
            })
        else { finish(error: "The extension's action.onClicked handler did not update its tab badge"); return false }
        guard comparison.extensionActions.first(where: { $0["id"] as? String == buttonID })?["badge"] as? String == "1"
        else {
            finish(error: "Extension badge state leaked into another profile"); return false
        }
        let (panel, panelError) = await perform(buttonID)
        guard let panel, panel.sidePanel == true, store.selectedPage === page,
            let target = store.extensionPanelTarget
        else {
            panel?.close()
            finish(error: panelError ?? "Expected a panel for the selected extension tab")
            return false
        }
        store.toggleExtensionPanel(panel, id: buttonID, name: "Button fixture", from: target)
        defer { store.closeExtensionPanel() }
        guard
            await waitFor({
                panel.closed && store.extensionPanel == nil && store.selectedPage === page
                    && page.extensionActions.first(where: { $0["id"] as? String == buttonID })?["badge"] as? String
                        == "NEXT"
            })
        else {
            finish(error: "The tab-specific panel failed to load or close when disabled")
            return false
        }
        let apiClick = await perform(buttonID)
        guard apiClick.0 == nil, apiClick.1 == nil,
            await waitFor({
                store.extensionPanel == nil && store.selectedPage === page
                    && page.extensionActions.first(where: { $0["id"] as? String == buttonID })?["badge"] as? String
                        == "DONE"
            })
        else {
            finish(error: "The extension panel API or its open and close events failed")
            return false
        }
        checks.append("native-extension-actions")
        return true
    }

    private func checkExtensionPermissions(page: AVPage) async -> Bool {
        for (index, choice) in ["Deny", "Escape", "Return", "Allow"].enumerated() {
            guard await clickWebPage(page, x: 100, y: 40) else {
                let native = page.nativeView
                let point = native.convert(
                    NSPoint(x: 100, y: native.isFlipped ? 40 : native.bounds.height - 40), to: nil)
                let root = window.contentView
                let target = root?.hitTest(root?.superview?.convert(point, from: nil) ?? point)
                finish(
                    error:
                        "The extension permission page did not become ready for pointer input: \(choice), \(page.title), "
                        + "key=\(NSApp.keyWindow === window), attached=\(native.window === window), "
                        + "bounds=\(native.bounds), point=\(point), "
                        + "hit=\(target.map { String(describing: type(of: $0)) } ?? "nil")")
                return false
            }
            guard await waitFor({ self.window.attachedSheet != nil }), let sheet = window.attachedSheet,
                NSStringFromClass(type(of: sheet)).hasSuffix("AvenPromptPanel"),
                sheet.title.contains("Aven Popup Fixture")
            else {
                finish(error: "Extension request did not show the owning window's custom prompt: \(page.title)")
                return false
            }
            // Wait past the consent protection interval before exercising the controls.
            try? await Task.sleep(for: .milliseconds(800))
            if choice == "Escape" || choice == "Return" {
                let key = choice == "Escape" ? "\u{1B}" : "\r"
                guard
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: sheet.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: false, keyCode: choice == "Escape" ? 53 : 36),
                    sheet.performKeyEquivalent(with: event)
                else { finish(error: "Extension permission \(choice) did not cancel"); return false }
            } else if !clickPermissionButton(in: sheet, allow: choice == "Allow") {
                finish(error: "Could not click the extension permission button"); return false
            }
            let expected = "aven-permission-\(choice == "Allow" ? "allowed" : "denied")-\(index + 1)"
            guard await waitFor({ self.window.attachedSheet == nil && page.title == expected }) else {
                finish(error: "Extension permission response/context check failed: \(page.title), expected \(expected)")
                return false
            }
        }
        guard let extensionID = page.url?.host,
            await clickWebPage(page, x: 100, y: 100),
            await waitFor({ page.title == "aven-permission-reset" }),
            await clickWebPage(page, x: 100, y: 160),
            await waitFor({ self.window.attachedSheet != nil }),
            await waitFor({
                self.window.attachedSheet == nil
                    && !page.extensionActions.contains { $0["id"] as? String == extensionID }
            })
        else { finish(error: "Uninstalling the fixture did not cancel its permission prompt"); return false }
        checks.append("extension-permission-prompt-and-contexts")
        return true
    }

    private func checkContentBlocking(page: AVPage) async -> Bool {
        defer { engine.setContentBlockingAds(true, trackers: true, exceptions: [:]) }
        let cases: [(Bool, Bool, [String: NSNumber], String, UInt, UInt)] = [
            (true, true, [:], "000", 2, 4),
            (false, true, [:], "100", 0, 4),
            (true, false, [:], "011", 2, 0),
            (false, false, [:], "111", 0, 0),
            (true, true, ["127.0.0.1": 1], "100", 0, 4),
            (true, true, ["127.0.0.1": 2], "011", 2, 0),
            (true, true, ["127.0.0.1": 3], "111", 0, 0),
            (true, true, ["localhost": 3, "pagead2.googlesyndication.com": 3], "000", 2, 4),
            (true, true, [:], "000", 2, 4),
        ]
        for (index, (ads, trackers, exceptions, expected, adCount, trackerCount)) in cases.enumerated() {
            engine.setContentBlockingAds(ads, trackers: trackers, exceptions: exceptions)
            let url = fixture.appendingPathComponent("content-blocking")
                .appending(queryItems: [URLQueryItem(name: "case", value: String(index))])
            page.load(url)
            let prefix = "blocking-\(expected)-\(expected)-"
            guard await waitFor({ page.url == url && page.title.hasPrefix(prefix) && !page.loading }) else {
                finish(
                    error:
                        "Content blocking expected \(prefix), got \(page.title); ads=\(ads), trackers=\(trackers), exceptions=\(exceptions)"
                )
                return false
            }
            guard page.blockedAds == adCount, page.blockedTrackers == trackerCount else {
                finish(
                    error:
                        "Expected blocked counts \(adCount)/\(trackerCount), got \(page.blockedAds)/\(page.blockedTrackers)"
                )
                return false
            }
        }
        let previousTitle = page.title
        page.reload()
        guard
            await waitFor({
                page.title != previousTitle && page.title.hasPrefix("blocking-000-000-") && !page.loading
            }),
            page.blockedAds == 2, page.blockedTrackers == 4
        else { finish(error: "Reload did not reset the blocked-request counts"); return false }
        guard let url = page.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            finish(error: "Missing counter fixture URL"); return false
        }
        components.fragment = "same-document"
        guard let fragmentURL = components.url else { finish(error: "Invalid same-document fixture URL"); return false }
        page.load(fragmentURL)
        guard await waitFor({ page.url == fragmentURL }), page.blockedAds == 2, page.blockedTrackers == 4 else {
            finish(error: "A same-document navigation discarded the blocked counts"); return false
        }
        guard let store = profileStore, let comparisonProfile = store.createProfile("Counter isolation fixture") else {
            finish(error: "Could not register the counter isolation profile"); return false
        }
        let comparison: AVPage? = await withCheckedContinuation { continuation in
            store.createNetworkPage(
                UUID().uuidString, profile: comparisonProfile, space: store.space.id
            ) { page, _ in
                continuation.resume(returning: page)
            }
        }
        guard let comparison else { finish(error: "Could not create the counter isolation fixture"); return false }
        defer { engine.closePage(comparison.identifier) }
        guard comparison.blockedAds == 0, comparison.blockedTrackers == 0 else {
            finish(error: "A new profile inherited blocked counts"); return false
        }
        comparison.load(fixture.appendingPathComponent("content-blocking"))
        guard await waitFor({ comparison.title.hasPrefix("blocking-000-000-") && !comparison.loading }),
            comparison.blockedAds == 2, comparison.blockedTrackers == 4,
            page.blockedAds == 2, page.blockedTrackers == 4
        else { finish(error: "Blocked counts were not isolated between profiles"); return false }
        page.load(fixture.appendingPathComponent("next"))
        guard await waitFor({ page.url?.path == "/next" && !page.loading }),
            page.blockedAds == 0, page.blockedTrackers == 0,
            comparison.blockedAds == 2, comparison.blockedTrackers == 4
        else { finish(error: "Navigation did not start fresh, isolated blocked counts"); return false }
        var mainURL = URLComponents(
            url: fixture.appendingPathComponent("content-blocking-main"), resolvingAgainstBaseURL: false)
        mainURL?.host = "pagead2.googlesyndication.com"
        guard let mainURL = mainURL?.url else { finish(error: "Invalid main-navigation fixture URL"); return false }
        comparison.load(mainURL)
        guard await waitFor({ comparison.title == "unblocked-ad-domain" && !comparison.loading }),
            comparison.failure == nil
        else { finish(error: "Blocking attribution interfered with top-level navigation"); return false }
        checks.append("content-blocking")
        checks.append("content-blocking-counts")
        return true
    }

    private func checkInitialTransparency() async -> Bool {
        let css = ":root { --aven-transparency-ready: yes; } html, body { background: transparent !important; }"
        engine.setTransparencyStyles(["127.0.0.1": css], overrides: [:], opaqueHosts: [])
        defer { engine.setTransparencyStyles([:], overrides: [:], opaqueHosts: []) }
        let fresh: AVPage? = await withCheckedContinuation { continuation in
            shortcutStore.createNetworkPage(
                UUID().uuidString, profile: shortcutStore.space.profileID, space: shortcutStore.space.id
            ) { page, _ in
                continuation.resume(returning: page)
            }
        }
        guard let fresh else { finish(error: "Could not create fresh transparency fixture"); return false }
        let host = NSHostingView(rootView: PageHost(page: fresh))
        host.frame = NSRect(x: 260, y: 8, width: 800, height: 600)
        window.contentView?.addSubview(host)
        fresh.setVisible(true)
        defer { host.removeFromSuperview(); engine.closePage(fresh.identifier) }
        func rendererViews(_ view: NSView) -> [NSView] {
            if NSStringFromClass(type(of: view)).hasSuffix("RenderWidgetHostViewCocoa") { return [view] }
            return view.subviews.flatMap(rendererViews)
        }
        fresh.load(fixture.appendingPathComponent("transparency-pending"))
        let limit = Date().addingTimeInterval(8)
        var sawRenderer = false
        while Date() < limit {
            for view in rendererViews(fresh.nativeView) where !view.isHiddenOrHasHiddenAncestor {
                sawRenderer = true
                if let color = view.layer?.backgroundColor, color.alpha > 0 {
                    finish(
                        error: "Fresh transparent page exposed an opaque native backdrop before load completion: "
                            + "title=\(fresh.title), committed=\(fresh.committedURL?.path ?? "none"), "
                            + "loading=\(fresh.loading), failure=\(fresh.failure ?? "none"), alpha=\(color.alpha)")
                    return false
                }
            }
            if fresh.title == "transparent-before-load" && fresh.loading && sawRenderer {
                checks.append("web-transparency-initial-background")
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        finish(error: "Fresh transparency fixture never painted its document-start styles: \(fresh.title)")
        return false
    }

    private func checkTransparency(page: AVPage) async -> Bool {
        let css = ":root { --aven-transparency-ready: yes; } html, body, main { background: transparent !important; }"
        engine.setTransparencyStyles(["127.0.0.1": css], overrides: [:], opaqueHosts: [])
        page.load(fixture.appendingPathComponent("transparency-start"))
        guard await waitFor({ page.title == "transparent-before-load" || page.title == "transparency-late" }),
            page.title == "transparent-before-load", page.loading
        else {
            finish(error: "Transparency was not installed before the first script and animation frame: \(page.title)")
            return false
        }
        checks.append("web-transparency-document-start")
        page.load(fixture.appendingPathComponent("transparency"))
        guard await waitFor({ page.title == "transparent-readable" && !page.loading }) else {
            finish(error: "Site CSS did not clear backgrounds while retaining foregrounds: \(page.title)"); return false
        }
        engine.setTransparencyStyles(["127.0.0.1": css], overrides: ["127.0.0.1": ""], opaqueHosts: [])
        guard await waitFor({ page.title == "opaque-readable" }) else {
            finish(error: "Disabling a site did not restore its styles"); return false
        }
        let custom =
            css + "\nmain { --aven-custom: applied; }"
            + " button { --aven-normal: custom; --aven-important: custom !important; } /* \\\" </script> */"
        engine.setTransparencyStyles([:], overrides: ["127.0.0.1": custom], opaqueHosts: [])
        guard await waitFor({ page.title == "transparent-custom-readable" }) else {
            finish(error: "Custom site CSS did not apply immediately"); return false
        }
        page.reload()
        guard await waitFor({ page.title == "transparent-custom-readable" && !page.loading }) else {
            finish(error: "Custom site CSS was lost after navigation"); return false
        }
        page.load(fixture.appendingPathComponent("next"))
        guard await waitFor({ page.title.hasPrefix("next-") && !page.loading }) else {
            finish(error: "Transparency history fixture did not navigate away"); return false
        }
        page.goBack()
        guard await waitFor({ page.title == "transparent-custom-readable" && !page.loading }) else {
            finish(error: "Custom site CSS was lost on history restoration"); return false
        }
        engine.setTransparencyStyles([:], overrides: [:], opaqueHosts: [])
        guard await waitFor({ page.title == "opaque-readable" }) else {
            finish(error: "Turning off web transparency left injected CSS behind"); return false
        }
        checks.append("web-transparency")
        let cleanup = TransparencyCatalog.resolvedCSS(
            for: SiteTransparencyRule(host: "wikipedia.org", cleanup: ["no footer": true]), transparent: false)
        guard !cleanup.isEmpty else {
            finish(error: "Bundled cleanup catalog was not packaged"); return false
        }
        engine.setTransparencyStyles([:], overrides: ["127.0.0.1": cleanup], opaqueHosts: ["127.0.0.1"])
        page.load(fixture.appendingPathComponent("cleanup"))
        guard await waitFor({ page.title == "cleanup-hidden" && !page.loading }) else {
            finish(error: "Bundled cleanup did not hide its target with transparency off: \(page.title)"); return false
        }
        engine.setTransparencyStyles([:], overrides: [:], opaqueHosts: [])
        guard await waitFor({ page.title == "cleanup-visible" }) else {
            finish(error: "Turning cleanup off did not restore the target"); return false
        }
        checks.append("web-cleanup")
        return true
    }

    private func activateTestWindow() {
        if !window.isKeyWindow || !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func clickWebPage(_ page: AVPage, x: CGFloat, y: CGFloat, flags: NSEvent.ModifierFlags = []) async -> Bool {
        activateTestWindow()
        let native = page.nativeView
        func point() -> NSPoint {
            native.convert(NSPoint(x: x, y: native.isFlipped ? y : native.bounds.height - y), to: nil)
        }
        guard
            await waitFor({
                guard NSApp.keyWindow === self.window, let root = self.window.contentView,
                    let target = root.hitTest(root.superview?.convert(point(), from: nil) ?? point())
                else { return false }
                return target === native || target.isDescendant(of: native)
            })
        else { return false }
        let point = point()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            {
                window.sendEvent(event)
            }
        }
        return true
    }

    private func checkSplitGripDrag(_ store: AvenStore) async -> Bool {
        func point(in page: AVPage, x: CGFloat, y: CGFloat) -> NSPoint {
            let view = page.nativeView
            return view.convert(NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
        }
        func hover(at point: NSPoint) {
            activateTestWindow()
            if let event = NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)
            {
                NSApp.sendEvent(event)
            }
        }
        func matchesPreview(_ expected: SplitDropPreview) -> Bool {
            guard let actual = splitDrag.splitPreview, actual.ids == expected.ids,
                actual.layout == expected.layout, actual.sizing == expected.sizing
            else { return false }
            // Thirds can round differently between the preview and the smoke driver on Intel.
            let a = actual.frame
            let b = expected.frame
            return abs(a.minX - b.minX) < 0.001 && abs(a.minY - b.minY) < 0.001
                && abs(a.width - b.width) < 0.001 && abs(a.height - b.height) < 0.001
        }
        var dragStatus = ""
        func drag(from start: NSPoint, to end: NSPoint, preview: () -> Bool) async -> Bool {
            activateTestWindow()
            guard
                await waitFor({
                    hover(at: start)
                    return hitTest(start) is SplitTileControls.Grip
                }),
                let grip = hitTest(start) as? SplitTileControls.Grip
            else {
                dragStatus = "grip did not accept mouse-down"
                return false
            }
            func mouse(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            }
            guard let down = mouse(.leftMouseDown, at: start) else { return false }
            // Start on the hit-tested native grip. The smoke window ignores physical mouse input.
            grip.mouseDown(with: down)
            for step in 1...10 {
                let fraction = CGFloat(step) / 10
                let point = NSPoint(
                    x: start.x + fraction * (end.x - start.x), y: start.y + fraction * (end.y - start.y))
                if let event = mouse(.leftMouseDragged, at: point) {
                    if splitDrag.tabID == nil { grip.mouseDragged(with: event) } else { NSApp.sendEvent(event) }
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
            let showedPreview = await waitFor(preview, iterations: 20)
            dragStatus =
                "previewVerified=\(showedPreview), lifted=\(splitDrag.tabID != nil), "
                + "layout=\(splitDrag.splitPreview?.layout.rawValue ?? "nil"), position=\(splitDrag.location)"
            if let up = mouse(.leftMouseUp, at: end) {
                NSApp.sendEvent(up)
                grip.mouseUp(with: up)
            }
            return showedPreview
        }

        let ids = store.visibleTabIDs
        guard ids.count == 4, let source = store.pages[ids[0]], let target = store.pages[ids[3]] else {
            finish(error: "Split drag fixture did not have four live tiles"); return false
        }
        let start = point(
            in: source, x: source.nativeView.bounds.midX + SplitTileControls.gripOffset,
            y: SplitTileControls.centerInset)
        guard let grid = store.space.activeSplit, grid.layout == .grid,
            let board = splitDrag.destinations.values.first(where: { $0.split != nil })?.frame
        else {
            finish(error: "The four-pane grid was not registered for drops"); return false
        }
        // Localhost panes include the Developer toolbar. During a drag the page fills the
        // entire destination slot. Only the restored page should match the old viewport.
        let slot = SplitLayout.grid.frames(in: board, sizing: grid.sizing)[3]
        var swapped = ids
        swapped.swapAt(0, 3)
        let expectedGrid = SplitDropPreview(ids: swapped, layout: .grid, frame: slot, sizing: grid.sizing)
        let targetSize = target.nativeView.bounds.size
        let end = point(in: target, x: target.nativeView.bounds.midX, y: target.nativeView.bounds.midY)
        let targetGrip = point(
            in: target, x: target.nativeView.bounds.midX + SplitTileControls.gripOffset,
            y: SplitTileControls.centerInset)
        func hitTest(_ point: NSPoint) -> NSView? {
            window.contentView.flatMap { $0.hitTest($0.superview?.convert(point, from: nil) ?? point) }
        }
        activateTestWindow()
        guard
            await waitFor({
                hover(at: end)
                return hitTest(targetGrip) is SplitTileControls.Grip && !(hitTest(start) is SplitTileControls.Grip)
            })
        else {
            let hit = hitTest(targetGrip).map { String(describing: type(of: $0)) } ?? "nil"
            finish(error: "Hovered pane grip was not reachable, hit=\(hit), key=\(window.isKeyWindow)"); return false
        }
        hover(at: NSPoint(x: 100, y: 100))
        guard await waitFor({ !(hitTest(targetGrip) is SplitTileControls.Grip) }) else {
            finish(error: "The split grip remained interactive after leaving the pane"); return false
        }
        checks.append("split-hover-controls")
        guard
            await drag(
                from: start, to: end,
                preview: {
                    let ghost = point(in: source, x: source.nativeView.bounds.midX, y: 18)
                    let size = source.nativeView.bounds.size
                    return matchesPreview(expectedGrid) && source.nativeView.window === self.window
                        && abs(ghost.x - end.x) < 3 && abs(ghost.y - end.y) < 3
                        && abs(size.width - slot.width) < 1 && abs(size.height - slot.height) < 1
                }),
            await waitFor({ store.visibleTabIDs == swapped && store.space.activeSplit?.id == grid.id })
        else {
            finish(error: "Dragging the split grip did not swap its live tile: \(dragStatus)"); return false
        }
        guard
            await waitFor({
                let bounds = source.nativeView.bounds
                let center = point(in: source, x: bounds.midX, y: bounds.midY)
                return source.nativeView.window === self.window
                    && abs(center.x - end.x) < 1 && abs(center.y - end.y) < 1
                    && abs(bounds.width - targetSize.width) < 1 && abs(bounds.height - targetSize.height) < 1
            })
        else {
            finish(error: "Rearranged split page was not restored at its destination"); return false
        }
        let grip = point(
            in: source, x: source.nativeView.bounds.midX + SplitTileControls.gripOffset,
            y: SplitTileControls.centerInset)
        guard await drag(from: grip, to: NSPoint(x: 100, y: 100), preview: { true }),
            await waitFor({ store.visibleTabIDs.count == 3 && !store.visibleTabIDs.contains(ids[0]) }),
            store.tab(ids[0]) != nil
        else {
            finish(error: "Dragging a live tile into the sidebar did not unsplit it"); return false
        }
        guard let original = store.space.activeSplit, let originalFocus = store.space.selectedTabID,
            let root = window.contentView,
            let web = splitDrag.destinations.values.first(where: { $0.split != nil })?.frame
        else {
            finish(error: "The three-pane drag fixture was not ready"); return false
        }
        func windowPoint(x: CGFloat, y: CGFloat) -> NSPoint {
            root.convert(NSPoint(x: x, y: root.isFlipped ? y : root.bounds.height - y), to: nil)
        }
        func findGrip(in view: NSView, for tab: UUID) -> SplitTileControls.Grip? {
            if let grip = view as? SplitTileControls.Grip, grip.tabID == tab { return grip }
            return view.subviews.lazy.compactMap { findGrip(in: $0, for: tab) }.first
        }
        var gripFailure = ""
        func reachableGrip(for tab: UUID) -> NSPoint? {
            guard let grip = findGrip(in: root, for: tab) else { return nil }
            let point = grip.convert(NSPoint(x: grip.bounds.midX, y: grip.bounds.midY), to: nil)
            if let layout = store.space.splitLayout, let index = store.visibleTabIDs.firstIndex(of: tab) {
                let pane = layout.frames(in: web)[index]
                hover(at: windowPoint(x: pane.midX, y: pane.midY))
            }
            let hit = hitTest(point)
            let visible = (grip.superview as? SplitTileControls.ControlStrip)?.acceptsPointer == true
            gripFailure =
                "point=\(point), hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil"), "
                + "interactive=\(visible), key=\(window.isKeyWindow)"
            return hit === grip ? point : nil
        }

        store.applySplit(original.tabIDs, layout: .columns, focus: originalFocus)
        let transitions: [(source: Int, x: CGFloat, y: CGFloat, layout: SplitLayout, slot: Int)] = [
            (1, 0.5, 0.2, .topRow, 0),
            (2, 0.22, 0.5, .leadingColumn, 0),
            (1, 0.5, 0.55, .columns, 1),
            (0, 0.5, 0.79, .bottomRow, 2),
            (0, 0.8, 0.5, .trailingColumn, 2),
            (2, 0.5, 0.5, .columns, 1),
        ]
        for transition in transitions {
            var order = store.visibleTabIDs
            let moving = order.remove(at: transition.source)
            order.insert(moving, at: transition.slot)
            guard await waitFor({ reachableGrip(for: moving) != nil }),
                let grip = reachableGrip(for: moving)
            else {
                let layout = store.space.splitLayout?.rawValue ?? "unknown"
                finish(error: "The \(layout) pane’s grip did not reach slot \(transition.source + 1): \(gripFailure)")
                return false
            }

            let end = windowPoint(x: web.minX + web.width * transition.x, y: web.minY + web.height * transition.y)
            let expected = SplitDropPreview(
                ids: order, layout: transition.layout, frame: transition.layout.frames(in: web)[transition.slot])
            guard await drag(from: grip, to: end, preview: { matchesPreview(expected) }),
                await waitFor({ store.space.splitLayout == transition.layout && store.visibleTabIDs == order }),
                store.space.activeSplit?.id == original.id
            else {
                finish(error: "The \(transition.layout.rawValue) sector did not commit its preview: \(dragStatus)")
                return false
            }
        }
        store.applySplit(original.tabIDs, layout: original.layout, focus: originalFocus)
        checks.append("split-tile-drag-columns")

        func tileButton(for tab: UUID, x: CGFloat, title: String) -> NSButton? {
            guard let grip = reachableGrip(for: tab) else { return nil }
            let location = NSPoint(x: grip.x + x - SplitTileControls.gripOffset, y: grip.y)
            guard let button = hitTest(location) as? NSButton, button.toolTip == title else { return nil }
            return button
        }
        guard let closeID = store.selectedTab?.id,
            await waitFor({ tileButton(for: closeID, x: 24, title: "Close Tile") != nil }),
            let close = tileButton(for: closeID, x: 24, title: "Close Tile")
        else {
            finish(error: "The split close button was not reachable above Chromium"); return false
        }
        close.performClick(nil)
        guard await waitFor({ store.tab(closeID) == nil && store.visibleTabIDs.count == 2 }) else {
            finish(error: "Closing a tile did not preserve the remaining split"); return false
        }
        let pair = store.visibleTabIDs
        guard let group = store.space.activeSplit, group.layout == .sideBySide,
            await waitFor({ reachableGrip(for: pair[0]) != nil }),
            let pairGrip = reachableGrip(for: pair[0])
        else {
            finish(error: "The side-by-side pair was not ready to rearrange"); return false
        }
        let bottom = windowPoint(x: web.minX + web.width * 0.22, y: web.minY + web.height * 0.78)
        let expectedOrder = [pair[1], pair[0]]
        let expectedPreview = SplitDropPreview(
            ids: expectedOrder, layout: .stacked, frame: SplitLayout.stacked.frames(in: web)[1])
        guard await drag(from: pairGrip, to: bottom, preview: { matchesPreview(expectedPreview) }),
            await waitFor({ store.space.splitLayout == .stacked && store.visibleTabIDs == expectedOrder }),
            store.space.activeSplit?.id == group.id
        else {
            finish(error: "Dragging a pane straight down did not preview and commit a stacked split"); return false
        }
        checks.append("split-tile-drag-reorientation")

        guard let detachID = store.selectedTab?.id,
            await waitFor({ tileButton(for: detachID, x: 1, title: "Unsplit Tile") != nil }),
            let unsplit = tileButton(for: detachID, x: 1, title: "Unsplit Tile")
        else {
            finish(error: "The unsplit button was not reachable after the tiles resized"); return false
        }
        unsplit.performClick(nil)
        guard store.space.splitTabIDs == nil, store.tab(detachID) != nil else {
            finish(error: "The Unsplit Tile button did not retain the tab"); return false
        }
        checks.append("split-tile-drag")
        return true
    }

    private func checkSidebarSplitDrops(_ store: AvenStore) async -> Bool {
        guard let anchor = store.selectedTab?.id,
            let moving = store.space.tabs.first(where: { $0.id != anchor && !$0.pinned })?.id
        else {
            finish(error: "Sidebar split fixture is missing a tab"); return false
        }

        func row(_ id: UUID, receiving incoming: UUID) -> CGRect? {
            splitDrag.destinations.values.first { destination in
                let point = CGPoint(x: destination.frame.midX, y: destination.frame.midY)
                // Before Option is held the center of a loose pin offers grouping.
                switch destination.cue?(incoming, point) {
                case .splitRow(let plan): return plan.anchor == id && store.tab(id)?.pinned != true
                case .insertion(_, .pins, _, let group): return group == id && store.tab(id)?.pinned == true
                default: return false
                }
            }?.frame
        }

        func sourceRow(_ id: UUID) -> CGRect? {
            splitDrag.destinations.values.first { destination in
                let point = CGPoint(x: destination.frame.midX, y: destination.frame.minY + 3)
                guard case .insertion(_, _, let before, _) = destination.cue?(anchor, point) else { return false }
                return before == id
            }?.frame
        }

        func sendMouse(_ type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = []) {
            guard let root = window.contentView else { return }
            let local = NSPoint(x: point.x, y: root.isFlipped ? point.y : root.bounds.height - point.y)
            if let event = NSEvent.mouseEvent(
                with: type, location: root.convert(local, to: nil), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            {
                NSApp.sendEvent(event)
            }
        }

        func drop(_ moving: UUID, at fraction: CGFloat, expecting plan: SidebarSplitDrop) async -> Bool {
            // Let the previous split or pin change finish laying out its native gesture targets.
            try? await Task.sleep(for: .milliseconds(300))
            guard await waitFor({ row(anchor, receiving: moving) != nil && sourceRow(moving) != nil }),
                let source = sourceRow(moving), let initialTarget = row(anchor, receiving: moving)
            else {
                finish(error: "Missing \(plan.ids.count)-pane sidebar split source or target"); return false
            }
            activateTestWindow()
            let start = CGPoint(x: source.midX, y: source.midY)
            let step = initialTarget.midY < start.y ? -12.0 : 12.0
            sendMouse(.leftMouseDown, at: start)
            try? await Task.sleep(for: .milliseconds(16))
            sendMouse(.leftMouseDragged, at: CGPoint(x: start.x, y: start.y + step))
            guard await waitFor({ self.splitDrag.tabID == moving }) else {
                sendMouse(.leftMouseUp, at: start)
                finish(error: "A vertical mouse drag did not lift the sidebar tab"); return false
            }
            // A lifted tab stays in its slot. Sample through the layout animation so an
            // unchanged first frame alone cannot satisfy the retained-row check.
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(30))
                guard splitDrag.tabID == moving, row(anchor, receiving: moving) == initialTarget else {
                    sendMouse(.leftMouseUp, at: start)
                    finish(error: "The sidebar split target moved or disappeared during lift"); return false
                }
            }
            let target = initialTarget
            let end = CGPoint(x: target.minX + target.width * fraction, y: target.midY)
            let flags: NSEvent.ModifierFlags = store.tab(anchor)?.pinned == true ? .option : []
            sendMouse(.leftMouseDragged, at: end)
            // The synthetic drag does not change physical key state. Press Option over
            // the pin through the same flagsChanged event the drag session observes.
            func option(_ state: NSEvent.ModifierFlags) {
                if let event = NSEvent.keyEvent(
                    with: .flagsChanged, location: .zero, modifierFlags: state,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 58)
                {
                    NSApp.sendEvent(event)
                }
            }
            if !flags.isEmpty { option(flags) }
            defer {
                if !flags.isEmpty { option([]) }
            }
            guard await waitFor({ self.splitDrag.sidebarSplit == plan }) else {
                sendMouse(.leftMouseUp, at: end, flags: flags)
                finish(error: "Sidebar did not preview the planned \(plan.layout.rawValue) slot at \(fraction)")
                return false
            }
            sendMouse(.leftMouseUp, at: end, flags: flags)
            guard await waitFor({ store.visibleTabIDs == plan.ids && store.space.splitLayout == plan.layout }),
                store.sidebarTabIDs.contains(anchor), !store.sidebarTabIDs.contains(moving)
            else {
                finish(error: "Sidebar drop did not commit the previewed \(plan.layout.rawValue) order")
                return false
            }
            return true
        }

        let leftPair = SidebarSplitDrop(anchor: anchor, ids: [moving, anchor], layout: .sideBySide)
        guard await drop(moving, at: 0.25, expecting: leftPair) else { return false }
        store.closeSplit()
        let previous = row(anchor, receiving: moving)
        store.placeTab(anchor, in: .pins)
        guard await waitFor({ row(anchor, receiving: moving) != previous }) else {
            finish(error: "Pinned split target did not move to the pins section"); return false
        }
        let pair = SidebarSplitDrop(anchor: anchor, ids: [anchor, moving], layout: .sideBySide)
        guard await drop(moving, at: 0.75, expecting: pair) else { return false }
        store.placeTab(anchor, in: .tabs)
        let extra = store.space.standaloneTabs.first(where: { !$0.pinned })?.id
        guard let third = extra ?? store.duplicateTab(anchor),
            let fourth = store.space.standaloneTabs.first(where: { !$0.pinned && $0.id != third })?.id
                ?? store.duplicateTab(anchor)
        else {
            finish(error: "Could not create tabs for the three- and four-pane sidebar drops"); return false
        }
        let trio = SidebarSplitDrop(anchor: anchor, ids: [anchor, third, moving], layout: .columns)
        let grid = SidebarSplitDrop(anchor: anchor, ids: [anchor, third, fourth, moving], layout: .grid)
        guard await drop(third, at: 0.5, expecting: trio), await drop(fourth, at: 0.625, expecting: grid),
            let split = store.space.activeSplit
        else { return false }
        store.dissolveSplit(split.id, inSpace: store.space.id)
        store.selectTab(anchor)
        checks.append("split-sidebar-row-drops")

        for layout in [SplitLayout.sideBySide, .stacked] {
            guard await waitFor({ row(moving, receiving: anchor) != nil }),
                let source = row(moving, receiving: anchor),
                let web = splitDrag.destinations.values.first(where: { $0.split != nil })?.frame
            else {
                finish(error: "Sidebar or web drop target is missing"); return false
            }
            let start = CGPoint(x: source.midX, y: source.midY)
            let end =
                layout == .sideBySide
                ? CGPoint(x: web.minX + 24, y: web.midY)
                : CGPoint(x: web.midX, y: web.minY + 24)
            splitDrag.update(moving, at: end, startingAt: start, sourceFrame: source)
            guard let preview = splitDrag.splitPreview, preview.layout == layout,
                await waitFor({ store.pages[moving]?.nativeView.window === self.window })
            else {
                finish(error: "Web area did not preview \(layout.rawValue) from the sidebar"); return false
            }
            splitDrag.finish()
            guard
                await waitFor({
                    store.space.splitLayout == layout && store.visibleTabIDs == preview.ids
                        && store.pages[moving]?.nativeView.window === self.window
                })
            else {
                finish(error: "Web area did not commit the previewed \(layout.rawValue)"); return false
            }
            store.closeSplit()
        }
        checks.append("split-sidebar-web-orientations")
        return true
    }

    private func checkTabMedia(store: AvenStore, page: AVPage) async -> Bool {
        func fail(_ message: String) -> Bool { finish(error: message); return false }
        page.load(fixture.appendingPathComponent("tab-media"))
        guard await waitFor({ page.title == "tab-media-ready" && !page.loading }) else {
            return fail("Decorative video did not autoplay in the media fixture")
        }
        guard page.mediaKind == .none, !page.mediaPlaying else {
            return fail("Decorative autoplay video exposed sidebar media controls")
        }
        guard await clickWebPage(page, x: 253, y: 28),
            await waitFor({ page.title == "effect-playing" || page.title == "effect-ended" }),
            page.mediaKind == .none, store.mediaTabs.isEmpty
        else { return fail("A notification sound exposed sidebar media controls") }
        page.perform(.pictureInPicture)
        store.addSpace(name: "Incidental Media Away", profileID: store.space.profileID)
        guard await waitFor({ page.nativeView.isHiddenOrHasHiddenAncestor && page.title == "effect-ended" }),
            page.mediaKind == .none, !page.pictureInPicture
        else { return fail("Incidental media triggered PiP or left stale controls") }
        store.pageRequestedActivation(page.identifier)
        guard await waitFor({ page.nativeView.window === self.window && !page.nativeView.isHiddenOrHasHiddenAncestor })
        else { return fail("Could not return to the incidental media fixture") }
        checks.append("tab-incidental-pip-excluded")
        checks.append("tab-incidental-audio-excluded")
        guard await clickWebPage(page, x: 43, y: 28),
            await waitFor({
                page.mediaKind == .audio && page.mediaPlaying && page.canTogglePlayback && page.canGoToNextTrack
                    && page.canGoToPreviousTrack
            })
        else { return fail("Audio tab did not expose playback controls") }
        let id = UUID(uuidString: page.identifier)!
        store.toggleMute(id)
        guard page.audioMuted, page.mediaKind == .audio else { return fail("Muting hid the audio tab controls") }
        page.perform(.togglePlayback)
        guard await waitFor({ !page.mediaPlaying && page.title == "audio-paused" }), page.mediaKind == .audio,
            page.canTogglePlayback
        else { return fail("Paused audio lost its resume control") }
        page.perform(.togglePlayback)
        guard await waitFor({ page.mediaKind == .audio && page.mediaPlaying && page.title == "audio-playing" }) else {
            return fail(
                "Audio did not resume: title=\(page.title), kind=\(page.mediaKind.rawValue), playing=\(page.mediaPlaying)"
            )
        }
        page.perform(.nextTrack)
        guard await waitFor({ page.title == "next-1" }) else {
            return fail("Next Track did not reach the page's media session")
        }
        page.perform(.previousTrack)
        guard await waitFor({ page.title == "previous-1" }) else {
            return fail("Previous Track did not reach the page's media session")
        }
        store.toggleMute(id)
        checks.append("tab-audio-controls")
        guard await clickWebPage(page, x: 113, y: 28),
            await waitFor({ page.title == "video-muted" && page.mediaKind == .none && store.mediaTabs.isEmpty })
        else { return fail("A click on a muted video exposed playback controls") }
        guard await clickWebPage(page, x: 113, y: 28),
            await waitFor({ page.title == "video-playing" && page.mediaKind == .video })
        else {
            return fail(
                "Video controls were unavailable: title=\(page.title), kind=\(page.mediaKind.rawValue), "
                    + "viewport=\(page.screenshotViewport), window=\(window.frame)")
        }
        guard await clickWebPage(page, x: 113, y: 28),
            await waitFor({ page.title == "video-muted" && page.mediaKind == .none && store.mediaTabs.isEmpty })
        else { return fail("Muting the player left stale playback controls") }
        guard await clickWebPage(page, x: 113, y: 28),
            await waitFor({ page.title == "video-playing" && page.mediaKind == .video })
        else { return fail("Unmuting the player did not restore playback controls") }
        checks.append("tab-video-controls")
        guard await clickWebPage(page, x: 183, y: 28),
            await waitFor({ page.title == "media-removed" && page.mediaKind == .none })
        else {
            return fail("Removed players left stale media controls")
        }
        page.load(fixture.appendingPathComponent("next"))
        guard await waitFor({ !page.loading && page.title.hasPrefix("next-") }), page.mediaKind == .none else {
            return fail("Navigation retained media controls")
        }
        checks.append("tab-media-lifecycle")
        return true
    }

    private func checkPictureInPicture(store: AvenStore, page: AVPage, verifyDevices: Bool = true) async -> Bool {
        func fail(_ message: String) -> Bool { finish(error: message); return false }
        func click(_ x: CGFloat, _ y: CGFloat, in content: NSView? = nil) {
            let view = content ?? page.nativeView
            guard let host = view.window else { return }
            let point = view.convert(
                NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                {
                    host.sendEvent(event)
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        page.load(fixture.appendingPathComponent("pip"))
        guard await waitFor({ page.title == "pip-ready" && !page.loading }) else {
            return fail("PiP fixture did not load")
        }
        click(50, 30)
        guard await waitFor({ page.title == "video-playing" }) else {
            return fail(
                "PiP fixture did not start video: title=\(page.title), active=\(NSApp.isActive), key=\(NSApp.keyWindow?.title ?? "nil"), frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")"
            )
        }
        page.perform(.pictureInPicture)
        func videoPopup() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && $0 !== window && $0.level == .floating }
        }
        func keepsScreenGap(_ popup: NSWindow) -> Bool {
            guard let area = popup.screen?.visibleFrame else { return false }
            return area.insetBy(dx: 19, dy: 19).contains(popup.frame)
        }
        func hasRoundedCorners(_ popup: NSWindow) -> Bool {
            guard let layer = popup.contentView?.layer else { return false }
            return !popup.isOpaque && layer.masksToBounds && layer.cornerRadius > 0
        }
        func clickVideoControl(_ popup: NSWindow, at point: NSPoint) async {
            func send(_ type: NSEvent.EventType) {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: popup.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                {
                    if type == .mouseMoved {
                        popup.contentView?.mouseMoved(with: event)
                    } else {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            }
            send(.mouseMoved)
            try? await Task.sleep(for: .milliseconds(300))
            send(.mouseMoved)
            send(.leftMouseDown)
            send(.leftMouseUp)
        }
        func checkSizeToggle(_ popup: NSWindow, click: () async -> Void) async -> Bool {
            func matches(_ size: NSSize) -> Bool {
                abs(popup.frame.width - size.width) <= 1 && abs(popup.frame.height - size.height) <= 1
            }
            let compact = popup.frame.size
            var expanded: NSSize?
            for _ in 0..<2 {
                await click()
                guard
                    await waitFor({ popup.frame.width > compact.width + 1 && popup.frame.height > compact.height + 1 })
                else { return false }
                try? await Task.sleep(for: .milliseconds(200))
                if let expanded, !matches(expanded) { return false }
                expanded = popup.frame.size
                await click()
                guard await waitFor({ matches(compact) }) else { return false }
                try? await Task.sleep(for: .milliseconds(200))
                guard matches(compact) else { return false }
            }
            return true
        }
        guard await waitFor({ page.pictureInPicture && videoPopup() != nil }), let videoWindow = videoPopup(),
            !videoWindow.styleMask.contains(.titled)
        else { return fail("Video PiP did not open as a borderless floating window") }
        guard videoWindow.accessibilitySubrole() == .systemFloatingWindow,
            videoWindow.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary])
        else { return fail("Video PiP was exposed as a managed workspace window") }
        guard hasRoundedCorners(videoWindow) else { return fail("Video PiP corners were not clipped") }
        guard await waitFor({ keepsScreenGap(videoWindow) }) else { return fail("Video PiP overlaps the screen gap") }
        checks.append("video-pip")
        guard
            await checkSizeToggle(
                videoWindow,
                click: {
                    await clickVideoControl(videoWindow, at: NSPoint(x: 22, y: videoWindow.frame.height - 20))
                })
        else { return fail("Video PiP did not toggle between its original and enlarged sizes") }
        checks.append("video-pip-size-toggle")
        await clickVideoControl(
            videoWindow, at: NSPoint(x: videoWindow.frame.width - 24, y: videoWindow.frame.height - 20))
        guard await waitFor({ !page.pictureInPicture && page.title == "video-paused" }) else {
            return fail(
                "Video PiP close did not pause playback (popup open: \(page.pictureInPicture), page: \(page.title))")
        }
        checks.append("video-pip-close-pauses")
        _ = await clickWebPage(page, x: 50, y: 30)
        guard await waitFor({ page.title == "video-playing" }) else { return fail("The video did not resume") }
        let tab = UUID(uuidString: page.identifier)!, sourceSpace = store.space.id
        store.addSpace(name: "PiP Away", profileID: store.space.profileID)
        guard await waitFor({ page.pictureInPicture && videoPopup() != nil }), let awayVideo = videoPopup() else {
            return fail("Switching Spaces did not open automatic video PiP")
        }
        checks.append("automatic-video-pip")
        await clickVideoControl(awayVideo, at: NSPoint(x: awayVideo.frame.width - 52, y: awayVideo.frame.height - 20))
        guard await waitFor({ !page.pictureInPicture && page.nativeView.window === self.window }),
            store.space.id == sourceSpace, store.selectedTab?.id == tab
        else {
            return fail("PiP return did not select the source Space and live tab")
        }
        checks.append("pip-return-to-space")
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
            finder.activate(options: [])
        else { return fail("Could not switch applications for automatic PiP") }
        guard await waitFor({ finder.isActive && !NSApp.isActive && page.pictureInPicture && videoPopup() != nil }),
            let backgroundVideo = videoPopup(), let screen = backgroundVideo.screen
        else {
            return fail("Leaving Aven did not open automatic video PiP")
        }
        let focusRequest = store.focusBrowserRequest
        let playbackControl = NSPoint(x: backgroundVideo.frame.width / 2, y: 40)
        await clickVideoControl(backgroundVideo, at: playbackControl)
        guard await waitFor({ page.title == "video-paused" }), finder.isActive, !window.isKeyWindow,
            page.pictureInPicture, store.focusBrowserRequest == focusRequest
        else {
            return fail(
                "PiP pause changed focus or failed: active=\(NSApp.isActive), sourceKey=\(window.isKeyWindow), "
                    + "popupKey=\(backgroundVideo.isKeyWindow), pip=\(page.pictureInPicture), title=\(page.title), "
                    + "finder=\(finder.isActive), focusRequests=\(focusRequest)→\(store.focusBrowserRequest)")
        }
        let dockedOrigin = backgroundVideo.frame.origin
        backgroundVideo.setFrameOrigin(NSPoint(x: screen.frame.maxX - 20, y: dockedOrigin.y))
        try? await Task.sleep(for: .milliseconds(600))
        guard finder.isActive, !window.isKeyWindow, page.pictureInPicture,
            store.focusBrowserRequest == focusRequest
        else { return fail("Moving the PiP window partly offscreen activated its source tab") }
        backgroundVideo.setFrameOrigin(dockedOrigin)
        await clickVideoControl(backgroundVideo, at: playbackControl)
        guard await waitFor({ page.mediaPlaying }), finder.isActive, page.pictureInPicture else {
            return fail("PiP playback did not resume independently of the main window")
        }
        checks.append("pip-interaction-keeps-focus")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard await waitFor({ NSApp.isActive && !page.pictureInPicture }) else {
            return fail(
                "Returning to Aven did not dismiss automatic PiP: active=\(NSApp.isActive), pip=\(page.pictureInPicture), minimized=\(window.isMiniaturized), visible=\(!page.nativeView.isHiddenOrHasHiddenAncestor), host=\(page.nativeView.window?.title ?? "nil"), key=\(NSApp.keyWindow?.title ?? "nil"), frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")"
            )
        }
        checks.append("automatic-app-video-pip")
        page.audioMuted = true
        store.addSpace(name: "Muted Video Away", profileID: store.space.profileID)
        guard await waitFor({ page.nativeView.isHiddenOrHasHiddenAncestor }),
            !(await waitFor({ page.pictureInPicture }, iterations: 15)), page.mediaKind == .video
        else { return fail("Tab mute must prevent automatic PiP and retain the Unmute control") }
        store.pageRequestedActivation(page.identifier)
        guard await waitFor({ page.nativeView.window === self.window && !page.nativeView.isHiddenOrHasHiddenAncestor })
        else { return fail("Muted video did not return to its tab") }
        page.audioMuted = false
        checks.append("muted-video-pip-excluded")
        click(170, 30)
        guard await waitFor({ page.pictureInPicture && page.title == "document-open" }) else {
            return fail("Document PiP did not open")
        }
        page.perform(.exitPictureInPicture)
        guard await waitFor({ !page.pictureInPicture && page.title == "document-closed" }) else {
            return fail("Document PiP did not notify its opener on close")
        }
        checks.append("document-pip")
        return await checkMeetingPictureInPicture(store: store, page: page, verifyDevices: verifyDevices)
    }

    private func checkMeetingPictureInPicture(store: AvenStore, page: AVPage, verifyDevices: Bool = true) async -> Bool
    {
        func fail(_ message: String) -> Bool { finish(error: message); return false }
        func videoPopup() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && $0 !== window && $0.level == .floating }
        }
        func click(_ x: CGFloat, _ y: CGFloat, in content: NSView? = nil, activateHost: Bool = true) async {
            let view = content ?? page.nativeView
            guard let host = view.window else { return }
            if activateHost {
                NSApp.activate(ignoringOtherApps: true)
                host.makeKeyAndOrderFront(nil)
                guard
                    await waitFor({
                        NSApp.isActive && host.isKeyWindow && view.window === host && !view.isHiddenOrHasHiddenAncestor
                    })
                else { return }
            }
            let point = view.convert(
                NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        page.load(fixture.appendingPathComponent("pip"))
        guard await waitFor({ page.title == "pip-ready" && !page.loading }) else {
            return fail("Meeting PiP fixture did not load")
        }
        let tab = UUID(uuidString: page.identifier)!, sourceSpace = store.space.id
        window.ignoresMouseEvents = false
        activateTestWindow()
        page.focus()
        guard
            await waitFor({
                guard let responder = self.window.firstResponder as? NSView else { return false }
                return responder === page.nativeView || responder.isDescendant(of: page.nativeView)
            })
        else { return fail("The source renderer did not regain focus after Document PiP") }
        // Stay below the window's draggable top strip when the page fills its host.
        await click(290, 45)
        guard await waitFor({ page.meeting && page.title == "meeting-connected" })
        else {
            return fail("Media Session meeting was not detected: title=\(page.title), meeting=\(page.meeting)")
        }
        guard await waitFor({ page.canFloatMeeting }) else { return fail("The meeting PiP handler was not exposed") }
        await click(290, 85)
        guard await waitFor({ !page.canFloatMeeting }) else { return fail("Removed PiP handler stayed available") }
        page.perform(.pictureInPicture)
        store.commandBarEditsCurrentTab = false
        store.navigate(fixture.appendingPathComponent("next").absoluteString)
        try? await Task.sleep(for: .milliseconds(700))
        guard !page.pictureInPicture, page.meeting, videoPopup() == nil else {
            return fail("An unsupported meeting was floated or treated as a media player")
        }
        guard store.mediaTabs.allSatisfy({ $0.id != tab }) else {
            return fail("The meeting appeared in sidebar playback controls")
        }
        checks.append("meeting-pip-unsupported")
        store.pageRequestedActivation(page.identifier)
        guard await waitFor({ page.nativeView.window === self.window && !page.nativeView.isHiddenOrHasHiddenAncestor })
        else { return fail("The unsupported meeting did not keep its source page") }
        await click(290, 85)
        guard await waitFor({ page.canFloatMeeting }) else {
            return fail("The restored PiP handler was not exposed: title=\(page.title), meeting=\(page.meeting)")
        }
        guard store.placeTab(tab, in: .essentials) else { return fail("Could not pin the meeting as an Essential") }
        store.commandBarEditsCurrentTab = false
        store.navigate(fixture.appendingPathComponent("next").absoluteString)
        guard await waitFor({ page.pictureInPicture && page.title == "meeting-auto-pip" }),
            let panel = videoPopup(), page.nativeView.window !== panel
        else { return fail("The service's compact Document PiP did not open independently of its source") }
        guard panel.accessibilitySubrole() == .systemFloatingWindow,
            panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary])
        else { return fail("Meeting PiP was exposed as a managed workspace window") }
        func documentView(_ view: NSView) -> NSView? {
            if NSStringFromClass(type(of: view)).contains("RenderWidgetHostViewCocoa") { return view }
            return view.subviews.lazy.compactMap { documentView($0) }.first
        }
        guard let document = panel.contentView.flatMap({ documentView($0) }) else {
            return fail("The meeting Document PiP has no interactive Chromium view")
        }
        panel.makeKeyAndOrderFront(nil)
        guard await waitFor({ panel.isKeyWindow }) else { return fail("The compact meeting did not accept focus") }
        let compactSize = panel.frame.size
        guard let chrome = panel.contentView else { return fail("Meeting PiP has no window controls") }
        await click(chrome.bounds.width - 60, 17, in: chrome)
        guard await waitFor({ panel.frame.width > compactSize.width && panel.frame.height > compactSize.height }),
            panel.frame.width <= panel.maxSize.width + 1, panel.frame.height <= panel.maxSize.height + 1
        else { return fail("Meeting PiP's expand control did not respect its size limits") }
        await click(chrome.bounds.width - 60, 17, in: chrome)
        guard
            await waitFor({
                abs(panel.frame.width - compactSize.width) <= 1 && abs(panel.frame.height - compactSize.height) <= 1
            })
        else { return fail("Meeting PiP's restore control did not restore its original size") }
        checks.append("meeting-pip-size-toggle")
        panel.setContentSize(NSSize(width: 720, height: 520))
        guard await waitFor({ document.bounds.width >= 700 }) else {
            return fail("Meeting Document PiP did not resize")
        }
        await click(60, 180, in: document)
        let viewport =
            "meeting-viewport:\(Int(document.bounds.width.rounded())):\(Int(document.bounds.height.rounded()))"
        guard await waitFor({ page.title == viewport }) else {
            return fail(
                "The compact meeting viewport did not follow its own window: \(page.title), expected \(viewport)")
        }
        checks.append("meeting-pip-resize")
        await click(220, 240, in: document)
        guard await waitFor({ page.title == "meeting-grid:1" }) else {
            return fail("The compact meeting's next-participants control failed")
        }
        await click(60, 240, in: document)
        guard await waitFor({ page.title == "meeting-grid:0" }) else {
            return fail("The compact meeting's previous-participants control failed")
        }
        checks.append("meeting-pip-participant-navigation")
        await click(60, 130, in: document)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: "x", charactersIgnoringModifiers: "x",
                isARepeat: false, keyCode: 7)
            {
                NSApp.postEvent(event, atStart: false)
            }
        }
        guard await waitFor({ page.title == "chat-x" }) else { return fail("Chat was not interactive in meeting PiP") }
        checks.append("meeting-pip-chat")
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        else { return fail("Finder is unavailable for the floating link focus check") }
        for (x, path, minimize) in [(CGFloat(60), "tab-opener-child", false), (CGFloat(210), "tab-opener-next", true)] {
            if minimize { window.miniaturize(nil) }
            // Do not race Finder activation against minimization or a pending chat focus change.
            guard
                await waitFor({ self.window.isMiniaturized == minimize && panel.isVisible && document.window === panel }
                )
            else { return fail("Meeting window did not reach its expected state before switching apps") }
            try? await Task.sleep(for: .milliseconds(700))
            guard finder.activate(options: []),
                await waitFor({
                    finder.isActive && !NSApp.isActive && !self.window.isKeyWindow
                        && self.window.isMiniaturized == minimize && panel.isVisible && document.window === panel
                })
            else {
                return fail(
                    "Meeting focus handoff failed: minimized=\(self.window.isMiniaturized), expected=\(minimize), "
                        + "Finder active=\(finder.isActive), Aven active=\(NSApp.isActive), panel visible=\(panel.isVisible)"
                )
            }
            let existing = Set(store.space.tabs.map(\.id))
            let focus = store.focusBrowserRequest
            // The link itself must activate Aven. Do not focus the PiP panel on the fixture's behalf.
            await click(x, 80, in: document, activateHost: false)
            guard
                await waitFor({
                    guard let selected = store.selectedTab else { return false }
                    return !existing.contains(selected.id) && !selected.pinned && store.space.id == sourceSpace
                        && store.selectedPage?.url == self.fixture.appendingPathComponent(path)
                        && store.focusBrowserRequest > focus && NSApp.isActive && self.window.isKeyWindow
                        && !self.window.isMiniaturized && self.window.isOnActiveSpace
                }),
                page.pictureInPicture, page.meeting, store.tab(tab)?.isEssential == true
            else { return fail("The floating chat link did not bring its new tab and browser window forward") }
        }
        checks.append("meeting-pip-links")
        guard store.placeTab(tab, in: .tabs, inSpace: sourceSpace) else { return fail("Could not unpin the meeting") }
        await click(60, 30, in: document)
        guard await waitFor({ page.title == "meeting-muted" }) else {
            return fail("The service's microphone control failed")
        }
        await click(220, 180, in: document)
        guard await waitFor({ !page.pictureInPicture && page.nativeView.window === self.window }),
            store.space.id == sourceSpace, store.selectedTab?.id == tab, page.meeting
        else { return fail("The service's return action did not restore its source meeting") }
        store.addSpace(name: "Meeting Close Away", profileID: store.space.profileID)
        guard await waitFor({ page.pictureInPicture }), let closingPanel = videoPopup() else {
            return fail("Meeting Document PiP did not reopen after returning to its tab")
        }
        closingPanel.close()
        guard await waitFor({ !page.pictureInPicture }), page.meeting else {
            return fail(
                "Meeting close state: pip=\(page.pictureInPicture), meeting=\(page.meeting), title=\(page.title)")
        }
        try? await Task.sleep(for: .milliseconds(700))
        guard !page.pictureInPicture else { return fail("Dismissed PiP reopened while still away") }
        checks.append("pip-dismissal")
        store.pageRequestedActivation(page.identifier)
        guard await waitFor({ page.nativeView.window === self.window && !page.nativeView.isHiddenOrHasHiddenAncestor })
        else { return fail("The meeting did not return to its source tab") }
        page.perform(.pictureInPicture)
        guard await waitFor({ page.pictureInPicture && page.title == "meeting-manual-pip-1" }) else {
            return fail("Manual meeting PiP did not invoke the service's user-action handler")
        }
        store.commandBarEditsCurrentTab = false
        store.navigate(fixture.appendingPathComponent("next").absoluteString)
        guard await waitFor({ store.selectedPage?.identifier != page.identifier }) else {
            return fail("Meeting fixture did not show its other tab")
        }
        store.selectTab(tab)
        guard await waitFor({ page.nativeView.window === self.window && page.pictureInPicture }) else {
            return fail("Tab switching detached the source page or dismissed manual Document PiP")
        }
        page.accessLocked = true
        guard await waitFor({ !page.pictureInPicture && page.nativeView.isHiddenOrHasHiddenAncestor }) else {
            return fail("Locking the source left the meeting Document PiP exposed")
        }
        page.accessLocked = false
        page.setVisible(true)
        page.perform(.pictureInPicture)
        // Wait for the new document's handlers, not the stale title from before the lock.
        guard await waitFor({ page.pictureInPicture && page.title == "meeting-manual-pip-2" }),
            let endingPanel = videoPopup(),
            let endingDocument = endingPanel.contentView.flatMap({ documentView($0) })
        else { return fail("Meeting Document PiP did not reopen after source unlock") }
        checks.append("meeting-pip-lock")
        await click(180, 30, in: endingDocument)
        guard await waitFor({ !page.meeting && !page.pictureInPicture && page.title == "meeting-ended" }) else {
            return fail("The service's hang-up action did not end the call and close its PiP")
        }
        checks.append("meeting-pip")
        if !verifyDevices { return true }
        activateTestWindow()
        await click(410, 30)
        guard await waitFor({ self.permissionButton("Allow This Time") != nil }),
            page.permissionRequest?.message.localizedCaseInsensitiveContains("camera") == true
                || page.permissionRequest?.message.localizedCaseInsensitiveContains("microphone") == true,
            window.attachedSheet == nil
        else { return fail("Camera and microphone request did not show a permission bubble: \(page.title)") }
        var allowedRequests = Set<ObjectIdentifier>()
        for _ in 0..<80 {
            if page.title == "capture-ready" { break }
            if let request = page.permissionRequest, let action = permissionButton("Allow This Time"),
                allowedRequests.insert(ObjectIdentifier(request)).inserted
            {
                action.performClick(nil)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard page.title == "capture-ready" else {
            return fail("Approved fake camera and microphone request failed: \(page.title)")
        }
        guard !page.meeting else { return fail("Device capture alone was mistaken for a meeting") }
        func currentCapture() -> DeviceCapture? {
            store.deviceCaptures.first { $0.id == tab && $0.camera && $0.microphone }
        }
        guard await waitFor({ currentCapture() != nil }) else {
            return fail("The active camera and microphone did not appear together")
        }
        await click(410, 85)
        guard
            await waitFor({
                page.title == "capture-stopped" && !store.deviceCaptures.contains { $0.id == tab }
            })
        else {
            return fail("The fake media devices were not released")
        }
        // The site hangs up but deliberately keeps its local preview stream.
        await click(410, 30)
        guard await waitFor({ page.title == "capture-ready" && currentCapture() != nil }) else {
            return fail("Could not reopen the fake devices")
        }
        await click(290, 45)
        guard await waitFor({ page.meeting && page.title == "meeting-connected" }) else {
            return fail("Could not join with the fake devices")
        }
        await click(180, 85)
        guard await waitFor({ !page.meeting && page.title == "meeting-ended" }), let source = currentCapture() else {
            return fail("Hang-up hid a still-active capture")
        }
        store.stopCapture(source)
        guard
            await waitFor({
                page.title == "capture-ended" && !store.deviceCaptures.contains { $0.id == tab }
            })
        else {
            return fail("Browser Stop did not end both tracks and remove their indicator")
        }
        checks.append("media-device-permission")
        var otherOrigin = URLComponents(url: fixture.appendingPathComponent("pip"), resolvingAgainstBaseURL: false)!
        otherOrigin.host = "localhost"
        page.load(otherOrigin.url!)
        guard await waitFor({ page.title == "pip-ready" && !page.loading }) else {
            return fail("Permission isolation fixture did not load")
        }
        await click(410, 30)
        guard await waitFor({ self.permissionButton("Don't Allow") != nil }),
            let deny = permissionButton("Don't Allow"), page.permissionRequest?.origin.contains("localhost") == true
        else { return fail("A different origin inherited device access without permission") }
        deny.performClick(nil)
        guard await waitFor({ page.title.hasPrefix("capture-error:NotAllowedError") }) else {
            return fail("Denied device permission was not enforced: \(page.title)")
        }
        checks.append("media-device-denial")
        return true
    }

    private func buttons(_ view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons($0) }
    }

    private func permissionButton(_ title: String) -> NSButton? {
        buttons(window.contentView).first { $0.title == title && !$0.isHiddenOrHasHiddenAncestor }
    }

    private func checkSitePermissions(store: AvenStore, page: AVPage) async -> Bool {
        func fail(_ message: String) -> Bool { finish(error: message); return false }
        let position = store.sidebarPosition
        let wasPinned = store.sidebarVisible
        store.setSidebarPosition(.right)
        if wasPinned { store.toggleSidebar() }
        defer {
            store.setSidebarPosition(position)
            if wasPinned { store.toggleSidebar() }
        }

        let url = fixture.appendingPathComponent("permissions")
        page.load(url)
        guard await waitFor({ page.title == "permissions-ready" && !page.loading }) else {
            return fail("Location permission fixture did not load")
        }
        guard await clickWebPage(page, x: 50, y: 30) else {
            return fail("Could not click the location request in the fixture")
        }
        guard
            await waitFor({ self.permissionButton("Don't Allow") != nil }),
            let request = page.permissionRequest,
            request.message.localizedCaseInsensitiveContains("location"), window.attachedSheet == nil
        else {
            let visibleButtons = buttons(window.contentView).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.title)
            let region = (window as? AvenPopoverWindow)?.popoverRegion
            return fail(
                "Location bubble missing with right sidebar hidden. Page: \(page.title), "
                    + "request: \(page.permissionRequest != nil), quiet: \(page.permissionRequest?.quiet == true), "
                    + "region: \(region?.bounds.debugDescription ?? "none"), buttons: \(visibleButtons)")
        }

        page.load(fixture.appendingPathComponent("next"))
        guard
            await waitFor({
                page.title.hasPrefix("next-") && page.permissionRequest == nil
                    && self.permissionButton("Don't Allow") == nil
            })
        else { return fail("The previous site's permission bubble survived navigation") }
        request.respond(.allow)

        page.load(url)
        guard await waitFor({ page.title == "permissions-ready" && !page.loading }),
            await clickWebPage(page, x: 50, y: 30),
            await waitFor({ self.permissionButton("Don't Allow") != nil }),
            let deny = permissionButton("Don't Allow")
        else { return fail("The canceled location request prevented a fresh permission prompt") }
        deny.performClick(nil)
        // Wait for the location panel to retire before looking for the notification panel's Allow button.
        guard
            await waitFor({
                page.title == "location-error-1" && page.permissionRequest == nil
                    && self.permissionButton("Allow") == nil
            }),
            await clickWebPage(page, x: 50, y: 85),
            await waitFor({ self.permissionButton("Allow") != nil }),
            let allow = permissionButton("Allow"), page.permissionRequest?.allowsOnce == false
        else { return fail("Location denial or notification request failed: \(page.title)") }
        allow.performClick(nil)
        guard await waitFor({ page.title == "notifications-granted" && page.permissionRequest == nil }) else {
            return fail("Notification permission was not granted: \(page.title)")
        }
        checks.append("site-permission-bubble")
        return true
    }

    func sendShortcut(
        _ binding: ShortcutBinding, keyCode: UInt16, repeatKey: Bool = false, in target: NSWindow? = nil
    ) async -> Bool {
        let target = target ?? window
        if !target.isKeyWindow || !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            target.makeKeyAndOrderFront(nil)
        }
        guard await waitFor({ NSApp.isActive && NSApp.keyWindow === target }) else { return false }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: binding.flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: target.windowNumber, context: nil, characters: binding.key,
                    charactersIgnoringModifiers: binding.key, isARepeat: repeatKey, keyCode: keyCode)
            else { return false }
            NSApp.sendEvent(event)
        }
        return true
    }

    private func checkQuickView(_ coordinator: GlanceCoordinator, source: AVPage, store: AvenStore) async -> Bool {
        // Measure the preview against a source viewport that fills the browsing area.
        let restoreDeveloperMode = store.developerMode
        if restoreDeveloperMode { store.performCommand(.developerMode) }
        func fail(_ message: String) -> Bool { finish(error: message); return false }
        func escape(repeatKey: Bool = false) async -> Bool {
            await sendShortcut(.escape, keyCode: 53, repeatKey: repeatKey)
        }
        func ready() async -> Bool {
            var restoredFocus = false
            return await waitFor {
                guard let session = coordinator.quickView, let page = session.page,
                    page.title == "quick-view-ready", !page.loading, session.contentRevealed,
                    page.nativeView.window === self.window
                else { return false }
                if NSApp.keyWindow !== self.window, !restoredFocus {
                    restoredFocus = true
                    self.activateTestWindow()
                }
                guard NSApp.keyWindow === self.window, let responder = self.window.firstResponder as? NSView else {
                    return false
                }
                return responder === page.nativeView || responder.isDescendant(of: page.nativeView)
            }
        }
        source.load(fixture.appendingPathComponent("quick-view-links"))
        guard await waitFor({ source.title == "quick-view-links" && !source.loading }) else {
            return fail("Quick View source links did not load")
        }
        guard await clickWebPage(source, x: 80, y: 30, flags: .shift) else {
            return fail("Quick View source link was not hittable")
        }
        guard await ready(), let preview = coordinator.quickView?.page else {
            return fail(
                "Shift-click did not open Quick View: source=\(source.title), preview=\(coordinator.quickView?.page?.title ?? "nil"), revealed=\(coordinator.quickView?.contentRevealed ?? false), active=\(NSApp.isActive), key=\(NSApp.keyWindow === window)"
            )
        }
        guard
            await waitFor({
                abs(preview.nativeView.bounds.width / source.nativeView.bounds.width - 0.75) < 0.015
                    && abs(preview.nativeView.bounds.height / source.nativeView.bounds.height - 0.95) < 0.015
                    && abs((source.nativeView.superview?.alphaValue ?? 1) - 0.6) < 0.01
                    && source.nativeView.superview?.layer?.masksToBounds == true
                    // BrowserPane clips the whole source including its header. Only the preview rounds its host.
                    && source.nativeView.superview?.layer?.cornerRadius == 0
                    && preview.nativeView.superview?.layer?.masksToBounds == true
                    && preview.nativeView.superview?.layer?.cornerRadius == BrowserShape.cornerRadius
            })
        else {
            return fail(
                "Quick View layout or clipping changed: preview=\(preview.nativeView.bounds), source=\(source.nativeView.bounds), "
                    + "radii=\(preview.nativeView.superview?.layer?.cornerRadius ?? -1),\(source.nativeView.superview?.layer?.cornerRadius ?? -1)"
            )
        }
        checks.append("quick-view-layout")
        let originalSessions = Set(coordinator.sessions.keys)
        let originalTabs = store.space.tabs.map(\.id)
        guard await clickWebPage(preview, x: 80, y: 160),
            await waitFor({
                coordinator.quickView?.page === preview && preview.title == "quick-view-child"
                    && !preview.loading && preview.canGoBack
            }),
            Set(coordinator.sessions.keys) == originalSessions, store.space.tabs.map(\.id) == originalTabs,
            store.selectedPage === source, source.title == "quick-view-links"
        else { return fail("A new-tab link escaped Quick View or lost its history") }
        guard coordinator.perform(.back), await ready(), coordinator.quickView?.page === preview else {
            return fail("Back did not restore the preceding page inside Quick View")
        }
        checks.append("quick-view-new-tab-link")
        guard await escape(), await waitFor({ coordinator.quickView == nil }), source.title == "quick-view-links" else {
            return fail(
                "Quick View Escape lost the source page: overlay=\(coordinator.quickView?.id.uuidString ?? "nil"), active=\(coordinator.activeSession?.id.uuidString ?? "nil"), source=\(source.title), URL=\(source.url?.absoluteString ?? "nil"), key=\(NSApp.keyWindow?.title ?? "nil")"
            )
        }
        guard let sourceID = UUID(uuidString: source.identifier) else {
            return fail("Quick View source identity is invalid")
        }
        store.togglePin(sourceID)
        guard await clickWebPage(source, x: 80, y: 30), await waitFor({ source.title == "quick-view-ready" }),
            coordinator.quickView == nil
        else {
            return fail("An ordinary pinned link was incorrectly previewed")
        }
        source.load(fixture.appendingPathComponent("quick-view-links"))
        guard await waitFor({ source.title == "quick-view-links" && !source.loading }) else {
            return fail("Pinned links fixture did not reload")
        }
        guard await clickWebPage(source, x: 80, y: 80), await ready(), let session = coordinator.quickView,
            let live = session.page
        else {
            return fail(
                "Pinned target=_blank did not open same-site Quick View: source=\(source.title), preview=\(coordinator.quickView?.page?.title ?? "nil"), active=\(NSApp.isActive), key=\(NSApp.keyWindow?.title ?? "nil"), frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")"
            )
        }
        live.focus()
        guard await escape(), await waitFor({ live.title == "quick-view-captured" && session.closeHighlighted }),
            coordinator.quickView === session
        else {
            return fail(
                "Page-captured Escape did not highlight Close and preserve Quick View: title=\(live.title), highlighted=\(session.closeHighlighted), sameOverlay=\(coordinator.quickView === session), active=\(coordinator.activeSession?.id.uuidString ?? "nil"), key=\(NSApp.keyWindow?.title ?? "nil"), responder=\(String(describing: self.window.firstResponder))"
            )
        }
        guard await escape(repeatKey: true) else { return fail("Quick View lost focus before the repeated Escape") }
        try? await Task.sleep(for: .milliseconds(80))
        guard coordinator.quickView === session else { return fail("Holding Escape dismissed Quick View") }
        guard await escape(), await waitFor({ coordinator.quickView == nil }) else {
            return fail("Second Escape did not dismiss a capturing page")
        }
        checks.append("quick-view-captured-escape")
        guard await clickWebPage(source, x: 80, y: 130) else {
            return fail("Quick View window.open source link was not hittable")
        }
        guard await ready(), let maximizing = coordinator.quickView, let transferred = maximizing.page else {
            return fail(
                "Pinned window.open did not present Quick View: source=\(source.title), preview=\(coordinator.quickView?.page?.title ?? "nil"), revealed=\(coordinator.quickView?.contentRevealed ?? false), key=\(NSApp.keyWindow?.title ?? "nil"), active=\(NSApp.isActive), sessions=\(coordinator.sessions.count), tabs=\(store.space.tabs.count)"
            )
        }
        let count = store.space.tabs.count
        coordinator.maximize(maximizing)
        guard
            await waitFor({
                coordinator.quickView == nil && store.selectedPage === transferred
                    && transferred.nativeView.window === self.window
            }),
            store.space.tabs.count == count + 1, transferred.title == "quick-view-ready"
        else { return fail("Quick View maximize did not preserve and adopt the live page") }
        checks += ["quick-view-triggers", "quick-view-maximize"]
        store.selectTab(sourceID)
        guard
            await waitFor({
                source.nativeView.window === self.window && !source.nativeView.isHiddenOrHasHiddenAncestor
            })
        else { return fail("The Quick View source did not return to the window") }
        let custom = ShortcutBinding("x", .control)
        do { try store.setShortcut(.dismissFeature, binding: custom) } catch {
            return fail("Could not remap Quick View dismissal: \(error)")
        }
        defer { store.resetAllShortcuts() }
        coordinator.open(fixture.appendingPathComponent("quick-view-page"), asQuickView: true)
        guard await ready(), await sendShortcut(custom, keyCode: 7),
            await waitFor({ coordinator.quickView == nil }), store.selectedPage === source
        else { return fail("The remapped dismissal did not close Quick View") }
        if restoreDeveloperMode { store.performCommand(.developerMode) }
        return true
    }

    func finish(error: String?) {
        let error =
            error
            ?? (Self.isHeadless && (NSApp.isActive || NSApp.windows.contains(where: \.isVisible))
                ? "A local headless fixture activated or showed a window" : nil)
        var result: [String: Any] = [
            "headless": Self.isHeadless, "headlessProtocol": Self.headlessProtocol,
            "pdfProtocol": "aven-local-headless-pdf-v1",
            "vpnProtocol": Self.headlessVPNProtocol, "colorProtocol": "aven-local-headless-glance-colors-v1",
            "passed": error == nil, "checks": checks, "error": error ?? "", "chromiumVersion": engine.chromiumVersion,
        ]
        #if AVEN_FOLIO
            result["folioProtocol"] = "aven-local-headless-folio-v1"
        #endif
        do {
            try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]).write(
                to: resultURL, options: .atomic)
        } catch { fputs("Could not save smoke result: \(error)\n", stderr) }
        if error == nil, ProcessInfo.processInfo.arguments.contains("--aven-smoke-stay-open"),
            ProcessInfo.processInfo.arguments.contains("--aven-smoke-media-panel-only")
        {
            isFinishing = true
            return
        }
        if let first { engine.closePage(first.identifier) }
        if let second { engine.closePage(second.identifier) }
        if let profileStore, profileStore !== shortcutStore {
            for page in profileStore.pages.values { engine.closePage(page.identifier) }
            profileStore.shutdown()
        }
        profileStore = nil
        host?.removeFromSuperview(); host = nil
        self.first = nil; self.second = nil
        isFinishing = true
        NSApp.terminate(nil)
    }
}

extension EngineSmoke {
    private func checkNetworkErrorPage() async {
        let address = fixture.appendingPathComponent("error-page-retry")
        shortcutStore.navigate(address.absoluteString)
        guard
            await waitFor({
                self.shortcutStore.selectedPage?.title == "Page unavailable — Aven"
                    && self.shortcutStore.selectedPage?.loading == false
            }), let page = shortcutStore.selectedPage,
            page.failure?.contains("ERR_EMPTY_RESPONSE") == true, page.url == address
        else { finish(error: "The native network failure did not show Aven’s error page"); return }
        func capture(_ name: String) async -> Bool {
            guard let folder = ProcessInfo.processInfo.environment["AVEN_ERROR_PAGE_RENDERS"] else { return true }
            guard await waitFor({ page.hasDisplayFrame == true }) else { return false }
            let image: NSImage? = await withCheckedContinuation { continuation in
                page.captureScreenshot(in: NSRect(x: 0, y: 0, width: 1, height: 1)) {
                    continuation.resume(returning: $0)
                }
            }
            guard let data = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
                let png = bitmap.representation(using: .png, properties: [:])
            else { return false }
            do {
                let directory = URL(fileURLWithPath: folder)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try png.write(to: directory.appendingPathComponent(name + ".png"))
                return true
            } catch { return false }
        }
        guard await capture("connection") else { finish(error: "Could not capture the error page"); return }
        checks.append("custom-network-error")
        do {
            let (_, response) = try await URLSession.shared.data(
                from: fixture.appendingPathComponent("allow-error-retry"))
            guard (response as? HTTPURLResponse)?.statusCode == 204 else { throw URLError(.badServerResponse) }
        } catch { finish(error: "Could not enable the local retry fixture"); return }
        guard await clickWebPage(page, x: 20, y: 20),
            await sendShortcut(ShortcutBinding("\t", modifiers: 0), keyCode: 48),
            await sendShortcut(ShortcutBinding("\r", modifiers: 0), keyCode: 36),
            await waitFor({ page.title == "aven-error-recovered" && !page.loading && page.failure == nil }),
            page.url == address
        else { finish(error: "Keyboard activation of Reload did not recover the failed page"); return }
        checks.append("error-page-reload")
        guard let dnsURL = URL(string: "http://error.aven.invalid/") else {
            finish(error: "Invalid DNS fixture URL"); return
        }
        page.load(dnsURL)
        guard await waitFor({ page.title == "Page unavailable — Aven" && !page.loading }),
            page.failure?.contains("ERR_NAME_NOT_RESOLVED") == true,
            await clickWebPage(page, x: 20, y: 20),
            await sendShortcut(ShortcutBinding("\t", modifiers: 0), keyCode: 48),
            await sendShortcut(ShortcutBinding("\t", modifiers: 0), keyCode: 48),
            await sendShortcut(ShortcutBinding("\r", modifiers: 0), keyCode: 36)
        else { finish(error: "DNS failure or keyboard details disclosure failed"); return }
        page.findText("_", forward: true, next: false)
        guard await waitFor({ page.findMatchCount > 0 }), await capture("dns-details") else {
            finish(error: "DNS diagnostic details were not available in the custom page"); return
        }
        page.stopFinding()
        checks.append("custom-dns-error")
        page.load(badTLS)
        guard await waitFor({ !page.loading && page.failure?.contains("ERR_CERT_") == true }),
            page.title != "Page unavailable — Aven", page.hasCertificate
        else { finish(error: "The custom page replaced a certificate security error"); return }
        checks.append("security-error-preserved")
        finish(error: nil)
    }

    private func checkRendererStability() async {
        shortcutStore.navigate(fixture.appendingPathComponent("renderer-stability").absoluteString)
        guard await waitFor({ shortcutStore.selectedPage?.title.hasPrefix("renderer-stability-running") == true }),
            let page = shortcutStore.selectedPage
        else { finish(error: "Renderer stability fixture did not start"); return }
        window.contentView = page.nativeView
        for index in 0..<24 {
            page.resize(to: NSSize(width: index.isMultiple(of: 2) ? 900 : 1100, height: 680))
            if index.isMultiple(of: 4) { page.setVisible(false) }
            page.setVisible(true)
            try? await Task.sleep(for: .milliseconds(30))
            guard page.failure == nil else { finish(error: "Renderer failed during live resizing"); return }
        }
        checks.append("renderer-resize-visibility")
        guard await waitFor({ page.title == "renderer-stability-ok" || page.failure != nil }, iterations: 300),
            page.failure == nil, page.title == "renderer-stability-ok"
        else { finish(error: "DOM move/image decode fixture failed"); return }
        checks.append("renderer-dom-move-image-decode")
        let image = await withCheckedContinuation { continuation in
            page.captureScreenshot(in: NSRect(x: 0, y: 0, width: 1, height: 1)) { continuation.resume(returning: $0) }
        }
        guard image != nil else { finish(error: "Renderer did not produce a frame"); return }
        checks.append("renderer-painted-frame")
        finish(error: nil)
    }

}
