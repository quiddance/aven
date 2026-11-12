import AppKit
import AvenBridge
import AvenKit
import Combine
import ObjectiveC.runtime
import SwiftUI

@MainActor private var avenWindow: AvenWindowController?

@MainActor
public func showAvenPreview() {
    avenWindow = AvenWindowController(engine: nil)
    avenWindow?.presentAtLaunch()
    NSApp.activate(ignoringOtherApps: true)
}

@_cdecl("AvenUIStart")
public func avenUIStart(_ pointer: UnsafeMutableRawPointer) {
    MainActor.assumeIsolated {
        guard let engine = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? AVEngine else { return }
        NSApp.setActivationPolicy(.regular)
        avenWindow = AvenWindowController(engine: engine)
        avenWindow?.presentAtLaunch()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

@_cdecl("AvenUIOpenURL")
public func avenUIOpenURL(_ url: NSURL, _ modifiers: UInt) {
    MainActor.assumeIsolated {
        avenWindow?.openExternal(url as URL, flags: NSEvent.ModifierFlags(rawValue: modifiers))
    }
}

@_cdecl("AvenUIShutdown")
public func avenUIShutdown() {
    MainActor.assumeIsolated { avenWindow?.shutdown(); avenWindow = nil }
}

@_cdecl("AvenUIRequestQuit")
public func avenUIRequestQuit(_ completion: @escaping @convention(block) (Bool) -> Void) {
    MainActor.assumeIsolated {
        guard let avenWindow else { completion(true); return }
        avenWindow.requestQuit { completion($0) }
    }
}

@_cdecl("AvenUIReopen")
public func avenUIReopen() {
    MainActor.assumeIsolated { avenWindow?.showFrontWindow() }
}

@MainActor
class AvenBrowserWindow: AvenPopoverWindow {
    private var trafficLights = [ButtonType: NSButton]()
    private var pendingDrag: NSEvent?

    // shortcut: AppKit's optional setter is needed until borderless windows have a public radius API.
    private static let setNativeCornerRadius: ((NSWindow, CGFloat) -> Void)? = {
        let selector = NSSelectorFromString("_setCornerRadius:")
        guard let method = class_getInstanceMethod(NSWindow.self, selector),
            let encoding = method_getTypeEncoding(method), String(cString: encoding) == "v24@0:8d16"
        else { return nil }
        let set = unsafeBitCast(
            method_getImplementation(method), to: (@convention(c) (NSWindow, Selector, Double) -> Void).self)
        return { window, radius in set(window, selector, Double(radius)) }
    }()

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        let showing = place != .out && !isVisible
        super.order(place, relativeTo: otherWin)
        if showing { updateContentCorners() }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pendingDrag = nil
            if canStartWindowDrag(with: event) {
                pendingDrag = event
                return
            }
        case .leftMouseDragged:
            if let down = pendingDrag {
                let start = down.locationInWindow
                let point = event.locationInWindow
                if hypot(point.x - start.x, point.y - start.y) >= 5 {
                    pendingDrag = nil
                    performDrag(with: down)
                }
                return
            }
        case .leftMouseUp:
            if let down = pendingDrag {
                pendingDrag = nil
                // AppKit buttons can wait for mouse-up while handling mouse-down.
                postEvent(event, atStart: true)
                super.sendEvent(down)
                return
            }
        default:
            break
        }
        super.sendEvent(event)
        if event.type == .leftMouseUp { syncSplitPaneFocus(at: event.locationInWindow) }
    }

    private func syncSplitPaneFocus(at point: NSPoint) {
        guard isKeyWindow, let store = (windowController as? AvenWindowController)?.store,
            let split = store.space.activeSplit, let responder = firstResponder as? NSView,
            let root = contentView, let hit = root.hitTest(root.superview?.convert(point, from: nil) ?? point)
        else { return }
        // A renderer that already reported focus can omit a callback for this click.
        for id in split.tabIDs {
            guard let native = store.pages[id]?.nativeView, responder.isDescendant(of: native),
                hit.isDescendant(of: native)
            else { continue }
            store.pageDidFocus(id.uuidString)
            return
        }
    }

    private func canStartWindowDrag(with event: NSEvent) -> Bool {
        guard isMovable, attachedSheet == nil, popoverRegion?.dismiss == nil, !styleMask.contains(.fullScreen),
            event.clickCount == 1, !event.modifierFlags.contains(.control), let contentView
        else { return false }
        let point = event.locationInWindow
        let bounds = contentView.convert(contentView.bounds, to: nil)
        guard bounds.contains(point), bounds.maxY - point.y <= 34 else { return false }
        let hitPoint = contentView.superview?.convert(point, from: nil) ?? point
        return !(contentView.hitTest(hitPoint) is SplitTileControls.Grip)
    }

    override func standardWindowButton(_ type: ButtonType) -> NSButton? {
        let action: Selector
        switch type {
        case .closeButton: action = #selector(performClose(_:))
        case .miniaturizeButton: action = #selector(performMiniaturize(_:))
        case .zoomButton: action = #selector(activateZoomButton(_:))
        default: return super.standardWindowButton(type)
        }
        if let button = trafficLights[type] { return button }
        guard let button = NSWindow.standardWindowButton(type, for: styleMask.union(.titled)) else { return nil }
        button.target = self
        button.action = action
        WindowControlsView.enableNativeRollover(for: button)
        trafficLights[type] = button
        return button
    }

    override func performClose(_ sender: Any?) {
        guard attachedSheet == nil, delegate?.windowShouldClose?(self) != false else { return }
        close()
    }

    override func performMiniaturize(_ sender: Any?) {
        guard attachedSheet == nil, !styleMask.contains(.fullScreen) else { return }
        miniaturize(sender)
    }

    override func performZoom(_ sender: Any?) {
        guard attachedSheet == nil else { return }
        zoom(sender)
    }

    @objc private func activateZoomButton(_ sender: Any?) {
        if NSEvent.modifierFlags.contains(.option) { performZoom(sender) } else { toggleFullScreen(sender) }
    }

    func updateContentCorners() {
        let radius = styleMask.contains(.fullScreen) ? 0 : BrowserShape.cornerRadius
        contentView?.layer?.cornerRadius = radius
        Self.setNativeCornerRadius?(self, radius)
        invalidateShadow()
    }
}

@MainActor
final class AvenWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate {
    let store: AvenStore
    let windowControls: WindowControlsCoordinator
    private let updates: BrowserUpdates
    private var smoke: EngineSmoke?
    private var applicationDelegate: AvenApplicationDelegate?
    private var checkingQuit = false
    private var settingsWindow: SettingsWindowController?
    private var aboutWindow: AboutWindowController?
    private var onboardingWindow: NSWindow?
    private var windowsBeforeOnboarding = [NSWindow]()
    private var startup = BrowserStartup()
    private var settingsObservation: AnyCancellable?
    private var browserFocusObservation: AnyCancellable?
    private(set) var glances: GlanceCoordinator!
    private var shortcutItems = [BrowserCommand: NSMenuItem]()
    private var shortcutAliases = [NSMenuItem]()
    private var effectiveShortcuts = [BrowserCommand: [ShortcutBinding]]()
    private var shortcutObservation: AnyCancellable?
    private var keyboardMonitor: Any?
    private var spacesMenu: NSMenu?
    private var profilesMenu: NSMenu?
    private var tabListMenu: NSMenu?
    private var recentArchiveMenu: NSMenu?
    private var sharingPicker: NSSharingServicePicker?
    private var recentModifiers: NSEvent.ModifierFlags = []
    private weak var regularOwner: AvenWindowController?
    private var regularGroup: RegularWindows?
    private var regularChildren = [AvenWindowController]()
    private var regularWindowID: UUID?
    private var primaryHidden = false
    private var restoredWindows = false
    private var privateWindow: AvenWindowController?
    private var openingPrivateWindow = false
    private var activeBrowser: AvenWindowController {
        if let privateWindow, NSApp.keyWindow === privateWindow.window { return privateWindow }
        if let child = regularChildren.first(where: { NSApp.keyWindow === $0.window }) { return child }
        return self
    }
    private var activeGlances: GlanceCoordinator {
        regularChildren.compactMap(\.glances).first { $0.activeSession != nil } ?? activeBrowser.glances ?? glances
    }
    private static let windowShortcuts: [BrowserCommand] =
        [
            .developerTools, .developerMode, .closeTab, .closeWindow, .addSplit, .sidebar, .library, .downloads,
            .newWindow, .newTab, .openLocation, .settings, .fullscreen, .stop, .hideApp, .hideOthers, .minimize, .quit,
            .privateWindow,
        ] + BrowserCommand.splitPaneCommands

    func presentAtLaunch() {
        switch BrowserStartup.destination(
            engineAvailable: store.engine != nil, previewUpdate: CommandLine.arguments.contains("--preview-update"),
            onboardingPending: store.workspace.onboardingPending == true, startupError: store.error != nil,
            smoke: smoke != nil)
        {
        case .updatePreview:
            showFrontWindow()
            previewAppUpdate()
        case .onboarding:
            store.prepareOnboardingIntro()
            showOnboarding()
        case .browser:
            restoreRegularWindows()
            showFrontWindow()
            startUpdates()
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.startup.showingOnboarding else { return }
                self.glances.restore()
            }
        }
    }

    func showFrontWindow() {
        if let onboardingWindow {
            onboardingWindow.makeKeyAndOrderFront(nil)
            return
        }
        if regularOwner == nil, primaryHidden,
            let child = regularChildren.first(where: { $0.window?.isVisible == true || $0.window?.isMiniaturized == true })
        {
            child.showFrontWindow()
            return
        }
        presentBrowserWindow()
    }

    private func presentBrowserWindow() {
        window?.deminiaturize(nil)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func openExternal(_ url: URL, flags: NSEvent.ModifierFlags) {
        guard !startup.deferExternalOpen(.init(url: url, modifiers: flags.rawValue)) else { return }
        activeGlances.openExternal(url, flags: flags)
    }

    @objc private func showOnboarding() {
        if let onboardingWindow {
            onboardingWindow.makeKeyAndOrderFront(nil)
            return
        }
        guard activeBrowser.window?.attachedSheet == nil else { return }
        let panel = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.windowSize),
            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Getting Started with Aven"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.tabbingMode = .disallowed
        let content = NSHostingView(
            rootView: OnboardingView(store: store) { [weak self] in
                self?.finishOnboarding()
            })
        content.safeAreaRegions = []
        panel.contentView = content
        onboardingWindow = panel
        startup.presentOnboarding()
        store.onboardingPresented = true
        windowsBeforeOnboarding = NSApp.orderedWindows.filter { $0.isVisible && $0.parent == nil }
        for existing in windowsBeforeOnboarding { existing.orderOut(nil) }
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func finishOnboarding() {
        guard let onboardingWindow else { return }
        onboardingWindow.orderOut(nil)
        self.onboardingWindow = nil
        let links = startup.finishOnboarding()
        store.onboardingPresented = false
        let previouslyVisible = windowsBeforeOnboarding
        windowsBeforeOnboarding.removeAll()
        if let front = previouslyVisible.first {
            for existing in previouslyVisible.reversed() { existing.orderFront(nil) }
            front.makeKey()
        } else {
            restoreRegularWindows()
            showFrontWindow()
            glances.restore()
        }
        onboardingWindow.close()
        for link in links { openExternal(link.url, flags: NSEvent.ModifierFlags(rawValue: link.modifiers)) }
        startUpdates()
    }

    init(
        engine: AVEngine?, privateProfile: AvenProfile? = nil, owner: AvenWindowController? = nil,
        stateURL: URL? = nil, restoredWindow: RegularWindowState? = nil
    ) {
        updates = owner?.updates ?? BrowserUpdates(distribution: engine != nil)
        let statePath =
            stateURL ?? ProcessInfo.processInfo.environment["AVEN_WORKSPACE_PATH"].map { URL(fileURLWithPath: $0) }
        if let owner, privateProfile == nil {
            store = owner.store.makeRegularWindowStore(restoring: restoredWindow)
            regularWindowID = restoredWindow?.id ?? UUID()
        } else {
            store = AvenStore(engine: engine, stateURL: statePath, privateProfile: privateProfile)
        }
        let window = AvenBrowserWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
            styleMask: [.borderless, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = engine == nil ? "Aven — Interface Preview" : "Aven"
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = AvenView.minimumWindowSize
        window.isReleasedWhenClosed = false
        windowControls = WindowControlsCoordinator(window: window)
        super.init(window: window)
        window.delegate = self
        window.tabbingMode = .disallowed
        regularOwner = owner
        if store.isPrivate {
            window.title = "Aven — Private Browsing"
            window.appearance = NSAppearance(named: .darkAqua)
            window.isRestorable = false
            window.tabbingMode = .disallowed
            if let owner {
                store.workspace.sidebarPosition = owner.store.workspace.sidebarPosition
            }
        }
        glances = GlanceCoordinator(store: store, registerGlobalShortcut: owner == nil && !store.isPrivate)
        glances.mainWindow = window
        glances.showMain = { [weak self] in self?.showFrontWindow() }
        let hoverPreview = LinkHoverPreview(
            store: store, preferences: store.isPrivate ? { [weak owner] in
                owner?.store.preferences ?? BrowserPreferences()
            } : nil)
        hoverPreview.coordinator = glances
        let content = NSHostingView(
            rootView: AvenView(
                store: store, glances: glances, updates: store.isPrivate ? nil : updates,
                restartToUpdate: { [weak self] in self?.restartToUpdate() },
                hoverPreview: hoverPreview
            ) { [weak window] in window })
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        window.contentView = content
        window.updateContentCorners()
        window.center()
        if let frame = restoredWindow?.frame { restoreFrame(frame) }
        browserFocusObservation = store.$focusBrowserRequest.dropFirst().sink { [weak self] _ in self?.showFrontWindow() }
        guard !store.isPrivate else { return }
        let root = owner ?? self
        store.showTabInNewWindow = { [weak root] tabID in
            root?.openRegularWindow(tabID: tabID)
        }
        if let owner {
            settingsObservation = store.$settingsPresented.removeDuplicates().sink { [weak owner, weak store] presented in
                guard presented else { return }
                DispatchQueue.main.async {
                    store?.settingsPresented = false
                    owner?.showSettings()
                }
            }
            return
        }
        regularGroup = RegularWindows(primary: store)
        regularGroup?.windowLayout = { [weak self] in
            guard let self else { return ([], nil, false) }
            return (self.regularChildren.compactMap(\.savedWindow), self.window?.frame, self.primaryHidden)
        }
        if let image = avenIcon(store.preferences.icon) { NSApp.applicationIconImage = image }
        settingsObservation = store.$settingsPresented.removeDuplicates().sink { [weak self] presented in
            guard presented else { return }; DispatchQueue.main.async { self?.showSettings() }
        }
        installMenu()
        shortcutObservation = store.$workspace.map(\.shortcutOverrides).removeDuplicates().sink { [weak self] overrides in self?.applyShortcuts(overrides) }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let forward = MainActor.assumeIsolated {
                guard let self else { return true }
                return self.handleShortcutEvent(event) != nil
            }
            return forward ? event : nil
        }
        // Chromium requires AppController to remain the process application delegate.
        if engine == nil {
            applicationDelegate = AvenApplicationDelegate(owner: self, original: NSApp.delegate)
            NSApp.delegate = applicationDelegate
        }
        if let engine {
            smoke = EngineSmoke(engine: engine, window: window, shortcutStore: store, hoverPreview: hoverPreview)
            if let smoke {
                DispatchQueue.main.async { smoke.start() }
            } else if store.preferences.automaticSiteStyleUpdates {
                store.styleUpdates.start()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if store.isPrivate {
            guard !checkingQuit else { return false }
            checkingQuit = true
            store.confirmQuit { [weak self] allowed in
                guard let self else { return }
                guard allowed else { self.checkingQuit = false; return }
                self.glances.confirmQuit { [weak self] allowed in
                    guard let self else { return }
                    self.checkingQuit = false
                    if allowed { self.regularOwner?.closePrivateWindow(self) }
                }
            }
            return false
        }
        if let regularOwner {
            regularOwner.closeRegularWindow(self)
            return false
        }
        primaryHidden = true
        sender.orderOut(nil)
        regularGroup?.hidePrimary()
        regularGroup?.saveLayout()
        return false
    }

    func windowDidUpdate(_ notification: Notification) {
        windowControls.update()
    }

    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        AvenPrompt.position(sheet, in: window, using: rect)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        let menu = (regularOwner ?? self).spacesMenu
        menu?.supermenu?.items.first(where: { $0.submenu === menu })?.isHidden = store.isPrivate
        guard !store.isPrivate else { return }
        if regularOwner == nil { primaryHidden = false }
        (regularOwner ?? self).regularGroup?.activate(store)
    }

    func windowDidMove(_ notification: Notification) {
        guard window?.inLiveResize == false else { return }
        saveRegularWindowLayout()
    }
    func windowDidEndLiveResize(_ notification: Notification) { saveRegularWindowLayout() }

    private func saveRegularWindowLayout() {
        guard !store.isPrivate else { return }
        let root = regularOwner ?? self
        if root.restoredWindows { root.regularGroup?.saveLayout() }
    }

    private var savedWindow: RegularWindowState? {
        guard let regularWindowID, let frame = window?.frame else { return nil }
        return store.regularWindowState(id: regularWindowID, frame: frame)
    }

    private func restoreFrame(_ frame: CGRect) {
        guard [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
            frame.width >= AvenView.minimumWindowSize.width, frame.height >= AvenView.minimumWindowSize.height,
            frame.width <= 16_384, frame.height <= 16_384,
            NSScreen.screens.contains(where: { $0.visibleFrame.intersection(frame).height >= 40 && $0.visibleFrame.intersection(frame).width >= 100 })
        else { return }
        window?.setFrame(frame, display: false)
    }

    private func restoreRegularWindows() {
        guard !restoredWindows, smoke == nil else { return }
        if store.preferences.restoreSession {
            let states = store.workspace.regularWindowStates ?? []
            if let frame = store.workspace.primaryWindowFrame { restoreFrame(frame) }
            primaryHidden = store.workspace.primaryWindowHidden == true && !states.isEmpty
            if primaryHidden { regularGroup?.hidePrimary() }
            var seen = Set<UUID>()
            for state in states.prefix(32) where seen.insert(state.id).inserted {
                openRegularWindow(restoring: state)
            }
        }
        restoredWindows = true
    }

    func openRegularWindow(restoring state: RegularWindowState? = nil, tabID: UUID? = nil) {
        guard onboardingWindow == nil, !checkingQuit, regularChildren.count < 32 else { return }
        let child = AvenWindowController(engine: store.engine, owner: self, restoredWindow: state)
        regularChildren.append(child)
        regularGroup?.add(child.store)
        if state == nil, let frame = activeBrowser.window?.frame {
            child.restoreFrame(frame.offsetBy(dx: 22, dy: -22))
        }
        child.presentBrowserWindow()
        if let tabID {
            child.store.selectTab(tabID)
        } else if state == nil {
            child.store.showCommandBar()
        }
        if restoredWindows { regularGroup?.saveLayout() }
    }

    private func closeRegularWindow(_ browser: AvenWindowController) {
        guard regularChildren.contains(where: { $0 === browser }), !browser.checkingQuit else { return }
        browser.checkingQuit = true
        browser.glances.confirmQuit { [weak self, weak browser] allowed in
            guard let self, let browser else { return }
            browser.checkingQuit = false
            guard allowed else { return }
            browser.glances.closeWindowSessions()
            self.regularChildren.removeAll { $0 === browser }
            self.regularGroup?.remove(browser.store)
            browser.shutdown()
            self.regularGroup?.saveLayout()
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) { updateWindowControls() }
    func windowDidExitFullScreen(_ notification: Notification) { updateWindowControls() }

    private func updateWindowControls() {
        (window as? AvenBrowserWindow)?.updateContentCorners()
        windowControls.update()
    }

    func shutdown() {
        if regularOwner == nil {
            updates.commitForShutdown()
            updates.stop()
        }
        onboardingWindow?.close()
        onboardingWindow = nil
        _ = startup.finishOnboarding()
        windowsBeforeOnboarding.removeAll()
        if let privateWindow { closePrivateWindow(privateWindow) }
        for child in regularChildren {
            regularGroup?.remove(child.store)
            child.shutdown()
        }
        regularChildren.removeAll()
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
        keyboardMonitor = nil; shortcutObservation = nil
        if let applicationDelegate { NSApp.delegate = applicationDelegate.original }
        applicationDelegate = nil
        settingsObservation = nil; browserFocusObservation = nil; settingsWindow?.close(); settingsWindow = nil
        glances?.shutdown()
        store.shutdown()
        window?.contentView = nil
        if store.isPrivate { store.engine?.endPrivateSession() }
        window?.close()
    }

    func requestQuit(_ completion: @escaping (Bool) -> Void) {
        guard !checkingQuit else { completion(false); return }
        checkingQuit = true
        if updates.restarting {
            confirmQuit { [self] allowed in
                defer {
                    updates.endRestart()
                    checkingQuit = false
                }
                guard allowed else { completion(false); return }
                do {
                    try updates.recordReleaseForShutdown()
                } catch {
                    activeBrowser.store.error = error.localizedDescription
                    completion(false)
                    return
                }
                checkingQuit = true
                completion(true)
                // Chromium calls shutdown synchronously once it accepts the quit.
                if updates.hasUncommittedRelease { updates.discardRecordedRelease() }
            }
            return
        }
        if QuitPreference.shouldWarn(enabled: QuitWarning.isEnabled(), finishingSmoke: smoke?.isFinishing == true) {
            let parent = NSApp.keyWindow ?? onboardingWindow ?? window
            if parent?.isVisible == false {
                parent?.deminiaturize(nil)
                parent?.makeKeyAndOrderFront(nil)
            }
            let browser = activeBrowser
            let closeCurrentTab: (() -> Void)?
            if let session = activeGlances.activeSession {
                closeCurrentTab = { [coordinator = activeGlances] in coordinator.close(session.id) }
            } else if parent === browser.window, browser.store.librarySection == nil,
                let tabID = browser.store.selectedTab?.id
            {
                closeCurrentTab = { [store = browser.store] in store.closeTab(tabID) }
            } else {
                closeCurrentTab = nil
            }
            let message =
                privateWindow == nil
                ? "Your Spaces and tabs are saved locally."
                : "Your regular Spaces and tabs are saved locally. The private session will be cleared."
            let checkbox = QuitWarning.Checkbox(shortcut: effectiveShortcuts[.quit]?.first?.display)
            AvenPrompt(
                title: closeCurrentTab == nil ? "Quit Aven?" : "Quit Aven or close the current tab?",
                message: message,
                accept: "Quit Aven", accessory: AnyView(checkbox),
                alternate: closeCurrentTab.map { ("Close Current Tab", $0) }
            ).present(in: parent) { [self] response in
                guard response != nil else {
                    checkingQuit = false
                    completion(false)
                    return
                }
                DispatchQueue.main.async { [self] in confirmQuit(completion) }
            }
        } else {
            confirmQuit(completion)
        }
    }

    private func startUpdates() {
        guard smoke == nil else { return }
        if let release = updates.start() {
            activeBrowser.store.openReleaseNotes(release)
        }
        if let failure = updates.takeFailure() {
            activeBrowser.store.error = "Aven couldn’t install the update. \(failure)"
        }
    }

    @objc private func previewAppUpdate() {
        guard store.engine == nil, !activeBrowser.store.isPrivate else { return }
        let browser = activeBrowser
        browser.store.librarySection = nil
        if !browser.store.sidebarVisible { browser.store.toggleSidebar() }
        updates.preview()
    }

    private func restartToUpdate() {
        if let release = updates.consumePreview() {
            store.openReleaseNotes(release)
            return
        }
        let root = regularOwner ?? self
        guard updates.beginRestart(checkingQuit: root.checkingQuit, onboarding: root.startup.showingOnboarding)
        else { return }
        NSApp.terminate(nil)
    }

    private func confirmQuit(_ completion: @escaping (Bool) -> Void) {
        store.confirmQuit { [self] allowed in
            guard allowed else { checkingQuit = false; completion(false); return }
            let coordinators = [glances].compactMap { $0 } + regularChildren.compactMap(\.glances)
                + [privateWindow?.glances].compactMap { $0 }
            confirmGlances(coordinators) { [self] allowed in
                guard allowed else { checkingQuit = false; completion(false); return }
                if let privateWindow {
                    privateWindow.store.confirmQuit { [self] allowed in
                        checkingQuit = false
                        completion(allowed)
                    }
                } else {
                    checkingQuit = false
                    completion(true)
                }
            }
        }
    }

    private func confirmGlances(_ coordinators: [GlanceCoordinator], completion: @escaping (Bool) -> Void) {
        guard let first = coordinators.first else { completion(true); return }
        first.confirmQuit { [self] allowed in
            if allowed { confirmGlances(Array(coordinators.dropFirst()), completion: completion) }
            else { completion(false) }
        }
    }

    private func openPrivateWindow() {
        if let privateWindow {
            privateWindow.window?.deminiaturize(nil)
            privateWindow.window?.makeKeyAndOrderFront(nil)
            return
        }
        let source = activeBrowser.store
        guard !openingPrivateWindow, !checkingQuit, let engine = store.engine,
            let profile = source.workspace.profiles.first(where: { $0.id == source.space.profileID })
        else { return }
        openingPrivateWindow = true
        engine.createPrivateSession(profile: profile.id.uuidString) { [weak self] engine, failure in
            MainActor.assumeIsolated {
                guard let self else { engine?.endPrivateSession(); return }
                self.openingPrivateWindow = false
                guard !self.checkingQuit, self.onboardingWindow == nil else { engine?.endPrivateSession(); return }
                guard let engine else {
                    self.store.error = failure ?? "Could not open a private window."
                    return
                }
                let browser = AvenWindowController(engine: engine, privateProfile: profile, owner: self)
                self.privateWindow = browser
                browser.showWindow(nil)
                browser.window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func closePrivateWindow(_ browser: AvenWindowController) {
        guard privateWindow === browser else { return }
        privateWindow = nil
        browser.shutdown()
    }

    private func installMenu() {
        let inheritedMenu = NSApp.mainMenu
        let inheritedItems = store.engine?.applicationMenuItems ?? []
        let menu = NSMenu()
        func section(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title); item.submenu = submenu; menu.addItem(item)
            return submenu
        }
        @discardableResult func command(_ command: BrowserCommand, in submenu: NSMenu, responderAction: String? = nil) -> NSMenuItem {
            let entry = NSMenuItem(title: command.title, action: responderAction.map(NSSelectorFromString) ?? #selector(runCommand(_:)), keyEquivalent: "")
            entry.target = responderAction == nil ? self : nil
            entry.representedObject = command.rawValue
            entry.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            submenu.addItem(entry); shortcutItems[command] = entry
            return entry
        }
        func native(_ title: String, _ action: Selector, in submenu: NSMenu, target: AnyObject? = nil, object: Any? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = target; item.representedObject = object; submenu.addItem(item)
        }
        func nested(_ title: String, in parent: NSMenu) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title); item.submenu = submenu; parent.addItem(item); return submenu
        }
        let app = section("Aven")
        let aboutItem = NSMenuItem(title: "About Aven", action: #selector(about), keyEquivalent: "")
        aboutItem.target = self; app.addItem(aboutItem)
        command(.settings, in: app)
        if store.engine == nil {
            native("Preview App Update", #selector(previewAppUpdate), in: app, target: self)
        }
        native("Set as Default Browser…", #selector(makeDefaultBrowser), in: app, target: self)
        native("Import from Another Browser…", #selector(importWorkspaceLinks), in: app, target: self)
        app.addItem(.separator())
        NSApp.servicesMenu = nested("Services", in: app)
        app.addItem(.separator())
        command(.hideApp, in: app); command(.hideOthers, in: app)
        native("Show All", #selector(NSApplication.unhideAllApplications(_:)), in: app)
        app.addItem(.separator())
        command(.quit, in: app)
        let file = section("File")
        for action in [BrowserCommand.newTab, .newWindow, .glance, .newDocument, .newProfile, .openLocation, .openFile] { command(action, in: file) }
        command(.privateWindow, in: file)
        file.addItem(.separator())
        for action in [BrowserCommand.closeTab, .reopenTab, .closeWindow] { command(action, in: file) }
        file.addItem(.separator())
        command(.sharePage, in: file); command(.savePage, in: file); command(.printPage, in: file)
        let edit = section("Edit")
        for (action, selector) in [(BrowserCommand.undo, "undo:"), (.redo, "redo:"), (.cut, "cut:"), (.copy, "copy:"), (.paste, "paste:"), (.selectAll, "selectAll:")] {
            command(action, in: edit, responderAction: selector)
        }
        command(.pasteMatchingStyle, in: edit)
        native("Delete", NSSelectorFromString("delete:"), in: edit)
        edit.addItem(.separator())
        for action in [BrowserCommand.copyURL, .copyMarkdown, .copyQuote, .pasteAsTab] { command(action, in: edit) }
        let find = nested("Find", in: edit)
        for action in [BrowserCommand.find, .findNext, .findPrevious] { command(action, in: find) }
        edit.addItem(.separator())
        let spelling = nested("Spelling and Grammar", in: edit)
        for (title, action) in [("Show Spelling and Grammar", "showGuessPanel:"), ("Check Document Now", "checkSpelling:"), ("Check Spelling While Typing", "toggleContinuousSpellChecking:")] { native(title, NSSelectorFromString(action), in: spelling) }
        let substitutions = nested("Substitutions", in: edit)
        for (title, action) in [("Show Substitutions", "orderFrontSubstitutionsPanel:"), ("Smart Quotes", "toggleAutomaticQuoteSubstitution:"), ("Smart Dashes", "toggleAutomaticDashSubstitution:"), ("Smart Links", "toggleAutomaticLinkDetection:"), ("Text Replacement", "toggleAutomaticTextReplacement:")] { native(title, NSSelectorFromString(action), in: substitutions) }
        let transformations = nested("Transformations", in: edit)
        for (title, action) in [("Make Upper Case", "uppercaseWord:"), ("Make Lower Case", "lowercaseWord:"), ("Capitalize", "capitalizeWord:")] { native(title, NSSelectorFromString(action), in: transformations) }
        let speech = nested("Speech", in: edit)
        native("Start Speaking", NSSelectorFromString("startSpeaking:"), in: speech)
        native("Stop Speaking", NSSelectorFromString("stopSpeaking:"), in: speech)
        edit.addItem(.separator())
        native("Emoji & Symbols", #selector(NSApplication.orderFrontCharacterPalette(_:)), in: edit)
        let view = section("View")
        command(.sidebar, in: view)
        command(.reader, in: view)
        command(.developerMode, in: view)
        let move = NSMenuItem(title: "Move Sidebar to Right", action: #selector(moveSidebar), keyEquivalent: "")
        move.target = self; view.addItem(move)
        for action in [BrowserCommand.stop, .reload, .forceReload] { command(action, in: view) }
        let split = nested("Split View", in: view)
        for action in [.addSplit] + BrowserCommand.splitPaneCommands { command(action, in: split) }
        view.addItem(.separator())
        for action in [BrowserCommand.resetZoom, .zoomIn, .zoomOut] { command(action, in: view) }
        let developer = nested("Developer", in: view)
        for action in [BrowserCommand.viewSource, .developerTools, .console, .inspectElements] { command(action, in: developer) }
        let spaces = section("Spaces"); spaces.delegate = self; spacesMenu = spaces
        for action in [BrowserCommand.newSpace, .editSpace] { command(action, in: spaces) }
        let profiles = nested("Set Profile", in: spaces); profiles.delegate = self; profilesMenu = profiles
        spaces.addItem(.separator())
        for action in [BrowserCommand.nextSpace, .previousSpace] + BrowserCommand.numberedSpaces { command(action, in: spaces) }
        spaces.addItem(.separator()); command(.spaces, in: spaces)
        let tabs = section("Tabs")
        for action in [BrowserCommand.newFolder, .pinTab, .duplicateTab, .muteTab, .resetPin, .replacePin] { command(action, in: tabs) }
        tabs.addItem(.separator())
        for action in [BrowserCommand.nextTab, .previousTab, .recentTab, .previousRecentTab] { command(action, in: tabs) }
        let tabList = nested("Go to Tab", in: tabs); tabList.delegate = self; tabListMenu = tabList
        for action in BrowserCommand.numberedTabs + [.lastTab] { command(action, in: tabList) }
        tabs.addItem(.separator()); command(.clearTabs, in: tabs); command(.resetSpacePins, in: tabs)
        let archive = section("Archive")
        for action in [BrowserCommand.back, .forward, .history, .archive] { command(action, in: archive) }
        let recent = nested("Recently Archived", in: archive); recent.delegate = self; recentArchiveMenu = recent
        archive.addItem(.separator()); command(.clearArchive, in: archive)
        let extensions = section("Extensions")
        let openExtensions = #selector(openExtensionPage(_:))
        native("Add Extension…", openExtensions, in: extensions, target: self, object: ExtensionPage.webStore)
        native("Manage Extensions…", openExtensions, in: extensions, target: self, object: ExtensionPage.manager)
        native("Extension Shortcuts…", openExtensions, in: extensions, target: self, object: ExtensionPage.shortcuts)
        let window = section("Window")
        native("Stay On Top", #selector(toggleStayOnTop), in: window, target: self)
        command(.minimize, in: window)
        native("Zoom", #selector(NSWindow.performZoom(_:)), in: window)
        command(.fullscreen, in: window)
        window.addItem(.separator())
        for action in [BrowserCommand.library, .downloads, .media] { command(action, in: window) }
        window.addItem(.separator()); native("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), in: window)
        let help = section("Help")
        native("Getting Started with Aven…", #selector(showOnboarding), in: help, target: self)
        native("Keyboard Shortcuts…", #selector(showShortcutSettings), in: help, target: self)
        native("Aven Info…", #selector(about), in: help, target: self)
        let troubleshooting = nested("Troubleshooting", in: help)
        native("Reveal Aven Workspace", #selector(revealWorkspace), in: troubleshooting, target: self)
        native("Copy Aven Info", #selector(copyBrowserInfo), in: troubleshooting, target: self)
        native("Chromium Diagnostics", #selector(openInternalPage(_:)), in: troubleshooting, target: self, object: "chrome://version")
        func removeShortcuts(_ items: [NSMenuItem]) {
            for item in items {
                item.keyEquivalent = ""
                item.allowsKeyEquivalentWhenHidden = false
                if let submenu = item.submenu { removeShortcuts(submenu.items) }
            }
        }
        // shortcut: retain hidden upstream menus for profile callbacks; remove with the native BrowserWindow integration.
        for item in inheritedItems {
            inheritedMenu?.removeItem(item)
            removeShortcuts([item])
            item.isHidden = true
            menu.addItem(item)
        }
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        NSApp.mainMenu = menu
        menuNeedsUpdate(spaces); menuNeedsUpdate(tabList)
    }

    private func applyShortcuts(_ overrides: [String: ShortcutOverride]?) {
        effectiveShortcuts = ShortcutCatalog.resolve(overrides)
        for alias in shortcutAliases { alias.menu?.removeItem(alias) }
        shortcutAliases = []
        for (command, item) in shortcutItems {
            var bindings = effectiveShortcuts[command] ?? []
            if command == .editSpace {
                bindings += BrowserCommand.legacySpaceEditorCommands.flatMap { effectiveShortcuts[$0] ?? [] }
            }
            item.keyEquivalent = bindings.first?.key ?? ""
            item.keyEquivalentModifierMask = bindings.first?.flags ?? []
            for binding in bindings.dropFirst() {
                let alias = NSMenuItem(title: item.title, action: item.action, keyEquivalent: binding.key)
                alias.target = item.target; alias.representedObject = item.representedObject
                alias.keyEquivalentModifierMask = binding.flags
                alias.isHidden = true; alias.allowsKeyEquivalentWhenHidden = true
                item.menu?.addItem(alias); shortcutAliases.append(alias)
            }
        }
    }

    private func handleShortcutEvent(_ event: NSEvent) -> NSEvent? {
        let browser = activeBrowser
        let store = browser.store
        guard NSApp.isActive, NSApp.modalWindow == nil, let keyWindow = NSApp.keyWindow,
            keyWindow.attachedSheet == nil, keyWindow.sheetParent == nil,
            !self.store.shortcutRecording
        else { return event }
        if event.type == .flagsChanged {
            if !store.recentTabIDs.isEmpty && !event.modifierFlags.isSuperset(of: recentModifiers) {
                store.finishRecentTabs(); recentModifiers = []
            }
            return event
        }
        let key = event.charactersIgnoringModifiers ?? ""
        let binding = ShortcutBinding(key, event.modifierFlags)
        if let dismiss = (keyWindow as? AvenPopoverWindow)?.popoverRegion?.dismiss {
            if effectiveShortcuts[.dismissFeature]?.contains(binding) == true,
                (keyWindow.firstResponder as? NSTextView)?.hasMarkedText() != true
            {
                if !event.isARepeat { dismiss() }
                return nil
            }
            return event
        }
        // Resolve these commands before Chromium's inspector can take the keystroke.
        if let command = Self.windowShortcuts.first(where: { effectiveShortcuts[$0]?.contains(binding) == true }),
            let item = shortcutItems[command], validateMenuItem(item)
        {
            if !event.isARepeat || (command != .developerTools && command != .developerMode) { runCommand(item) }
            return nil
        }
        guard keyWindow === browser.window else { return event }
        if effectiveShortcuts[.dismissFeature]?.contains(binding) == true {
            guard activeGlances.activeSession == nil, !event.isARepeat,
                (keyWindow.firstResponder as? NSTextView)?.hasMarkedText() != true
            else { return event }
            if store.dismissActiveFeature() {
                recentModifiers = []
                return nil
            }
        }
        if !store.recentTabIDs.isEmpty, effectiveShortcuts[.closeRecentTab]?.contains(binding) == true {
            if store.recentTabIDs.indices.contains(store.recentTabIndex) { store.closeTab(store.recentTabIDs[store.recentTabIndex]) }
            return nil
        }
        for command in [BrowserCommand.recentTab, .previousRecentTab] where effectiveShortcuts[command]?.contains(binding) == true {
            store.performCommand(command)
            recentModifiers = binding.flags.intersection([.control, .command, .option])
            if recentModifiers.isEmpty { store.finishRecentTabs() }
            return nil
        }
        return event
    }

    private func showSettings() {
        store.settingsPresented = false
        guard onboardingWindow == nil else { return }
        store.settingsWindowVisible = true
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(store: store, updates: updates) { [weak self] in
                self?.glances.open()
            }
        }
        settingsWindow?.showWindow(nil); settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func importWorkspaceLinks() {
        guard !activeBrowser.store.isPrivate else { return }
        showSettings()
        settingsWindow?.select(.advanced, migration: .links)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let store = activeBrowser.store
        if menu === spacesMenu {
            menu.items.filter { $0.action == #selector(focusSpace(_:)) }.forEach(menu.removeItem)
            let rows = store.workspace.spaceMenuRows
            updateNumberedMenuItems(BrowserCommand.numberedSpaces, rows: rows)
            for row in rows.dropFirst(9) {
                let item = NSMenuItem(title: row.title, action: #selector(focusSpace(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = row.id
                item.state = row.selected ? .on : .off
                menu.insertItem(item, at: max(0, menu.numberOfItems - 2))
            }
        } else if menu === profilesMenu {
            menu.removeAllItems()
            for row in store.workspace.profileMenuRows(inSpace: store.space.id) {
                let item = NSMenuItem(title: row.title, action: #selector(assignProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = ["profile": row.id, "space": store.space.id]
                item.state = row.selected ? .on : .off
                menu.addItem(item)
            }
        } else if menu === tabListMenu {
            menu.items.filter { $0.action == #selector(focusTab(_:)) }.forEach(menu.removeItem)
            let rows = store.workspace.tabMenuRows(inSpace: store.space, selectedTab: store.selectedTab?.id)
            updateNumberedMenuItems(BrowserCommand.numberedTabs, rows: rows)
            for row in rows.dropFirst(8) {
                let item = NSMenuItem(title: row.title, action: #selector(focusTab(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = row.id
                item.state = row.selected ? .on : .off
                menu.insertItem(item, at: max(0, menu.numberOfItems - 1))
            }
        } else if menu === recentArchiveMenu {
            menu.removeAllItems()
            for row in store.workspace.recentArchiveMenuRows {
                let item = NSMenuItem(title: row.title, action: #selector(restoreArchived(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = row.id
                menu.addItem(item)
            }
            if menu.numberOfItems == 0 {
                menu.addItem(NSMenuItem(title: "No Archived Tabs", action: nil, keyEquivalent: ""))
            }
        }
    }

    private func updateNumberedMenuItems(_ commands: [BrowserCommand], rows: [BrowserMenuRow]) {
        for (index, command) in commands.enumerated() {
            guard let item = shortcutItems[command] else { continue }
            item.isHidden = !rows.indices.contains(index)
            if !item.isHidden {
                item.title = rows[index].title
                item.state = rows[index].selected ? .on : .off
            }
        }
    }
    @objc private func focusSpace(_ sender: NSMenuItem) {
        let store = activeBrowser.store
        if let id = sender.representedObject as? UUID { store.selectSpace(id); store.librarySection = nil }
    }
    @objc private func focusTab(_ sender: NSMenuItem) {
        let store = activeBrowser.store
        if let id = sender.representedObject as? UUID { store.librarySection = nil; store.selectTab(id) }
    }
    @objc private func assignProfile(_ sender: NSMenuItem) {
        if let target = sender.representedObject as? [String: UUID], let profile = target["profile"], let space = target["space"] { activeBrowser.store.assignProfile(profile, toSpace: space) }
    }
    @objc private func restoreArchived(_ sender: NSMenuItem) { if let id = sender.representedObject as? UUID { activeBrowser.store.restoreArchivedTab(id) } }
    @objc private func openInternalPage(_ sender: NSMenuItem) {
        guard !activeBrowser.store.isPrivate, let address = sender.representedObject as? String,
            let url = URL(string: address)
        else { return }
        let target = activeBrowser.store
        target.openProfileURL(url, profileID: activeGlances.activeSession?.record.profileID ?? target.space.profileID)
    }
    @objc private func openExtensionPage(_ sender: NSMenuItem) {
        guard let page = sender.representedObject as? ExtensionPage else { return }
        activeBrowser.store.openExtensionPage(page, profileID: activeGlances.activeSession?.record.profileID)
    }
    @objc private func makeDefaultBrowser() { store.makeDefaultBrowser() }
    @objc private func showShortcutSettings() { showSettings(); settingsWindow?.select(.shortcuts) }
    @objc private func revealWorkspace() { NSWorkspace.shared.activateFileViewerSelecting([store.workspaceURL]) }
    @objc private func copyBrowserInfo() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Aven\nChromium \(store.engine?.chromiumVersion ?? "Unavailable")\nBridge ABI \(store.engine?.bridgeVersion ?? 0)\n\(ProcessInfo.processInfo.operatingSystemVersionString)", forType: .string)
        store.showToast("Copied Aven Info", symbol: "doc.on.doc")
    }
    @objc private func toggleStayOnTop() { if let window = NSApp.keyWindow { window.level = window.level == .floating ? .normal : .floating } }
    private func openFile() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        let coordinator = activeGlances
        let session = coordinator.activeSession
        let browser = activeBrowser
        panel.begin { [weak browser] response in
            guard let browser, response == .OK, let url = panel.url else { return }
            if let session, coordinator.sessions[session.id] != nil { coordinator.navigate(url.absoluteString, session: session) }
            else {
                browser.store.commandBarEditsCurrentTab = false
                browser.store.navigate(url.absoluteString)
                browser.window?.makeKeyAndOrderFront(nil)
            }
        }
    }
    private func sharePage() {
        let page = activeGlances.activeSession?.page ?? activeBrowser.store.selectedPage
        guard let page, let url = page.url else { return }
        sharingPicker = NSSharingServicePicker(items: [url])
        sharingPicker?.show(relativeTo: NSRect(x: page.nativeView.bounds.midX, y: page.nativeView.bounds.maxY, width: 1, height: 1), of: page.nativeView, preferredEdge: .minY)
    }

    @objc private func runCommand(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let command = BrowserCommand(rawValue: id) else { return }
        if activeGlances.perform(command) { return }
        let browser = activeBrowser
        let store = browser.store
        switch command {
        case .newWindow: openRegularWindow()
        case .privateWindow: openPrivateWindow()
        case .settings: showSettings()
        case .glance: if !store.isPrivate { activeGlances.open() }
        case .openFile: openFile()
        case .sharePage: sharePage()
        case .clearArchive:
            AvenPrompt(
                title: "Clear archived tabs?",
                message:
                    "This removes archived tabs from every profile. Open tabs, pins, and downloaded files will stay.",
                accept: "Clear Archive", destructive: true
            ).confirm(in: browser.window) { store.performCommand(.clearArchive) }
        case .hideApp: NSApp.hide(sender)
        case .hideOthers: NSApp.hideOtherApplications(sender)
        case .quit: NSApp.terminate(sender)
        case .closeTab:
            guard let key = NSApp.keyWindow else { return }
            if key === browser.window {
                store.closeSelectedTab { [weak key] in key?.performClose(nil) }
            } else {
                key.performClose(sender)
            }
        case .closeWindow: NSApp.keyWindow?.performClose(sender)
        case .minimize: NSApp.keyWindow?.performMiniaturize(sender)
        case .fullscreen: NSApp.keyWindow?.toggleFullScreen(sender)
        case .pasteMatchingStyle:
            if !NSApp.sendAction(Selector((NSApp.keyWindow?.firstResponder is NSTextView) ? "pasteAsPlainText:" : "pasteAndMatchStyle:"), to: nil, from: sender) { NSSound.beep() }
        default:
            guard NSApp.keyWindow === browser.window else { return }
            store.performCommand(command)
            if command == .recentTab || command == .previousRecentTab { store.finishRecentTabs() }
        }
    }

    @objc private func moveSidebar() {
        let store = activeBrowser.store
        store.setSidebarPosition(store.sidebarPosition == .left ? .right : .left)
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let command = (menuItem.representedObject as? String).flatMap(BrowserCommand.init(rawValue:))
        if onboardingWindow != nil {
            return menuItem.action == #selector(showOnboarding) || BrowserMenuState.allowsDuringOnboarding(command)
        }
        let browser = activeBrowser
        let store = browser.store
        let key = NSApp.keyWindow
        if [#selector(openInternalPage(_:)), #selector(openExtensionPage(_:)), #selector(importWorkspaceLinks)]
            .contains(menuItem.action)
        {
            return !store.isPrivate
        }
        if menuItem.action == #selector(toggleStayOnTop) {
            menuItem.state = key?.level == .floating ? .on : .off
            return key != nil
        }
        if [#selector(assignProfile(_:)), #selector(focusSpace(_:)), #selector(focusTab(_:)), #selector(restoreArchived(_:))].contains(menuItem.action) {
            return key === browser.window && browser.window?.attachedSheet == nil
        }
        if menuItem.action == #selector(moveSidebar) {
            menuItem.title = store.sidebarPosition == .left ? "Move Sidebar to Right" : "Move Sidebar to Left"
        }
        guard let command else { return true }
        var state = BrowserMenuState()
        state.isPrivate = store.isPrivate
        state.hasKeyWindow = key != nil
        state.browserIsKey = key === browser.window
        state.browserHasSheet = browser.window?.attachedSheet != nil
        state.fullScreen = key?.styleMask.contains(.fullScreen) == true
        state.checkingQuit = checkingQuit
        state.openingPrivateWindow = openingPrivateWindow
        state.hasEngine = self.store.engine != nil
        state.regularWindowCount = regularChildren.count
        state.page = menuPage(store.selectedPage)
        if let session = activeGlances.activeSession {
            state.auxiliary = menuPage(session.page)
            state.auxiliaryHandlesCommand = activeGlances.handles(command)
        }
        state.spaceCount = store.workspace.spaces.count
        state.selectedTab = store.selectedTab
        state.sidebarVisible = store.sidebarVisible
        state.developerMode = store.developerMode
        state.findHasQuery = !store.findQuery.isEmpty
        state.canClear =
            command == .clearTabs && store.space.tabs.contains { !$0.pinned && store.pages[$0.id]?.audible != true }
        state.readerAvailable = command == .reader && store.canToggleReader
        state.hasArchive = store.workspace.archivedTabs?.isEmpty == false
        state.hasPins = command == .resetSpacePins && store.space.tabs.contains(where: \.pinned)
        state.canControlSplit = activeGlances.quickView == nil && store.canControlSplit
        state.canAddSplit = store.canAddSplit
        let status = state.status(for: command)
        if let title = status.title { menuItem.title = title }
        if let checked = status.checked { menuItem.state = checked ? .on : .off }
        return status.enabled
    }

    private func menuPage(_ page: AVPage?) -> MenuPageState {
        var state = MenuPageState()
        state.exists = page != nil
        state.hasURL = page?.url != nil
        state.canGoBack = page?.canGoBack == true
        state.canGoForward = page?.canGoForward == true
        state.loading = page?.loading == true
        state.zoom = page?.zoomFactor ?? 1
        return state
    }
    @objc private func about() {
        if aboutWindow == nil {
            aboutWindow = AboutWindowController(store: store)
        }
        aboutWindow?.showWindow(nil)
        aboutWindow?.window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private final class AvenApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var owner: AvenWindowController?
    let original: NSApplicationDelegate?

    init(owner: AvenWindowController, original: NSApplicationDelegate?) {
        self.owner = owner; self.original = original
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? { original }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        owner?.showFrontWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let owner else { return original?.applicationShouldTerminate?(sender) ?? .terminateNow }
        // Defer even synchronous approvals so AppKit has registered terminateLater first.
        DispatchQueue.main.async { [self] in
            owner.requestQuit { [self] allowed in
                guard allowed else { sender.reply(toApplicationShouldTerminate: false); return }
                let result = original?.applicationShouldTerminate?(sender) ?? .terminateNow
                if result != .terminateLater { sender.reply(toApplicationShouldTerminate: result == .terminateNow) }
            }
        }
        return .terminateLater
    }
}
