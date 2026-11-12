import AppKit
import AvenBridge
import AvenKit
import Carbon
import Combine
import SwiftUI

@MainActor
final class GlanceSession: ObservableObject, Identifiable {
    nonisolated let id: UUID
    @Published var record: GlanceRecord
    @Published var page: AVPage?
    @Published var error: String?
    @Published var addressFocusRequest = 0
    @Published var editingAddress = false
    @Published var phase = QuickViewPhase.origin
    @Published var contentRevealed = false
    @Published var closeHighlighted = false
    var openingScreenPoint: NSPoint?
    var closing = false
    let quickView: Bool
    let sourceID: UUID?
    init(record: GlanceRecord, quickView: Bool, sourceID: UUID? = nil) { self.id = record.id; self.record = record; self.quickView = quickView; self.sourceID = sourceID }
}

@MainActor
final class GlanceCoordinator: NSObject, ObservableObject {
    let store: AvenStore
    @Published var quickView: GlanceSession?
    private(set) var sessions: [UUID: GlanceSession] = [:]
    private var windows: [UUID: GlanceWindowController] = [:]
    private var subscription: AnyCancellable?
    private var timer: Timer?
    private var keyboardMonitor: Any?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    var showMain: (() -> Void)?
    weak var mainWindow: NSWindow?
    init(store: AvenStore, registerGlobalShortcut: Bool = true) {
        self.store = store
        super.init()
        store.auxiliaryPageChanged = { [weak self] in self?.changed($0) }
        store.ownsAuxiliaryPage = { [weak self] identifier in
            UUID(uuidString: identifier).map { self?.sessions[$0] != nil } ?? false
        }
        store.auxiliaryPageClosed = { [weak self] in if let id = UUID(uuidString: $0) { self?.close(id) } }
        store.auxiliaryPageActivated = { [weak self] identifier in
            guard let self, let id = UUID(uuidString: identifier) else { return }
            NSApp.activate(ignoringOtherApps: true)
            if self.quickView?.id == id {
                if let source = self.quickView?.sourceID { self.show(source) }
                else { self.showMain?() }
            }
            else { self.show(id) }
            self.sessions[id]?.page?.focus()
        }
        store.auxiliaryPageCreated = { [weak self] page, profile, opener in
            guard let self, !self.store.isPrivate, !self.store.onboardingPresented,
                  let openerID = UUID(uuidString: opener), let profileID = UUID(uuidString: profile),
                  (self.sessions[openerID]?.record.profileID ?? self.store.profile(forTab: openerID)) == profileID else { return false }
            if let url = page.openingURL ?? page.url, let mode = self.store.linkPresentation(url, opener: openerID, modifiers: NSEvent.ModifierFlags(rawValue: page.openingModifiers), fromContextMenu: page.openedFromContextMenu, opensNewPage: true) {
                self.present(page: page, profileID: profileID, asQuickView: mode == .quickView, sourceID: self.sessions[openerID] != nil ? openerID : nil)
                return true
            }
            guard self.sessions[openerID] != nil else { return false }
            self.present(page: page, profileID: profileID); return true
        }
        if !store.isPrivate {
            store.linkHandler = { [weak self] url, opener, flags, point in self?.handleLink(url, opener: opener, flags: NSEvent.ModifierFlags(rawValue: flags), screenPoint: point) ?? false }
        }
        store.auxiliaryWebsiteNavigation = { [weak self] id, url, profile, canReopen in
            guard let self, let session = self.sessions[id] else { return }
            guard canReopen else {
                session.error = "Open this site in its assigned profile before submitting."
                return
            }
            let quick = session.quickView
            let source = session.sourceID
            let point = session.openingScreenPoint
            self.close(id, archive: false) { [weak self] allowed in
                guard let self, allowed, self.store.websiteProfile(for: url) == profile else { return }
                self.open(url, profileID: profile, asQuickView: quick, sourceID: source, screenPoint: point, webLink: true)
            }
        }
        store.auxiliaryEscapePressed = { [weak self] in self?.escapePressed($0) ?? false }
        store.auxiliaryEscapeUnhandled = { [weak self] in self?.escapeUnhandled($0) ?? false }
        let hotKeyState = store.$workspace.combineLatest(store.$shortcutRecording).map { workspace, recording -> HotKeyState in
            HotKeyState(enabled: (workspace.preferences?.glanceGlobalShortcut ?? false) && !recording, binding: ShortcutCatalog.resolve(workspace.shortcutOverrides)[BrowserCommand.glance]?.first)
        }.removeDuplicates()
        if registerGlobalShortcut {
            subscription = hotKeyState.sink { [weak self] state in self?.configureHotKey(state.enabled, binding: state.binding) }
        }
        if !store.isPrivate {
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.archiveInactive() } }
        }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, !self.store.shortcutRecording, NSApp.isActive, NSApp.modalWindow == nil,
                    let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil,
                    (window as? AvenPopoverWindow)?.popoverRegion?.dismiss == nil,
                    let session = self.activeSession, session.quickView || session.editingAddress,
                    (window.firstResponder as? NSTextView)?.hasMarkedText() != true
                else { return false }
                let binding = ShortcutBinding(event.charactersIgnoringModifiers ?? "", event.modifierFlags)
                guard self.store.shortcuts(for: .dismissFeature).contains(binding) else { return false }
                if event.isARepeat { return true }
                if session.editingAddress {
                    session.editingAddress = false
                    session.page?.focus()
                    return true
                }
                // Let the native page distinguish an unhandled Escape from a page that captures it.
                if binding == .escape, let native = session.page?.nativeView,
                    let responder = window.firstResponder as? NSView,
                    responder === native || responder.isDescendant(of: native)
                {
                    return false
                }
                self.close(session.id)
                return true
            }
            return handled ? nil : event
        }
    }
    func restore() {
        let records = store.workspace.glances ?? []
        for record in records {
            guard sessions[record.id] == nil else { continue }
            let hours = store.preferences.glanceArchiveHours
            if hours > 0 && Date().timeIntervalSince(record.updatedAt) > Double(hours) * 3600 { store.removeGlance(record.id, archive: true) }
            else if store.preferences.restoreSession { create(record, quickView: false) }
            else { store.removeGlance(record.id, archive: true) }
        }
    }
    func open(
        _ url: URL? = nil, profileID: UUID? = nil, asQuickView: Bool = false, sourceID: UUID? = nil,
        screenPoint: NSPoint? = nil, webLink: Bool = false
    ) {
        guard !store.onboardingPresented, !store.isPrivate || asQuickView else { return }
        let sourceID = quickViewOwner(sourceID)
        let url = url ?? URL(string: "about:blank")!
        guard NavigationInput.isAllowed(url) else { return }
        let profile = store.websiteProfile(for: url) ?? profileID ?? store.space.profileID
        if !asQuickView, let existing = sessions.values.first(where: { !$0.quickView && $0.record.profileID == profile && $0.record.url == url && url.absoluteString != "about:blank" }) {
            show(existing.id); return
        }
        if asQuickView, let quickView {
            close(quickView.id) { [weak self] allowed in
                if allowed {
                    self?.open(
                        url, profileID: profile, asQuickView: true, sourceID: sourceID,
                        screenPoint: screenPoint, webLink: webLink)
                }
            }
            return
        }
        var record = GlanceRecord(url: url, title: url.host ?? "Glance", profileID: profile)
        record.pendingWebNavigation = webLink ? true : nil
        create(record, quickView: asQuickView, sourceID: sourceID, screenPoint: screenPoint)
    }
    private func create(
        _ original: GlanceRecord, quickView isQuickView: Bool, sourceID: UUID? = nil, screenPoint: NSPoint? = nil
    ) {
        var resolved = original
        if let profile = store.websiteProfile(for: original.url), profile != original.profileID {
            resolved.profileID = profile
            resolved.title = original.url.host ?? "Glance"
        }
        let record = resolved
        let session = GlanceSession(record: record, quickView: isQuickView, sourceID: sourceID)
        session.openingScreenPoint = screenPoint
        sessions[session.id] = session
        if isQuickView { quickView = session }
        else { store.saveGlance(record); let window = GlanceWindowController(session: session, coordinator: self); windows[session.id] = window; window.showWindow(nil); window.window?.makeKeyAndOrderFront(nil) }
        guard let engine = store.engine else { session.error = isQuickView ? "Quick View needs the Chromium engine." : "Glance needs the Chromium engine."; return }
        engine.createPage(session.id.uuidString, profile: record.profileID.uuidString) { [weak self, weak session] page, failure in
            MainActor.assumeIsolated {
                guard let self, let session, self.sessions[record.id] != nil else { engine.closePage(record.id.uuidString); return }
                if let failure { session.error = failure; return }
                page?.ignoresSiteStyles = isQuickView
                session.page = page
                if record.pendingWebNavigation == true { page?.loadWebLink(record.url) } else { page?.load(record.url) }
                page?.setVisible(true)
            }
        }
    }
    func expandHoverPreview(_ preview: LinkHoverPreview.Preview) {
        guard let page = preview.page else {
            open(preview.url, profileID: preview.profile, asQuickView: true, screenPoint: preview.anchor, webLink: true)
            return
        }
        page.promoteLinkPreview()
        present(page: page, profileID: preview.profile, asQuickView: true, screenPoint: preview.anchor, fallbackURL: preview.url)
    }
    private func present(
        page: AVPage, profileID: UUID, asQuickView: Bool = false, sourceID: UUID? = nil,
        screenPoint: NSPoint? = nil, fallbackURL: URL? = nil
    ) {
        guard !store.onboardingPresented else { store.engine?.closePage(page.identifier); return }
        let sourceID = quickViewOwner(sourceID)
        if asQuickView, let quickView {
            close(quickView.id) { [weak self] allowed in
                self?.present(
                    page: page, profileID: profileID, asQuickView: allowed, sourceID: sourceID,
                    screenPoint: screenPoint, fallbackURL: fallbackURL)
            }
            return
        }
        guard let id = UUID(uuidString: page.identifier) else { store.engine?.closePage(page.identifier); return }
        let address = page.url ?? page.openingURL ?? fallbackURL ?? URL(string: "about:blank")!
        page.ignoresSiteStyles = asQuickView
        var record = GlanceRecord(url: address, title: page.title, profileID: profileID); record.id = id
        let session = GlanceSession(record: record, quickView: asQuickView, sourceID: sourceID); session.openingScreenPoint = screenPoint ?? page.openingScreenPoint?.pointValue; session.page = page; sessions[id] = session
        if asQuickView { quickView = session }
        else {
            store.saveGlance(record)
            let window = GlanceWindowController(session: session, coordinator: self); windows[id] = window; window.showWindow(nil); window.window?.makeKeyAndOrderFront(nil)
        }
        page.setVisible(true)
    }
    private func quickViewOwner(_ id: UUID?) -> UUID? {
        guard let id, let source = sessions[id] else { return id }
        return source.quickView ? source.sourceID : id
    }
    func openExternal(_ url: URL, flags: NSEvent.ModifierFlags = []) {
        if let target = store.trafficSpace(for: url) { store.openURL(url, inSpace: target.id); showMain?(); return }
        if store.preferences.externalLinksInGlance || (store.preferences.glanceModifierClick && flags.isSuperset(of: [.command, .option])) { open(url); return }
        let destination = store.preferences.defaultLinkSpaceID.flatMap { id in store.workspace.spaces.first { $0.id == id } } ?? store.space
        store.openURL(url, inSpace: destination.id); showMain?()
    }
    private func handleLink(_ url: URL, opener: String, flags: NSEvent.ModifierFlags, screenPoint: NSPoint) -> Bool {
        guard let id = UUID(uuidString: opener), let mode = store.linkPresentation(url, opener: id, modifiers: flags),
              let profile = sessions[id]?.record.profileID ?? store.profile(forTab: id) else { return false }
        let sourceID = sessions[id] != nil ? id : nil
        DispatchQueue.main.async { [weak self] in
            self?.open(
                url, profileID: profile, asQuickView: mode == .quickView, sourceID: sourceID,
                screenPoint: screenPoint, webLink: true)
        }
        return true
    }
    func navigate(_ text: String, session: GlanceSession) {
        switch NavigationInput.resolve(text, searchEngine: store.profilePreferences(session.record.profileID).searchEngine) {
        case .page(let url):
            session.record.pendingWebNavigation = nil
            session.page?.load(url)
        case .search(let url):
            session.record.pendingWebNavigation = nil
            session.page?.load(store.engine?.searchURL(for: text, profile: session.record.profileID.uuidString) ?? url)
        case .application(let url, let handler): NSWorkspace.shared.open([url], withApplicationAt: handler, configuration: .init()) { [weak session] _, failure in if let failure { Task { @MainActor in session?.error = failure.localizedDescription } } }
        case nil: session.error = "This address is invalid or has no application available to open it."
        }
    }
    func changed(_ identifier: String) {
        guard let id = UUID(uuidString: identifier), let session = sessions[id], let page = session.page else { return }
        session.objectWillChange.send()
        let pending = session.record.pendingWebNavigation == true
        if let url = page.url, NavigationInput.isAllowed(url),
            !pending || (!page.loading && page.failure == nil && page.committedURL == url && WebsiteProfile.host(of: url) != nil)
        {
            session.record.url = url
            session.record.pendingWebNavigation = nil
        }
        if !page.title.isEmpty { session.record.title = page.title }
        if !session.quickView { store.saveGlance(session.record) }
    }
    func touched(_ id: UUID) { guard let session = sessions[id] else { return }; session.record.updatedAt = Date(); if !session.quickView { store.saveGlance(session.record) } }
    func close(_ id: UUID, archive: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard let session = sessions[id], !session.closing else { completion?(false); return }
        if let child = quickView, child.sourceID == id {
            close(child.id) { [weak self] allowed in
                if allowed { self?.close(id, archive: archive, completion: completion) } else { completion?(false) }
            }
            return
        }
        session.closing = true
        let finish: (Bool) -> Void = { [weak self] allowed in
            guard let self else { completion?(false); return }
            guard allowed else { session.closing = false; completion?(false); return }
            let remove = {
                session.page?.setVisible(false); self.windows.removeValue(forKey: id)?.window?.close()
                if self.quickView?.id == id { self.quickView = nil }
                self.sessions.removeValue(forKey: id); self.store.engine?.closePage(id.uuidString)
                self.store.removeGlance(id, archive: archive && !session.quickView)
                if session.quickView { (session.sourceID.flatMap { self.sessions[$0]?.page } ?? self.store.selectedPage)?.focus() }
                completion?(true)
            }
            if session.quickView { self.animate(session, to: .origin, completion: remove) } else { remove() }
        }
        if let page = session.page { page.requestClose { allowed in MainActor.assumeIsolated { finish(allowed) } } } else { finish(true) }
    }
    func promote(_ session: GlanceSession, to space: AvenSpace) {
        guard let page = session.page, !session.closing else { return }
        let profile = store.websiteProfile(for: session.record.url) ?? space.profileID
        if session.quickView, profile == session.record.profileID, session.phase != .maximized {
            session.closing = true
            animate(session, to: .maximized) { [weak self] in session.closing = false; self?.promote(session, to: space) }
            return
        }
        if profile != session.record.profileID {
            AvenPrompt(
                title: "Open in “\(space.name)”?",
                message: "The page will reload with the destination profile’s cookies and logins.",
                accept: "Open in Space"
            ).confirm(in: page.nativeView.window) { [weak self] in
                self?.close(session.id) { [weak self] allowed in
                    guard let self, allowed else { return }
                    self.store.openURL(session.record.url, inSpace: space.id)
                    self.showMain?()
                }
            }
            return
        }
        page.nativeView.removeFromSuperview(); session.page = nil
        guard store.adoptPage(page, profileID: session.record.profileID, inSpace: space.id) else { session.page = page; session.phase = .presented; return }
        page.ignoresSiteStyles = false
        windows.removeValue(forKey: session.id)?.window?.close()
        if quickView?.id == session.id { quickView = nil }
        sessions.removeValue(forKey: session.id); store.removeGlance(session.id, archive: false); showMain?()
    }
    func maximize(_ session: GlanceSession) {
        if store.websiteProfile(for: session.record.url) == session.record.profileID {
            promote(session, to: store.space)
            return
        }
        guard let space = (store.space.profileID == session.record.profileID ? store.space : store.workspace.spaces.first { $0.profileID == session.record.profileID }) else { return }
        promote(session, to: space)
    }
    func animate(_ session: GlanceSession, to phase: QuickViewPhase, completion: @escaping () -> Void = {}) {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.24), completionCriteria: .removed) {
            self.objectWillChange.send()
            session.phase = phase
        } completion: { completion() }
    }
    func escapePressed(_ identifier: String) -> Bool {
        guard let session = quickView, session.id.uuidString == identifier, activeSession === session,
            !session.editingAddress, store.shortcuts(for: .dismissFeature).contains(.escape)
        else { return false }
        if session.closeHighlighted {
            DispatchQueue.main.async { [weak self] in self?.close(session.id) }
            return true
        }
        session.closeHighlighted = true
        return false
    }
    func escapeUnhandled(_ identifier: String) -> Bool {
        guard let session = quickView, session.id.uuidString == identifier, activeSession === session,
            !session.editingAddress, store.shortcuts(for: .dismissFeature).contains(.escape)
        else { return false }
        DispatchQueue.main.async { [weak self] in self?.close(session.id) }
        return true
    }
    var activeSession: GlanceSession? {
        if let quickView {
            let owner = quickView.sourceID.flatMap { windows[$0]?.window } ?? mainWindow
            if NSApp.keyWindow === owner { return quickView }
        }
        return windows.first { $0.value.window === NSApp.keyWindow }.flatMap { sessions[$0.key] }
    }
    func handles(_ command: BrowserCommand) -> Bool {
        [.closeTab, .openLocation, .newTab, .back, .forward, .reload, .forceReload, .stop, .copyURL, .copyMarkdown, .zoomIn, .zoomOut, .resetZoom, .printPage, .savePage, .developerTools, .console, .inspectElements].contains(command)
    }
    func perform(_ command: BrowserCommand) -> Bool {
        guard let session = activeSession, handles(command) else { return false }
        switch command {
        case .closeTab: close(session.id)
        case .openLocation: session.addressFocusRequest += 1
        case .newTab:
            if store.isPrivate { return false }
            open(profileID: session.record.profileID)
        case .back: session.page?.goBack()
        case .forward: session.page?.goForward()
        case .reload: session.page?.reload()
        case .stop: session.page?.stop()
        case .copyURL, .copyMarkdown: store.copyLink(session.record.url, title: session.record.title, format: command)
        default:
            let actions: [BrowserCommand: AVPageAction] = [.forceReload: .reloadBypassingCache, .zoomIn: .zoomIn, .zoomOut: .zoomOut, .resetZoom: .resetZoom, .printPage: .print, .savePage: .savePage, .developerTools: .developerTools, .console: .javaScriptConsole, .inspectElements: .inspectElements]
            if let action = actions[command] { session.page?.perform(action) }
        }
        return true
    }
    func show(_ id: UUID) {
        guard !store.onboardingPresented else { return }
        windows[id]?.showWindow(nil)
        windows[id]?.window?.makeKeyAndOrderFront(nil)
    }
    func confirmQuit(_ completion: @escaping (Bool) -> Void) { confirm(Array(sessions.values), completion) }
    private func confirm(_ remaining: [GlanceSession], _ completion: @escaping (Bool) -> Void) {
        guard let session = remaining.first else { completion(true); return }
        guard let page = session.page else { confirm(Array(remaining.dropFirst()), completion); return }
        page.requestClose { [weak self] allowed in MainActor.assumeIsolated { if allowed { self?.confirm(Array(remaining.dropFirst()), completion) } else { completion(false) } } }
    }
    private func archiveInactive() {
        guard !store.onboardingPresented else { return }
        let hours = store.preferences.glanceArchiveHours
        guard hours > 0 else { return }
        for session in sessions.values where !session.quickView && Date().timeIntervalSince(session.record.updatedAt) > Double(hours) * 3600 && windows[session.id]?.window?.isKeyWindow != true && session.page?.audible != true && session.page?.meeting != true && session.page?.pictureInPicture != true {
            if session.page?.requiresCloseConfirmation != true { close(session.id) }
        }
    }
    func closeWindowSessions() {
        for session in sessions.values {
            store.engine?.closePage(session.id.uuidString)
            store.removeGlance(session.id, archive: !session.quickView)
        }
    }
    func shutdown() {
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }; keyboardMonitor = nil
        timer?.invalidate(); timer = nil; subscription = nil; configureHotKey(false)
        for window in windows.values { window.window?.contentView = nil; window.window?.close() }
        windows = [:]; sessions = [:]; quickView = nil
    }
    private struct HotKeyState: Equatable { let enabled: Bool; let binding: ShortcutBinding? }
    private func keyCode(for key: String) -> UInt32? {
        let special: [String: Int] = ["\t": kVK_Tab, " ": kVK_Space, "\u{F700}": kVK_UpArrow, "\u{F701}": kVK_DownArrow, "\u{F702}": kVK_LeftArrow, "\u{F703}": kVK_RightArrow, "\u{F70F}": kVK_F12]
        if let code = special[key] { return UInt32(code) }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        let layout = UnsafeRawPointer(CFDataGetBytePtr(data)).assumingMemoryBound(to: UCKeyboardLayout.self)
        for code in UInt16(0)..<128 {
            var dead: UInt32 = 0; var count = 0; var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &count, &characters)
            if status == noErr && String(utf16CodeUnits: characters, count: count).lowercased() == key { return UInt32(code) }
        }
        return nil
    }
    private func configureHotKey(_ enabled: Bool, binding: ShortcutBinding? = nil) {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let eventHandler { RemoveEventHandler(eventHandler); self.eventHandler = nil }
        guard enabled else { return }
        guard let binding, let code = keyCode(for: binding.key) else {
            DispatchQueue.main.async { [weak self] in self?.store.error = "Assign a supported Glance shortcut before enabling it globally."; self?.store.updatePreferences { $0.glanceGlobalShortcut = false } }; return
        }
        var modifiers: UInt32 = 0
        if binding.flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if binding.flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if binding.flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if binding.flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            var identifier = EventHotKeyID()
            guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                  identifier.signature == 0x4176656E, identifier.id == 1 else { return OSStatus(eventNotHandledErr) }
            guard let data else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<GlanceCoordinator>.fromOpaque(data).takeUnretainedValue().open(); NSApp.activate(ignoringOtherApps: true) }
            return noErr
        }, 1, &type, context, &eventHandler)
        let status = handlerStatus == noErr ? RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x4176656E, id: 1), GetApplicationEventTarget(), 0, &hotKey) : handlerStatus
        if status != noErr { DispatchQueue.main.async { [weak self] in self?.store.error = "The Glance shortcut is already in use or could not be registered. Disable the other app’s global shortcut and try again."; self?.store.updatePreferences { $0.glanceGlobalShortcut = false } } }
    }
}

@MainActor
final class GlanceWindowController: NSWindowController, NSWindowDelegate {
    let session: GlanceSession
    let windowControls: WindowControlsCoordinator
    weak var coordinator: GlanceCoordinator?
    init(session: GlanceSession, coordinator: GlanceCoordinator) {
        self.session = session; self.coordinator = coordinator
        let window = AvenPopoverWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Glance — Aven"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.backgroundColor = .windowBackgroundColor; window.minSize = NSSize(width: 480, height: 360); window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        windowControls = WindowControlsCoordinator(window: window)
        super.init(window: window); window.delegate = self
        window.contentView = NSHostingView(rootView: GlanceBrowser(session: session, coordinator: coordinator).ignoresSafeArea(.container, edges: .top)); window.center()
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        AvenPrompt.position(sheet, in: window, using: rect)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { coordinator?.close(session.id); return false }
    func windowDidBecomeKey(_ notification: Notification) { coordinator?.touched(session.id) }
    func windowDidResignKey(_ notification: Notification) { coordinator?.touched(session.id) }
}

struct GlanceBrowser: View {
    @ObservedObject var session: GlanceSession
    @ObservedObject var coordinator: GlanceCoordinator
    @State private var address = ""
    @FocusState private var addressFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            glanceHeader
            Divider()
            QuickViewHost(coordinator: coordinator, sourceID: session.id) {
                ZStack(alignment: .top) {
                    if let page = session.page {
                        PageHost(
                            page: page,
                            focused: !session.editingAddress && session.record.url.absoluteString != "about:blank",
                        ).id(session.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error = session.error {
                        ContentUnavailableView(
                            "Couldn’t open Glance", systemImage: "exclamationmark.triangle", description: Text(error))
                    } else {
                        ProgressView()
                    }
                    if let failure = session.page?.failure { Text(failure).padding(14).background(.regularMaterial) }
                    if session.page?.loading == true { ProgressView(value: session.page?.loadingProgress ?? 0).progressViewStyle(.linear).frame(height: 2) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(.regularMaterial)
            .avenPopoverHost()
            .onAppear { address = session.record.url.absoluteString == "about:blank" ? "" : session.record.url.absoluteString; if address.isEmpty { editAddress() } }
            .onChange(of: session.addressFocusRequest) { editAddress() }
            .onChange(of: addressFocused) { if !addressFocused { session.editingAddress = false } }
            .onChange(of: session.record.url) {
                if !session.editingAddress {
                    address =
                        session.record.url.absoluteString == "about:blank" ? "" : session.record.url.absoluteString
                }
            }
            .background { Button("") { if let active = coordinator.activeSession { coordinator.promote(active, to: coordinator.store.space) } }.keyboardShortcut("o").hidden() }
            .alert("Glance", isPresented: Binding(get: { session.error != nil && session.page != nil }, set: { if !$0 { session.error = nil } })) { Button("OK") { session.error = nil } } message: { Text(session.error ?? "") }
    }
    private var addressField: some View {
        TextField("Search or Enter URL…", text: $address).textFieldStyle(.plain).focused($addressFocused)
            .onSubmit {
                coordinator.navigate(address, session: session)
                session.editingAddress = false
                session.page?.focus()
            }.frame(maxWidth: .infinity)
            .accessibilityLabel("Address bar")
    }
    private func editAddress() {
        address = session.record.url.absoluteString == "about:blank" ? "" : session.record.url.absoluteString
        session.editingAddress = true
        DispatchQueue.main.async { addressFocused = true }
    }
    private var navigationField: some View {
        HStack(spacing: 4) {
            Button { session.page?.goBack() } label: { Image(systemName: "arrow.left").frame(width: 24, height: 24) }.disabled(session.page?.canGoBack != true).help("Go Back")
            addressField
            Button { session.page?.reload() } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }.help("Reload")
        }
    }
    private var securitySymbol: String {
        switch session.page?.connectionSecurity ?? .unknown {
        case .secure: "lock.fill"
        case .warning, .dangerous: "exclamationmark.triangle.fill"
        default: "globe"
        }
    }
    private var profileBadge: some View {
        Label(coordinator.store.workspace.profiles.first { $0.id == session.record.profileID }?.name ?? "Profile", systemImage: "person.crop.circle.fill")
            .font(.system(size: 11, weight: .medium)).lineLimit(1).padding(.horizontal, 7).padding(.vertical, 4)
            .background(.primary.opacity(0.07), in: Capsule()).frame(width: 70, alignment: .leading)
    }
    private var glanceHeader: some View {
        HStack(spacing: 8) {
            WindowControls().frame(width: 71, height: 40)
            HStack(spacing: 4) {
                profileBadge
                if session.editingAddress {
                    navigationField
                } else {
                    Button(action: editAddress) {
                        HStack(spacing: 6) {
                            Image(systemName: securitySymbol).font(.system(size: 10))
                            Text(session.record.url.absoluteString == "about:blank" ? "Search or Enter URL…" : session.record.url.host ?? session.record.title).lineLimit(1).truncationMode(.middle)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.accessibilityLabel("Address bar").help("Edit Address (⌘L)")
                    profileBadge.hidden().accessibilityHidden(true)
                }
            }.padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 30).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
            if let request = session.page?.permissionRequest {
                PermissionSiteButton(request: request)
            }
            HStack(spacing: 0) {
                Button { coordinator.promote(session, to: coordinator.store.space) } label: {
                    HStack(spacing: 6) {
                        Text("Open in \(coordinator.store.space.name)").lineLimit(1).frame(maxWidth: 110)
                        Text("⌘O").foregroundStyle(.secondary).padding(.horizontal, 3).padding(.vertical, 1).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 3))
                    }.padding(.horizontal, 8).frame(height: 30)
                }.accessibilityLabel("Open in \(coordinator.store.space.name)")
                Divider().frame(height: 16)
                Menu {
                    ForEach(coordinator.store.workspace.spaces) { space in Button(space.name) { coordinator.promote(session, to: space) } }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .menuStyle(.button).menuIndicator(.hidden)
                .buttonStyle(AvenButtonStyle(layout: .icon(30), radius: 6)).accessibilityLabel("Choose Space")
            }.fixedSize().background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6)).disabled(session.page == nil)
        }.padding(.horizontal, 8).frame(height: 40).font(.system(size: 12, weight: .medium)).buttonStyle(AvenButtonStyle(layout: .row))
    }
}
