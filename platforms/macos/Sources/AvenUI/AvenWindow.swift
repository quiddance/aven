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
    #if AVEN_FOLIO
        // Start only the dedicated interface preview in Folios, leaving custom workspaces alone.
        let preview = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("preview-workspace.json")
        if let store = avenWindow?.store, store.workspaceURL == preview {
            do {
                try store.completeOnboarding()
                store.librarySection = .folios
            } catch {
                store.error = "Couldn’t prepare the Folio preview. " + error.localizedDescription
            }
        }
    #endif
    avenWindow?.presentAtLaunch()
    NSApp.activate(ignoringOtherApps: true)
}

@_cdecl("AvenUIStart")
public func avenUIStart(_ pointer: UnsafeMutableRawPointer) {
    MainActor.assumeIsolated {
        guard let engine = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? AVEngine else { return }
        let headless = EngineSmoke.isHeadless
        if ProcessInfo.processInfo.arguments.contains("--aven-smoke-headless") && !headless {
            NSApp.setActivationPolicy(.prohibited)
            fputs("Unsupported local headless smoke configuration\n", stderr)
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(headless ? .prohibited : .regular)
        avenWindow = AvenWindowController(engine: engine)
        if !headless {
            avenWindow?.presentAtLaunch()
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
            }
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
    MainActor.assumeIsolated { avenWindow?.reopen() }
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

    override var canBecomeKey: Bool { !EngineSmoke.isHeadless }
    override var canBecomeMain: Bool { !EngineSmoke.isHeadless }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        guard place == .out || !EngineSmoke.isHeadless else { return }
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
        let hit = contentView.hitTest(hitPoint)
        var ancestor = hit
        while let view = ancestor {
            if view is NSControl || view is NSTextView { return false }
            ancestor = view.superview
        }
        return !(hit is SplitTileControls.Grip)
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
    private var mainWindowObservation: AnyCancellable?
    private weak var lastBrowsingWindow: NSWindow?
    private(set) var glances: GlanceCoordinator!
    weak var commandInput: CommandBarInput.Coordinator?
    private var paletteMenuItems = [NSMenuItem]()
    private var shortcutItems = [BrowserCommand: NSMenuItem]()
    private var shortcutAliases = [NSMenuItem]()
    private var shortcutController = ShortcutController(platform: .macOS, available: \.isAvailableOnMac)
    private var effectiveShortcuts: [BrowserCommand: [ShortcutBinding]] { shortcutController.bindings }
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
    let tabDrag = TabDragSession()
    private var windowDrag: TabWindowDrag?
    private var openingPrivateWindow = false
    var acceptsTabWindowDrop: Bool {
        window?.isVisible == true && window?.attachedSheet == nil && !checkingQuit && onboardingWindow == nil
            && !store.commandBarPresented && store.librarySection == nil && glances?.quickView == nil
            && store.mediaLibrary.preview == nil && !store.selectingPageContent
    }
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
            .media, .spaces, .archive,
            .newWindow, .newTab, .openLocation, .settings, .fullscreen, .stop, .hideApp, .hideOthers, .minimize, .quit,
            .privateWindow,
        ] + BrowserCommand.splitPaneCommands

    func presentAtLaunch() {
        switch BrowserStartup.destination(
            engineAvailable: store.engine != nil, previewUpdate: CommandLine.arguments.contains("--preview-update"),
            onboardingPending: store.presentationWorkspace.onboardingPending == true, startupError: store.error != nil,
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
            #if AVEN_FOLIO
                if CommandLine.arguments.contains("--preview-folios"),
                    Bundle.main.object(forInfoDictionaryKey: "AvenDevelopmentBuild") as? Bool == true,
                    store.folios != nil, !store.isPrivate, !store.isSpaceLocked(store.space.id),
                    store.error == nil
                {
                    store.librarySection = .folios
                    store.selectedFolioID = nil
                }
            #endif
            showFrontWindow()
            startUpdates()
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.startup.showingOnboarding else { return }
                self.glances.restore()
            }
        }
    }

    func reopen() {
        if !store.onboardingPresented, let glance = lastBrowsingWindow?.windowController as? GlanceWindowController,
            glance.coordinator?.show(glance.session.id) == true
        {
            return
        }
        showFrontWindow()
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

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        guard let window, !window.isExcludedFromWindowsMenu else { return }
        NSApp.addWindowsItem(window, title: window.title, filename: false)
        NSApp.changeWindowsItem(window, title: window.title, filename: false)
    }

    func openExternal(_ url: URL, flags: NSEvent.ModifierFlags) {
        guard !startup.deferExternalOpen(.init(url: url, modifiers: flags.rawValue)) else { return }
        #if AVEN_FOLIO_FILES
            // Finder opens belong to a regular Library, regardless of the
            // active Glance or private window. Keep mixed batches in order.
            let browser = activeBrowser
            let owner = browser.store.isPrivate ? self : browser
            if FolioDocuments.accept(url, in: owner.store) {
                owner.presentBrowserWindow()
                return
            }
        #endif
        activeGlances.openExternal(url, flags: flags)
    }

    @objc private func showOnboarding() {
        presentOnboarding(replayIntro: false)
    }

    #if DEBUG
        @objc private func exploreAven() {
            presentOnboarding(replayIntro: true)
        }
    #endif

    private func presentOnboarding(replayIntro: Bool) {
        if let onboardingWindow {
            onboardingWindow.makeKeyAndOrderFront(nil)
            return
        }
        guard activeBrowser.window?.attachedSheet == nil else { return }
        if replayIntro { store.onboardingIntroPresented = true }
        let panel = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.windowSize),
            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Getting Started with Aven"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.appearance = NSAppearance(named: .aqua)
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
            let smoke = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--aven-smoke-result=") }
            let board =
                smoke ? NSPasteboard(name: .init("AvenSmoke-\(ProcessInfo.processInfo.processIdentifier)")) : .general
            let media =
                smoke
                ? ProcessInfo.processInfo.environment["AVEN_MEDIA_FIXTURE_DIR"].map {
                    MediaLibrary(roots: [URL(fileURLWithPath: $0)])
                } : nil
            store = AvenStore(
                engine: engine, stateURL: statePath, pasteboard: board, privateProfile: privateProfile,
                mediaLibrary: media,
                subscription: privateProfile == nil
                    ? BrowserModules.makeSubscription(monitor: engine != nil && !smoke) : nil)
        }
        let window = AvenBrowserWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
            styleMask: [.borderless, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = engine == nil ? "Aven — Interface Preview" : "Aven"
        window.titleVisibility = .hidden
        window.isExcludedFromWindowsMenu = false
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
        windowDrag = TabWindowDrag(controller: self, drag: tabDrag)
        tabDrag.windowDrag = windowDrag
        if store.isPrivate {
            window.title = "Aven — Private Browsing"
            window.appearance = NSAppearance(named: .darkAqua)
            window.isRestorable = false
            window.tabbingMode = .disallowed
            if let inheritedPosition = owner?.store.presentationWorkspace.sidebarPosition {
                store.setSidebarPosition(inheritedPosition)
            }
        }
        glances = GlanceCoordinator(store: store, registerGlobalShortcut: owner == nil && !store.isPrivate)
        glances.mainWindow = window
        glances.showMain = { [weak self] in self?.showFrontWindow() }
        if owner == nil, !store.isPrivate {
            mainWindowObservation = NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)
                .sink { [weak self] notification in
                    guard let window = notification.object as? NSWindow,
                        window is AvenBrowserWindow || window.windowController is GlanceWindowController
                    else { return }
                    self?.lastBrowsingWindow = window
                }
        }
        if store.isPrivate { store.tabSwitcherOwner = owner?.store }
        let hoverPreview = LinkHoverPreview(
            store: store, preferences: store.isPrivate ? { [weak owner] in
                owner?.store.preferences ?? BrowserPreferences()
            } : nil)
        hoverPreview.coordinator = glances
        let content = NSHostingView(
            rootView: AvenView(
                store: store, glances: glances, drag: tabDrag, updates: store.isPrivate ? nil : updates,
                restartToUpdate: { [weak self] in self?.restartToUpdate() },
                hoverPreview: hoverPreview
            ) { [weak window] in window })
        content.sizingOptions = []
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        window.contentView = content
        window.updateContentCorners()
        window.center()
        if let frame = restoredWindow?.frame { restoreFrame(frame) }
        browserFocusObservation = store.$focusBrowserRequest.dropFirst().sink { [weak self] _ in self?.showFrontWindow() }
        guard !store.isPrivate else { return }
        let root = owner ?? self
        store.showTabInNewWindow = { [weak root, weak store] tabID in
            guard let root, let store else { return }
            if store.isTabWindow { root.detachTab(tabID, from: store, at: NSEvent.mouseLocation) }
            else { root.openRegularWindow(tabID: tabID) }
        }
        if let owner {
            store.tabWindowDidEmpty = { [weak self, weak owner] in
                guard let self else { return }
                owner?.closeRegularWindow(self)
            }
            settingsObservation = store.$settingsPresented.removeDuplicates().sink { [weak owner, weak store] presented in
                guard presented else { return }
                DispatchQueue.main.async {
                    guard let store else { return }
                    store.settingsPresented = false
                    owner?.showSettings(from: store)
                }
            }
            return
        }
        regularGroup = RegularWindows(primary: store)
        regularGroup?.windowLayout = { [weak self] in
            guard let self else { return ([], nil, false) }
            return (self.regularChildren.compactMap(\.savedWindow), self.window?.frame, self.primaryHidden)
        }
        if let image = avenIcon(store.preferences.icon) {
            DockIconChoice.apply(store.preferences.icon, image: image)
        }
        settingsObservation = store.$settingsPresented.removeDuplicates().sink { [weak self] presented in
            guard presented else { return }; DispatchQueue.main.async { self?.showSettings() }
        }
        installMenu()
        shortcutObservation = store.$workspace.map { $0.shortcutOverrides(for: .macOS) }.removeDuplicates()
            .combineLatest(ShortcutKeyboard.shared.$layout)
            .map { saved, layout in layout.overrides(saved) }
            .removeDuplicates()
            .sink { [weak self] overrides in self?.applyShortcuts(overrides) }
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
            smoke = EngineSmoke(
                engine: engine, window: window, shortcutStore: store, hoverPreview: hoverPreview, drag: tabDrag)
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
        NSApp.removeWindowsItem(sender)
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
        store.clipboard.activate(for: store)
        if store.isPrivate { regularOwner?.store.clipboard.activate(for: store) }
        let menu = (regularOwner ?? self).spacesMenu
        menu?.supermenu?.items.first(where: { $0.submenu === menu })?.isHidden = !store.hasSpaceSidebar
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
            let states = store.presentationWorkspace.regularWindowStates ?? []
            if let frame = store.presentationWorkspace.primaryWindowFrame { restoreFrame(frame) }
            primaryHidden = store.presentationWorkspace.primaryWindowHidden == true && !states.isEmpty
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

    func detachTab(_ id: UUID, from source: AvenStore, at point: CGPoint) {
        let root = regularOwner ?? self
        guard root.onboardingWindow == nil, !root.checkingQuit, root.regularChildren.count < 32,
            let tab = source.tab(id), !tab.pinned, tab.liveItem == nil, !source.isPrivate,
            let space = source.space(containingTab: id)
        else { return }
        let child = AvenWindowController(engine: store.engine, owner: root)
        child.store.configureTabWindow([], spaceID: space.id)
        root.regularChildren.append(child)
        root.regularGroup?.add(child.store)
        guard source.moveTabToWindow(id, to: child.store) else {
            root.regularChildren.removeAll { $0 === child }
            root.regularGroup?.remove(child.store)
            child.shutdown()
            return
        }
        child.window?.title = "Aven — Tabs"
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }), let window = child.window {
            let area = screen.visibleFrame
            let size = CGSize(width: min(1000, area.width), height: min(740, area.height))
            let origin = CGPoint(
                x: min(max(area.minX, point.x - 160), area.maxX - size.width),
                y: min(max(area.minY, point.y - size.height + 28), area.maxY - size.height))
            window.setFrame(CGRect(origin: origin, size: size), display: false)
        }
        child.presentBrowserWindow()
        root.regularGroup?.saveLayout()
    }

    private func closeRegularWindow(_ browser: AvenWindowController) {
        guard regularChildren.contains(where: { $0 === browser }), !browser.checkingQuit else { return }
        browser.checkingQuit = true
        browser.glances.confirmQuit { [weak self, weak browser] allowed in
            guard let self, let browser else { return }
            browser.checkingQuit = false
            guard allowed else { return }
            browser.checkingQuit = true
            browser.store.closeTabWindowTabs { [weak self, weak browser] allowed in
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
    }

    func windowDidEnterFullScreen(_ notification: Notification) { updateWindowControls() }
    func windowDidExitFullScreen(_ notification: Notification) { updateWindowControls() }

    private func updateWindowControls() {
        (window as? AvenBrowserWindow)?.updateContentCorners()
        windowControls.update()
    }

    func shutdown() {
        tabDrag.cancel()
        let root = regularOwner ?? self
        if root.aboutWindow?.source === store {
            root.aboutWindow?.close()
            root.aboutWindow = nil
        }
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
        mainWindowObservation = nil; lastBrowsingWindow = nil
        glances?.shutdown()
        store.shutdown()
        window?.contentView = nil
        if let window { NSApp.removeWindowsItem(window) }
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
        let finish: (Bool) -> Void = { [self] allowed in
            checkingQuit = false
            completion(allowed)
        }
        guard let library = store.folios else { confirmPages(finish); return }
        library.confirmQuit(
            ask: { [self] count, respond in
                let parent = NSApp.keyWindow ?? onboardingWindow ?? window
                if parent?.isVisible == false || parent?.isMiniaturized == true {
                    parent?.deminiaturize(nil)
                    parent?.makeKeyAndOrderFront(nil)
                }
                AvenPrompt.unsavedFolios(count, restarting: updates.restarting)
                    .presentChoice(in: parent, alternateTitle: "Retry") { outcome in
                        // A retry or a change from another window can require a new sheet.
                        DispatchQueue.main.async {
                            switch outcome {
                            case .cancel: respond(.cancel)
                            case .accept: respond(.discard)
                            case .alternate: respond(.retry)
                            }
                        }
                    }
            }, checkPages: confirmPages, completion: finish)
    }

    private func confirmPages(_ completion: @escaping (Bool) -> Void) {
        store.confirmQuit { [self] allowed in
            guard allowed else { completion(false); return }
            let coordinators =
                [glances].compactMap { $0 } + regularChildren.compactMap(\.glances)
                + [privateWindow?.glances].compactMap { $0 }
            confirmGlances(coordinators) { [self] allowed in
                guard allowed, let privateWindow else { completion(allowed); return }
                privateWindow.store.confirmQuit(completion)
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
            privateWindow.showFrontWindow()
            return
        }
        let source = activeBrowser.store
        guard !openingPrivateWindow, !checkingQuit, let engine = store.engine,
            let profile = source.privateWindowProfile
        else { return }
        openingPrivateWindow = true
        store.privateWindowProfileID = profile.id
        engine.createPrivateSession(profile: profile.id.uuidString) { [weak self] engine, failure in
            MainActor.assumeIsolated {
                guard let self else { engine?.endPrivateSession(); return }
                self.openingPrivateWindow = false
                guard !self.checkingQuit, self.onboardingWindow == nil,
                    self.store.workspace.protectedSpace(forProfile: profile.id) == nil else {
                    self.store.privateWindowProfileID = nil
                    engine?.endPrivateSession(); return
                }
                guard let engine else {
                    self.store.privateWindowProfileID = nil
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
        store.privateWindowProfileID = nil
        store.clipboard.activate(for: store)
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
            let entry = NSMenuItem(
                title: command.title(on: .macOS),
                action: responderAction.map(NSSelectorFromString) ?? #selector(runCommand(_:)), keyEquivalent: "")
            entry.target = responderAction == nil ? self : nil
            entry.representedObject = command.rawValue
            entry.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            submenu.addItem(entry); shortcutItems[command] = entry
            return entry
        }
        func native(_ title: String, _ action: Selector, in submenu: NSMenu, target: AnyObject? = nil, object: Any? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = target; item.representedObject = object; submenu.addItem(item)
            paletteMenuItems.append(item)
        }
        func nested(_ title: String, in parent: NSMenu) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title); item.submenu = submenu; parent.addItem(item); return submenu
        }
        let app = section("Aven")
        let aboutItem = NSMenuItem(title: "About Aven", action: #selector(about), keyEquivalent: "")
        aboutItem.target = self; app.addItem(aboutItem); paletteMenuItems.append(aboutItem)
        command(.settings, in: app)
        if store.engine == nil {
            native("Preview App Update", #selector(previewAppUpdate), in: app, target: self)
        }
        native("Set as Default Browser…", #selector(makeDefaultBrowser), in: app, target: self)
        native("Import from Another Browser…", #selector(importWorkspaceLinks), in: app, target: self)
        addExploreMenuItem(
            to: app,
            developmentBuild: Bundle.main.object(forInfoDictionaryKey: "AvenDevelopmentBuild") as? Bool == true)
        app.addItem(.separator())
        NSApp.servicesMenu = nested("Services", in: app)
        app.addItem(.separator())
        command(.hideApp, in: app); command(.hideOthers, in: app)
        native("Show All", #selector(NSApplication.unhideAllApplications(_:)), in: app)
        app.addItem(.separator())
        command(.quit, in: app)
        let file = section("File")
        for action in [BrowserCommand.newTab, .newWindow, .glance, .newProfile, .openLocation, .openFile] {
            command(action, in: file)
        }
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
        for action in [BrowserCommand.copyURL, .copyExactURL, .copyMarkdown, .copyQuote, .pasteAsTab] {
            command(action, in: edit)
        }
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
        move.target = self; view.addItem(move); paletteMenuItems.append(move)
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
        native("Send Feedback…", #selector(sendFeedback), in: help, target: self)
        native("Aven Info…", #selector(about), in: help, target: self)
        let troubleshooting = nested("Troubleshooting", in: help)
        native("Reveal Aven Workspace", #selector(revealWorkspace), in: troubleshooting, target: self)
        native("Copy Aven Info", #selector(copyBrowserInfo), in: troubleshooting, target: self)
        native("Browser Diagnostics", #selector(openInternalPage(_:)), in: troubleshooting, target: self, object: "chrome://version")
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
        shortcutController = ShortcutController(platform: .macOS, overrides: overrides, available: \.isAvailableOnMac)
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
        let binding = ShortcutKeyboard.shared.layout.binding(for: event)
        let translated = binding != ShortcutBinding(event.charactersIgnoringModifiers ?? "", event.modifierFlags)
        if translated, (keyWindow.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
        if let dismiss = (keyWindow as? AvenPopoverWindow)?.popoverRegion?.dismiss {
            if effectiveShortcuts[.dismissFeature]?.contains(binding) == true,
                (keyWindow.firstResponder as? NSTextView)?.hasMarkedText() != true
            {
                if !event.isARepeat { dismiss() }
                return nil
            }
            return event
        }
        if keyWindow === browser.window, store.commandBarPresented, !store.isPrivate,
            let input = browser.commandInput, let editor = input.field?.currentEditor() as? NSTextView,
            keyWindow.firstResponder === editor, !editor.hasMarkedText(), editor.string.isEmpty,
            let index = CommandBar.historyIndex(binding), input.parent.selectHistory?(index) == true
        {
            return nil
        }
        let command =
            (store.recentTabIDs.isEmpty
            ? shortcutController : self.store.shortcutController(scope: .recentTabs)).command(matching: binding)
        // Docked DevTools has no Chrome BrowserWindow to return unhandled keystrokes to AppKit.
        if command == .paste, let item = shortcutItems[.paste],
            let page = activeGlances.activeSession?.page ?? store.selectedPage,
            Self.pasteInDockedInspector(item, host: page.nativeView, window: keyWindow)
        {
            return nil
        }
        // Resolve these commands before Chromium's inspector can take the keystroke.
        if let command, Self.windowShortcuts.contains(command),
            let item = shortcutItems[command], validateMenuItem(item)
        {
            if !event.isARepeat || (command != .developerTools && command != .developerMode) { runCommand(item) }
            return nil
        }
        // AppKit menu equivalents can miss a chord when the active input source
        // produces a different character. Keep editing actions on the responder chain.
        if translated, store.recentTabIDs.isEmpty, let command,
            command != .recentTab, command != .previousRecentTab,
            let item = shortcutItems[BrowserCommand.legacySpaceEditorCommands.contains(command) ? .editSpace : command],
            let selector = item.action, validateMenuItem(item),
            NSApp.sendAction(selector, to: item.target, from: item)
        {
            return nil
        }
        guard keyWindow === browser.window else { return event }
        if effectiveShortcuts[.dismissFeature]?.contains(binding) == true {
            guard activeGlances.activeSession == nil, !event.isARepeat,
                (keyWindow.firstResponder as? NSTextView)?.hasMarkedText() != true
            else { return event }
            #if AVEN_FOLIO
                if let text = keyWindow.firstResponder as? FolioTextView {
                    text.cancelOperation(nil)
                    return nil
                }
                if let canvas = keyWindow.firstResponder as? FolioMetalView, canvas.cancelGesture() { return nil }
                var view = keyWindow.firstResponder as? NSView
                while let current = view {
                    if let player = current as? FolioInlinePlayer {
                        player.hidePlayer()
                        return nil
                    }
                    view = current.superview
                }
            #endif
            if store.dismissActiveFeature() {
                recentModifiers = []
                return nil
            }
            if !store.selectedSidebarTabIDs.isEmpty {
                store.clearTabSelection()
                return nil
            }
        }
        if !store.recentTabIDs.isEmpty, command == .closeRecentTab {
            if store.recentTabIDs.indices.contains(store.recentTabIndex) { store.closeTab(store.recentTabIDs[store.recentTabIndex]) }
            return nil
        }
        if let command, command == .recentTab || command == .previousRecentTab {
            store.performCommand(command)
            recentModifiers = binding.flags.intersection([.control, .command, .option])
            if recentModifiers.isEmpty { store.finishRecentTabs() }
            return nil
        }
        return event
    }

    static func pasteInDockedInspector(_ item: NSMenuItem, host: NSView, window: NSWindow) -> Bool {
        // AVPageImpl.layoutContent places the inspector below the inspected page in the host.
        guard host.window === window, host.subviews.count == 2, let inspector = host.subviews.first,
            let responder = window.firstResponder as? NSView, !responder.isHiddenOrHasHiddenAncestor,
            responder === inspector || responder.isDescendant(of: inspector),
            let action = item.action, responder.responds(to: action)
        else { return false }
        return NSApp.sendAction(action, to: responder, from: item)
    }

    private func showSettings(from source: AvenStore? = nil) {
        store.settingsPresented = false
        guard onboardingWindow == nil else { return }
        store.settingsWindowVisible = true
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(store: store, updates: updates) { [weak self] in
                self?.glances.open()
            }
        }
        let browser = source ?? activeBrowser.store
        settingsWindow?.setBrowserSource(browser)
        if browser.privacySettingsRequested {
            browser.privacySettingsRequested = false
            settingsWindow?.select(.privacy)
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
            let rows = store.presentationWorkspace.spaceMenuRows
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
            for row in store.presentationWorkspace.profileMenuRows(inSpace: store.space.id) {
                let item = NSMenuItem(title: row.title, action: #selector(assignProfile(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = ["profile": row.id, "space": store.space.id]
                item.state = row.selected ? .on : .off
                menu.addItem(item)
            }
        } else if menu === tabListMenu {
            menu.items.filter { $0.action == #selector(focusTab(_:)) }.forEach(menu.removeItem)
            let rows = store.presentationWorkspace.tabMenuRows(
                inSpace: store.space, selectedTab: store.selectedTab?.id,
                openTabIDs: store.openSidebarTabIDs(in: store.space))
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
            for row in store.presentationWorkspace.recentArchiveMenuRows {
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
        case .settings: showSettings(from: store)
        case .glance: if !store.isPrivate { activeGlances.open() }
        case .openFile: openFile()
        case .sharePage: sharePage()
        case .clearArchive:
            let expected = store.presentationWorkspace.archivedTabs?.map { [$0.id, $0.profileID, $0.tab.id] }
            AvenPrompt(
                title: "Clear archived tabs?",
                message:
                    "This removes archived tabs and their saved navigation from all unlocked profiles. "
                    + "Locked profiles, open tabs, pins, and downloaded files will stay.",
                accept: "Clear Archive", destructive: true
            ).confirm(in: browser.window) {
                let current = store.presentationWorkspace.archivedTabs?.map { [$0.id, $0.profileID, $0.tab.id] }
                guard current == expected else {
                    store.showToast("The archive changed. Review it and try again.", symbol: "exclamationmark.triangle")
                    return
                }
                store.performCommand(.clearArchive)
            }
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

    func addExploreMenuItem(to menu: NSMenu, developmentBuild: Bool) {
        #if DEBUG
            guard developmentBuild else { return }
            let item = NSMenuItem(title: "Explore Aven…", action: #selector(exploreAven), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        #endif
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let command = (menuItem.representedObject as? String).flatMap(BrowserCommand.init(rawValue:))
        if onboardingWindow != nil {
            #if DEBUG
                if menuItem.action == #selector(exploreAven) { return true }
            #endif
            return menuItem.action == #selector(showOnboarding) || BrowserMenuState.allowsDuringOnboarding(command)
        }
        let browser = activeBrowser
        let store = browser.store
        let key = NSApp.keyWindow
        if menuItem.action == #selector(sendFeedback) {
            return key === browser.window && browser.window?.attachedSheet == nil && FeedbackSheet.available(store)
        }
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
        if !store.hasSpaceSidebar
            && [.newSpace, .newFolder, .pinTab, .nextSpace, .previousSpace, .spaces].contains(command)
        {
            return false
        }
        if let session = activeGlances.activeSession {
            if [.copyURL, .copyExactURL, .copyMarkdown].contains(command) {
                return session.copyableURL(in: activeGlances.store) != nil
                    && (key?.firstResponder as? NSTextView)?.hasMarkedText() != true
            }
        }
        let state = menuState(for: command)
        let status = state.status(for: command)
        if let title = status.title { menuItem.title = title }
        if let checked = status.checked { menuItem.state = checked ? .on : .off }
        return status.enabled
    }

    private func menuState(for command: BrowserCommand? = nil) -> BrowserMenuState {
        let browser = activeBrowser
        let store = browser.store
        let key = NSApp.keyWindow
        var state = BrowserMenuState()
        state.isPrivate = store.isPrivate
        state.hasKeyWindow = key != nil
        state.browserIsKey = key === browser.window
        state.browserHasSheet = browser.window?.attachedSheet != nil
        state.fullScreen = key?.styleMask.contains(.fullScreen) == true
        state.checkingQuit = checkingQuit
        state.openingPrivateWindow = openingPrivateWindow
        state.hasEngine = self.store.engine != nil
        if command == nil || command == .privateWindow, privateWindow == nil, store.privateWindowProfile == nil {
            state.hasEngine = false
        }
        state.regularWindowCount = regularChildren.count
        state.page = MenuPageState(page: store.selectedPage)
        state.page.canGoBack = store.canGoBack
        if let session = activeGlances.activeSession {
            state.auxiliary = MenuPageState(page: session.page)
            state.auxiliaryHandlesCommand = command.map { activeGlances.handles($0) } ?? false
        }
        state.spaceCount = store.presentationWorkspace.spaces.count
        state.selectedTab = store.selectedTab
        state.sidebarVisible = store.sidebarVisible
        state.developerMode = store.developerMode
        state.findHasQuery = !store.findQuery.isEmpty
        state.canClear =
            (command == nil || command == .clearTabs) && store.canClearTabs(inSpace: store.space.id)
        state.readerAvailable = (command == nil || command == .reader) && store.canToggleReader
        state.hasArchive = store.presentationWorkspace.archivedTabs?.isEmpty == false
        state.hasPins = (command == nil || command == .resetSpacePins) && store.space.hasPins
        state.canControlSplit = activeGlances.quickView == nil && store.canControlSplit
        state.canAddSplit = store.canAddSplit
        return state
    }

    func commandActions() -> [CommandAction] {
        let root = regularOwner ?? self
        let state = root.menuState()
        let workspace = store.presentationWorkspace
        let bindings = root.effectiveShortcuts
        let space = store.space
        let tabs = space.sidebarTabIDs(openTabIDs: store.openSidebarTabIDs(in: space))
        var actions = BrowserCommand.allCases.compactMap { command -> CommandAction? in
            var title: String?
            var restriction: String?
            if command.requiresRegularWorkspace && !store.hasSpaceSidebar {
                restriction = "Regular Spaces only"
            } else if let index = BrowserCommand.numberedSpaces.firstIndex(of: command) {
                if workspace.spaces.indices.contains(index) {
                    title = workspace.shortcutTitle(command)
                } else {
                    restriction = "No Space at this position"
                }
            } else if let index = BrowserCommand.numberedTabs.firstIndex(of: command) {
                if tabs.indices.contains(index), let tab = store.tab(tabs[index]) {
                    title = "Go to Tab \(index + 1) · \(tab.displayTitle)"
                } else {
                    restriction = "No tab at this position"
                }
            } else if command == .lastTab && tabs.isEmpty {
                restriction = "Open a tab first"
            }
            var shortcuts = bindings[command] ?? []
            if command == .editSpace {
                shortcuts += BrowserCommand.legacySpaceEditorCommands.flatMap { bindings[$0] ?? [] }
            }
            return CommandAction.browser(
                command, state: state, bindings: shortcuts, title: title, restriction: restriction)
        }
        for item in root.paletteMenuItems {
            let enabled = item.target !== root || root.validateMenuItem(item)
            actions.append(
                CommandAction(
                    .menu(item.title), item.title,
                    category: item.menu?.title ?? "Menu", unavailable: enabled ? nil : "Unavailable here"))
        }
        actions += CommandAction.settings(account: SettingsNavigation.accountStatus(managedProvider))
        let tab = store.selectedTab
        if !store.isPrivate {
            actions += CommandAction.chromium
            actions.append(CommandAction.siteSettings(for: tab))
        }
        guard store.hasSpaceSidebar else { return actions }
        let reason = tab == nil ? "Select a tab first" : tab?.liveItem != nil ? "Keep as a regular pin first" : nil
        let moveReason = tab?.isSharedEssential == true ? "Already shared across Spaces" : reason
        for target in workspace.spaces where target.id != space.id {
            if !store.isSpaceLocked(target.id) {
                actions.append(
                    CommandAction(
                        .move(target.id), "Move Tab to \(target.name)", category: "Space",
                        keywords: "move to space", unavailable: moveReason))
            }
        }
        if tab?.liveItem != nil {
            actions.append(CommandAction(.keepPin, "Keep as Regular Pin"))
        }
        let tree = FolderTree(pathsIn: space)
        for folder in space.folders where folder.live == nil && folder.id != tab?.folderID {
            actions.append(
                CommandAction(
                    .folder(folder.id), "Move Tab to \(tree.label(folder.id))", category: "Folder",
                    keywords: "move to folder pin", unavailable: reason))
        }
        if tab?.folderID != nil {
            actions.append(CommandAction(.folder(nil), "Move Out of Folder", unavailable: reason))
        }
        actions.append(CommandAction(.moveNew, "Move Tab to New Space…", unavailable: moveReason))
        for target in workspace.spaceMenuRows.dropFirst(BrowserCommand.numberedSpaces.count) {
            actions.append(CommandAction(.focusSpace(target.id), "Go to “\(target.title)”", category: "Space"))
        }
        for profile in workspace.profileMenuRows(inSpace: space.id) {
            actions.append(CommandAction(.profile(profile.id), "Set Profile to \(profile.title)", category: "Space"))
        }
        actions.append(
            CommandAction(.changeIcon, "Change Tab Icon…", unavailable: tab == nil ? "Select a tab first" : nil))
        actions.append(
            CommandAction(
                .editPin, "Edit Pinned URL…", unavailable: tab?.pinned == true ? reason : "Select a pin first"))
        actions.append(
            CommandAction(
                .toggleEssential, tab?.isEssential == true ? "Remove from Essentials" : "Add to Essentials",
                unavailable: reason))
        actions.append(
            CommandAction(
                .originalURL, "Reset to Original URL",
                unavailable: tab?.isAwayFromPinnedURL == true ? nil : "No changed URL"))
        if store.showTabInNewWindow != nil {
            actions.append(
                CommandAction(
                    .newWindowForTab, "Show Tab in New Window",
                    unavailable: tab == nil ? "Select a tab first" : nil))
        }
        return actions
    }

    func performAction(_ action: CommandAction, profile: UUID, edit: (TabEdit) -> Void) {
        let root = regularOwner ?? self
        guard root.activeBrowser === self, window?.isKeyWindow == true, window?.attachedSheet == nil,
            !store.isSpaceLocked(store.space.id), action.unavailable == nil
        else { return }
        let id = store.selectedTab?.id
        switch action.target {
        case .command(.dismissFeature):
            store.selectedPage?.focus()
        case .command(let command):
            guard let item = root.shortcutItems[command], root.validateMenuItem(item) else { return }
            root.invokeMenuAction(item)
        case .menu(let name):
            guard let item = root.paletteMenuItems.first(where: { $0.title == name }),
                item.target !== root || root.validateMenuItem(item)
            else { return }
            root.invokeMenuAction(item)
        case .settings(let section):
            guard section.isAvailable(account: SettingsNavigation.accountStatus(managedProvider)) else { return }
            root.showSettings(from: store)
            root.settingsWindow?.select(section)
        case .chromium(let address):
            guard !store.isPrivate, store.isProfileAccessible(profile) else { return }
            store.openCommandSettings(address, profile: profile)
        case .siteSettings:
            if let id, !store.isPrivate { store.openSiteSettings(forTab: id) }
        case .keepPin:
            if let id { store.keepLiveItemAsPin(id) }
        case .folder(let folder):
            if let id { store.moveTab(id, toFolder: folder) }
        case .move(let target):
            if let id { store.moveTab(id, toSpace: target) }
        case .focusSpace(let target):
            store.selectSpace(target)
        case .profile(let profile):
            store.assignProfile(profile, toSpace: store.space.id)
        case .moveNew: if let id { edit(.newSpace(id)) }
        case .changeIcon: if let id { edit(.icon(id)) }
        case .editPin: if let id { edit(.address(id)) }
        case .originalURL: if let id { store.returnToPinnedURL(id) }
        case .toggleEssential:
            if let id { store.placeTab(id, in: store.selectedTab?.isEssential == true ? .tabs : .essentials) }
        case .newWindowForTab: if let id { store.showTabInNewWindow?(id) }
        }
    }

    private func invokeMenuAction(_ item: NSMenuItem) {
        guard let selector = item.action else { return }
        if item.target == nil
            || item.action == #selector(runCommand(_:))
                && item.representedObject as? String == BrowserCommand.pasteMatchingStyle.rawValue
        {
            activeBrowser.store.selectedPage?.focus()
        }
        if !NSApp.sendAction(selector, to: item.target, from: item) { NSSound.beep() }
    }

    @objc private func sendFeedback() {
        let browser = activeBrowser
        guard NSApp.keyWindow === browser.window else { return }
        FeedbackSheet.present(in: browser.window, store: browser.store)
    }

    @objc private func about() {
        let source = activeBrowser.store
        let eligible = FeedbackSheet.available(source)
        let owner = source.isPrivate ? store : source
        if let aboutWindow {
            if NSApp.keyWindow !== aboutWindow.window {
                aboutWindow.configure(store: owner, offersFeedback: eligible)
            }
        } else {
            aboutWindow = AboutWindowController(store: owner, offersFeedback: eligible)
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
        owner?.reopen()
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
