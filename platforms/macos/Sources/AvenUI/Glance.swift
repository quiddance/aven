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
    @Published var copyFeedback: AvenToast?
    let startsEmpty: Bool

    @Published var phase = QuickViewPhase.origin
    @Published var contentRevealed = false
    @Published var closeHighlighted = false
    var openingScreenPoint: NSPoint?
    var networkSpaceID: UUID?
    var promoting = false
    var closing: Bool { promoting || lifecycle.isClosing(id) }
    private let lifecycle: AuxiliarySessions<ObjectIdentifier>
    let kind: AuxiliarySessionKind
    var quickView: Bool { kind.isQuickView }
    var sourceID: UUID? { kind.sourceID }

    init(
        record: GlanceRecord, quickView: Bool, sourceID: UUID? = nil,
        lifecycle: AuxiliarySessions<ObjectIdentifier>, browserCreated: Bool = false
    ) {
        startsEmpty = browserCreated && !quickView && record.url.absoluteString == "about:blank"
        id = record.id
        self.record = record
        self.lifecycle = lifecycle
        kind = quickView ? .quickView(source: sourceID) : .glance(source: sourceID)
    }

    var showsEmptyState: Bool {
        startsEmpty && record.url.absoluteString == "about:blank" && error == nil
            && page?.failure == nil && page?.accessLocked != true
    }

    func copyableURL(in store: AvenStore) -> URL? {
        guard !closing, record.pendingWebNavigation != true, store.isProfileAccessible(record.profileID),
            let page, !page.accessLocked, let url = page.url, NavigationInput.isAllowed(url),
            url.absoluteString != "about:blank"
        else { return nil }
        return url
    }

    func copyLink(_ command: BrowserCommand, in store: AvenStore, source: GlanceSession? = nil) {
        guard let url = copyableURL(in: store) else { return }
        // Quick View shares its host window's notification surface.
        if let owner = quickView ? source : self {
            store.copyLink(url, title: record.title, format: command) { [weak owner] in owner?.copyFeedback = $0 }
        } else {
            store.copyLink(url, title: record.title, format: command)
        }
    }

    func handleCopyShortcut(_ binding: ShortcutBinding, in store: AvenStore, repeating: Bool) -> Bool {
        guard !quickView, !store.shortcutRecording, binding.isValid,
            let command = store.shortcutController(scope: .glance).command(matching: binding),
            [.copyURL, .copyExactURL, .copyMarkdown].contains(command)
        else { return false }
        if !repeating { copyLink(command, in: store) }
        return true
    }
}

@MainActor
final class GlanceCoordinator: NSObject, ObservableObject {
    let store: AvenStore
    private let lifecycle: AuxiliarySessions<ObjectIdentifier>
    var quickView: GlanceSession? {
        guard store.browsingContentVisible else { return nil }
        return quickView(for: store.selectedTab?.id)
    }
    func quickView(for sourceID: UUID?) -> GlanceSession? {
        guard let sourceID, let session = sessions.values.first(where: { $0.quickView && $0.sourceID == sourceID }),
            store.isProfileAccessible(session.record.profileID),
            sessions[sourceID].map({ store.isProfileAccessible($0.record.profileID) }) == true
                || store.space(containingTab: sourceID).map({ !store.isSpaceLocked($0.id) }) == true
        else { return nil }
        return session
    }
    private(set) var sessions: [UUID: GlanceSession] = [:]
    private var windows: [UUID: GlanceWindowController] = [:]
    private var subscription: AnyCancellable?
    private var presentationSubscription: AnyCancellable?
    private var timer: Timer?
    private var keyboardMonitor: Any?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    var showMain: (() -> Void)?
    weak var mainWindow: NSWindow?
    init(store: AvenStore, registerGlobalShortcut: Bool = true) {
        self.store = store
        lifecycle = store.auxiliarySessions
        super.init()
        presentationSubscription = store.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.updateQuickViewVisibility() }
        }
        store.protectedAccessChanged = { [weak self] in self?.protectionChanged() }
        store.auxiliaryPageChanged = { [weak self] in self?.changed($0) }
        store.ownsAuxiliaryPage = { [weak self] identifier in
            UUID(uuidString: identifier).map { self?.sessions[$0] != nil } ?? false
        }
        store.auxiliaryPageClosed = { [weak self] in if let id = UUID(uuidString: $0) { self?.close(id) } }
        store.auxiliaryPagesForTab = { [weak self] id in
            guard let self, self.store.tab(id) != nil,
                let preview = self.sessions.values.first(where: { $0.quickView && $0.sourceID == id })
            else { return [] }
            if preview.page?.requiresCloseConfirmation == true, !self.isQuickViewVisible(preview) {
                self.focusQuickView(preview)
            }
            return preview.page.map { [$0] } ?? []
        }
        store.auxiliarySourceClosed = { [weak self] id in
            guard let self, let preview = self.sessions.values.first(where: { $0.quickView && $0.sourceID == id })
            else { return }
            self.objectWillChange.send()
            preview.page?.setVisible(false)
            self.lifecycle.remove(preview.id)
            self.sessions.removeValue(forKey: preview.id)
            self.store.engine?.closePage(preview.id.uuidString)
        }
        store.auxiliaryPageActivated = { [weak self] identifier in
            guard let self, let id = UUID(uuidString: identifier) else { return }
            if let session = self.sessions[id], session.quickView {
                self.focusQuickView(session)
                NSApp.activate(ignoringOtherApps: true)
            }
            else { self.show(id) }
            self.sessions[id]?.page?.focus()
        }
        store.reuseQuickViewLink = { [weak self] page, url, modified in
            guard let self, let id = UUID(uuidString: page.identifier), let session = self.sessions[id],
                session.page === page, !session.closing, session.contentRevealed, self.isQuickViewVisible(session)
            else { return false }
            return session.kind.reusesNewTabLink(url, modified: modified)
        }
        store.auxiliaryPageCreated = { [weak self] page, profile, opener in
            guard let self, !self.store.isPrivate, !self.store.onboardingPresented,
                  let openerID = UUID(uuidString: opener), let profileID = UUID(uuidString: profile),
                  (self.sessions[openerID]?.record.profileID ?? self.store.profile(forTab: openerID)) == profileID else { return false }
            if let url = page.openingURL ?? page.url, let mode = self.store.linkPresentation(url, opener: openerID, modifiers: NSEvent.ModifierFlags(rawValue: page.openingModifiers), fromContextMenu: page.openedFromContextMenu, opensNewPage: true) {
                self.present(page: page, profileID: profileID, asQuickView: mode == .quickView, sourceID: openerID)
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
        if registerGlobalShortcut {
            subscription = store.$workspace.combineLatest(store.$shortcutRecording, ShortcutKeyboard.shared.$layout)
                .map { workspace, recording, layout in
                    let enabled = (workspace.preferences?.glanceGlobalShortcut ?? false) && !recording
                    guard enabled else { return HotKeyState.disabled }
                    let binding = ShortcutController(
                        platform: .macOS, overrides: layout.overrides(workspace.shortcutOverrides(for: .macOS)),
                        available: \.isAvailableOnMac
                    ).bindings[.glance]?.first
                    return HotKeyState.resolve(binding, layout: layout)
                }
                .removeDuplicates()
                .sink { [weak self] state in self?.configureHotKey(state) }
        }
        if !store.isPrivate {
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.archiveInactive() } }
        }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, !self.store.shortcutRecording, NSApp.isActive, NSApp.modalWindow == nil,
                    let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil,
                    (window as? AvenPopoverWindow)?.popoverRegion?.dismiss == nil,
                    let session = self.activeSession,
                    (window.firstResponder as? NSTextView)?.hasMarkedText() != true
                else { return false }
                let binding = ShortcutKeyboard.shared.layout.binding(for: event)
                if !session.quickView, binding == ShortcutBinding("o") {
                    if !event.isARepeat { self.promote(session, to: self.store.space) }
                    return true
                }
                if session.handleCopyShortcut(binding, in: self.store, repeating: event.isARepeat) { return true }
                guard session.quickView || session.editingAddress,
                    self.store.shortcuts(for: .dismissFeature).contains(binding)
                else { return false }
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
        let records = store.presentationWorkspace.glances ?? []
        for record in records where sessions[record.id] == nil {
            if record.shouldRestore(
                now: Date(), hours: store.preferences.glanceArchiveHours,
                restoreSession: store.preferences.restoreSession)
            {
                create(record, quickView: false)
            } else {
                store.removeGlance(record.id, archive: true)
            }
        }
    }
    func open(
        _ url: URL? = nil, profileID: UUID? = nil, asQuickView: Bool = false, sourceID: UUID? = nil,
        screenPoint: NSPoint? = nil, webLink: Bool = false
    ) {
        guard profileID.map(store.isProfileAccessible) ?? store.isProfileAccessible(store.selectedProfileID) else { return }
        let existing = sessions.values.filter { !$0.quickView && store.isProfileAccessible($0.record.profileID) }.map(\.record)
        let action = store.presentationWorkspace.auxiliaryOpen(
            url, profileID: profileID, quickView: asQuickView, isPrivate: store.isPrivate,
            onboarding: store.onboardingPresented, webLink: webLink, existingGlances: existing)
        switch action {
        case .unavailable:
            return
        case .existing(let id):
            show(id)
        case .create(let record):
            let sourceID = quickViewOwner(sourceID)
            if asQuickView, let quickView = quickView(for: sourceID) {
                close(quickView.id) { [weak self] allowed in
                    if allowed {
                        self?.open(
                            record.url, profileID: record.profileID, asQuickView: true, sourceID: sourceID,
                            screenPoint: screenPoint, webLink: webLink)
                    }
                }
            } else {
                create(record, quickView: asQuickView, sourceID: sourceID, screenPoint: screenPoint)
            }
        }
    }
    private func create(
        _ original: GlanceRecord, quickView isQuickView: Bool, sourceID: UUID? = nil, screenPoint: NSPoint? = nil
    ) {
        guard store.isProfileAccessible(original.profileID) else { return }
        if isQuickView, sourceID.map({ sessions[$0] != nil || store.tab($0) != nil }) != true { return }
        let record = store.presentationWorkspace.protectedSpace(forProfile: original.profileID) == nil
            ? original.resolved(profile: store.websiteProfile(for: original.url)) : original
        let session = GlanceSession(
            record: record, quickView: isQuickView, sourceID: sourceID, lifecycle: lifecycle, browserCreated: true)
        let networkSpace =
            store.workspace.spaces.first(where: { $0.tabs.contains(where: { $0.id == sourceID }) })?.id
            ?? store.space.id
        session.networkSpaceID = networkSpace
        session.openingScreenPoint = screenPoint
        if isQuickView, let active = lifecycle.quickViewID { lifecycle.suspendQuickView(active) }
        guard lifecycle.register(session.id, kind: session.kind) else { return }
        if isQuickView { objectWillChange.send() }
        sessions[session.id] = session
        if !isQuickView {
            store.saveGlance(record); let window = GlanceWindowController(session: session, coordinator: self);
            windows[session.id] = window; window.showWindow(nil)
        }
        guard let engine = store.engine else {
            session.error = isQuickView ? "Quick View needs the Chromium engine." : "Glance needs the Chromium engine.";
            return
        }
        store.createNetworkPage(session.id.uuidString, profile: record.profileID, space: networkSpace) {
            [weak self, weak session] page, failure in
            MainActor.assumeIsolated {
                guard let self, let session, self.sessions[record.id] === session, !session.closing else {
                    engine.closePage(record.id.uuidString); return
                }
                if let failure { session.error = failure; return }
                page?.ignoresSiteStyles = isQuickView
                session.page = page
                if !self.store.isProfileAccessible(record.profileID) {
                    page?.accessLocked = true
                    self.protectionChanged()
                    return
                }
                if record.pendingWebNavigation == true { page?.loadWebLink(record.url) } else { page?.load(record.url) }
                page?.setVisible(!session.quickView || self.isQuickViewVisible(session))
            }
        }
    }
    func expandHoverPreview(_ preview: LinkHoverPreview.Preview) {
        guard store.isProfileAccessible(preview.profile) else {
            store.engine?.closePage(preview.id.uuidString)
            return
        }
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
        guard !store.onboardingPresented, store.isProfileAccessible(profileID) else {
            store.engine?.closePage(page.identifier); return
        }
        let sourceID = quickViewOwner(sourceID)
        if asQuickView, sourceID.map({ sessions[$0] != nil || store.tab($0) != nil }) != true {
            store.engine?.closePage(page.identifier)
            return
        }
        if asQuickView, let quickView = quickView(for: sourceID) {
            close(quickView.id) { [weak self] allowed in
                guard allowed else { self?.store.engine?.closePage(page.identifier); return }
                self?.present(
                    page: page, profileID: profileID, asQuickView: true, sourceID: sourceID,
                    screenPoint: screenPoint, fallbackURL: fallbackURL)
            }
            return
        }
        guard let id = UUID(uuidString: page.identifier) else { store.engine?.closePage(page.identifier); return }
        let address = page.url ?? page.openingURL ?? fallbackURL ?? URL(string: "about:blank")!
        page.ignoresSiteStyles = asQuickView
        var record = GlanceRecord(url: address, title: page.title, profileID: profileID); record.id = id
        let session = GlanceSession(record: record, quickView: asQuickView, sourceID: sourceID, lifecycle: lifecycle)
        session.networkSpaceID = sourceID.flatMap { sessions[$0]?.networkSpaceID } ?? store.space.id
        if asQuickView, let active = lifecycle.quickViewID { lifecycle.suspendQuickView(active) }
        guard lifecycle.register(id, kind: session.kind) else { return }
        session.openingScreenPoint = screenPoint ?? page.openingScreenPoint?.pointValue
        session.page = page
        if asQuickView { objectWillChange.send() }
        sessions[id] = session
        if !asQuickView {
            store.saveGlance(record)
            let window = GlanceWindowController(session: session, coordinator: self); windows[id] = window; window.showWindow(nil)
        }
        page.setVisible(!session.quickView || isQuickViewVisible(session))
    }
    private func quickViewOwner(_ id: UUID?) -> UUID? {
        lifecycle.owner(of: id ?? store.selectedTab?.id)
    }

    private func isQuickViewVisible(_ session: GlanceSession) -> Bool {
        guard quickView(for: session.sourceID) === session else { return false }
        if let source = session.sourceID, windows[source] != nil { return true }
        return quickView === session
    }

    func updateQuickViewVisibility() {
        for session in sessions.values where session.quickView {
            let visible = isQuickViewVisible(session)
            session.page?.setVisible(visible)
            if !visible { session.editingAddress = false }
        }
        objectWillChange.send()
    }

    func focusQuickView(_ session: GlanceSession) {
        guard quickView(for: session.sourceID) === session, let source = session.sourceID else { return }
        if windows[source] != nil { _ = show(source) } else { store.selectTab(source) }
        updateQuickViewVisibility()
        if session.contentRevealed { session.page?.focus() }
    }
    func openExternal(_ url: URL, flags: NSEvent.ModifierFlags = []) {
        switch store.presentationWorkspace.externalDestination(for: url, glanceChord: flags.isSuperset(of: [.command, .option])) {
        case .space(let id):
            store.openURL(url, inSpace: id)
            showMain?()
        case .glance:
            open(url)
        }
    }
    private func handleLink(_ url: URL, opener: String, flags: NSEvent.ModifierFlags, screenPoint: NSPoint) -> Bool {
        guard let id = UUID(uuidString: opener), let mode = store.linkPresentation(url, opener: id, modifiers: flags),
              let profile = sessions[id]?.record.profileID ?? store.profile(forTab: id) else { return false }
        let sourceID = quickViewOwner(id)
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
        guard !page.accessLocked, store.isProfileAccessible(session.record.profileID) else { return }
        session.objectWillChange.send()
        session.record.pageChanged(
            url: page.url, title: page.title, committedURL: page.committedURL, loading: page.loading,
            failed: page.failure != nil)
        if !session.quickView {
            windows[id]?.updateWindowTitle()
            store.saveGlance(session.record)
        }
    }
    func touched(_ id: UUID) { guard let session = sessions[id] else { return }; session.record.updatedAt = Date(); if !session.quickView { store.saveGlance(session.record) } }
    func close(
        _ id: UUID, archive: Bool = true, reopenIn destination: UUID? = nil, completion: ((Bool) -> Void)? = nil
    ) {
        guard let session = sessions[id], !session.promoting else { completion?(false); return }
        if let child = sessions.values.first(where: { $0.quickView && $0.sourceID == id }) {
            close(child.id) { [weak self] allowed in
                guard allowed else { completion?(false); return }
                self?.close(id, archive: archive, reopenIn: destination, completion: completion)
            }
            return
        }
        if session.quickView, session.page?.requiresCloseConfirmation == true, !isQuickViewVisible(session) {
            focusQuickView(session)
        }
        let request: UUID
        switch lifecycle.requestClose(id, page: session.page.map(ObjectIdentifier.init)) {
        case .unavailable:
            completion?(false)
            return
        case .closeChild(let child):
            close(child) { [weak self] allowed in
                guard allowed else { completion?(false); return }
                self?.close(id, archive: archive, reopenIn: destination, completion: completion)
            }
            return
        case .approve(let token):
            request = token
        }
        let finish: (Bool) -> Void = { [weak self, weak session] allowed in
            guard let self, let session, self.sessions[id] === session,
                self.lifecycle.approveClose(
                    request, session: id, allowed: allowed, page: session.page.map(ObjectIdentifier.init))
            else { completion?(false); return }
            let remove = { [weak self, weak session] in
                guard let self, let session, self.sessions[id] === session else { completion?(false); return }
                if session.quickView { self.objectWillChange.send() }
                guard self.lifecycle.commitClose(request, session: id, page: session.page.map(ObjectIdentifier.init))
                else {
                    if session.quickView { self.animate(session, to: .presented) }
                    completion?(false)
                    return
                }
                session.page?.setVisible(false)
                let controller = self.windows.removeValue(forKey: id)
                if destination == nil, let window = controller?.window {
                    NSApp.removeWindowsItem(window)
                    window.close()
                }
                self.sessions.removeValue(forKey: id); self.store.engine?.closePage(id.uuidString)
                self.store.removeGlance(id, archive: archive && !session.quickView)
                self.protectionChanged()
                if let destination {
                    self.store.openURL(session.record.url, inSpace: destination)
                    self.finishPromotion(controller)
                } else if session.quickView, session.sourceID == self.store.selectedTab?.id {
                    self.store.selectedPage?.focus()
                } else if let source = session.sourceID, self.windows[source]?.window === NSApp.keyWindow {
                    self.sessions[source]?.page?.focus()
                }
                completion?(true)
            }
            if session.quickView { self.animate(session, to: .origin, completion: remove) } else { remove() }
        }
        if let page = session.page { page.requestClose { allowed in MainActor.assumeIsolated { finish(allowed) } } } else { finish(true) }
    }
    func promote(_ session: GlanceSession, to space: AvenSpace) {
        guard let page = session.page, !session.closing else { return }
        guard !store.isSpaceLocked(space.id), store.isProfileAccessible(session.record.profileID) else { return }
        let profile = AuxiliaryBrowsing.destination(
            in: space, websiteProfile: store.websiteProfile(for: session.record.url)
        ).profile
        let action = AuxiliaryBrowsing.promotion(
            sourceProfile: session.record.profileID, destinationProfile: profile, isQuickView: session.quickView,
            isMaximized: session.phase == .maximized)
        switch action {
        case .animate:
            session.promoting = true
            animate(session, to: .maximized) { [weak self] in
                session.promoting = false; self?.promote(session, to: space)
            }
            return
        case .reload:
            AvenPrompt(
                title: "Open in “\(space.name)”?",
                message: "The page will reload with the destination profile’s cookies and logins.",
                accept: "Open in Space"
            ).confirm(in: page.nativeView.window) { [weak self] in
                self?.close(session.id, reopenIn: space.id)
            }
            return
        case .adopt:
            adopt(page, from: session, inSpace: space.id)
        }
    }

    func canOpenInSplit(_ session: GlanceSession) -> Bool {
        guard quickView === session, !session.closing, session.phase == .presented, session.contentRevealed,
            let source = session.sourceID, let page = session.page, !page.accessLocked,
            UUID(uuidString: page.identifier) == session.id, store.tab(session.id) == nil,
            session.networkSpaceID == store.workspace.selectedSpaceID,
            store.visibleTabIDs == store.workspace.spaces[store.spaceIndex].visibleTabIDs
        else { return false }
        return store.workspace.canSplitQuickView(
            from: source, url: page.url, profile: session.record.profileID, isPrivate: store.isPrivate)
    }

    func openInSplit(_ session: GlanceSession) {
        guard canOpenInSplit(session), let page = session.page, let source = session.sourceID else { return }
        adopt(page, from: session, inSpace: store.workspace.selectedSpaceID, splitSource: source)
    }

    private func adopt(_ page: AVPage, from session: GlanceSession, inSpace id: UUID, splitSource: UUID? = nil) {
        let previewHost = page.nativeView.superview
        session.promoting = true
        defer { session.promoting = false }
        guard store.adoptPage(page, profileID: session.record.profileID, inSpace: id, splitSource: splitSource) else {
            session.phase = .presented
            return
        }
        // Keep a rejected preview mounted and never detach a page already claimed by the new pane.
        if page.nativeView.superview === previewHost { page.nativeView.removeFromSuperview() }
        session.page = nil
        page.ignoresSiteStyles = false
        let controller = windows.removeValue(forKey: session.id)
        if session.quickView { objectWillChange.send() }
        lifecycle.remove(session.id)
        sessions.removeValue(forKey: session.id)
        store.removeGlance(session.id, archive: false)
        if splitSource == nil { finishPromotion(controller) }
    }

    private func finishPromotion(_ controller: GlanceWindowController?) {
        guard let controller, let source = controller.window else {
            showMain?()
            return
        }
        NSApp.removeWindowsItem(source)
        source.ignoresMouseEvents = true
        source.contentView = nil
        GlancePromotionFocus.transfer(
            show: { self.showMain?() },
            ready: { [weak mainWindow] in
                guard let target = mainWindow else { return true }
                return target.isKeyWindow && target.isOnActiveSpace
                    && GlancePromotionFocus.isOnScreen(target.frame, screens: NSScreen.screens.map(\.frame))
            },
            close: { controller.window?.close() })
    }

    private func maximizeDestination(_ session: GlanceSession) -> AvenSpace? {
        guard !session.closing, session.page?.accessLocked == false else { return nil }
        return store.presentationWorkspace.maximizeDestination(for: session.record, isPrivate: store.isPrivate)
    }

    func canMaximize(_ session: GlanceSession) -> Bool {
        maximizeDestination(session) != nil
    }

    func maximize(_ session: GlanceSession) {
        guard let space = maximizeDestination(session) else {
            return
        }
        promote(session, to: space)
    }
    func animate(_ session: GlanceSession, to phase: QuickViewPhase, completion: @escaping () -> Void = {}) {
        guard session.phase != phase else {
            completion()
            return
        }
        withAnimation(
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : QuickViewLayout.animation,
            completionCriteria: .removed
        ) {
            self.objectWillChange.send()
            session.phase = phase
        } completion: { completion() }
    }
    func escapePressed(_ identifier: String) -> Bool {
        handleEscape(identifier, rendererUnhandled: false)
    }
    func escapeUnhandled(_ identifier: String) -> Bool {
        handleEscape(identifier, rendererUnhandled: true)
    }

    private func handleEscape(_ identifier: String, rendererUnhandled: Bool) -> Bool {
        guard let session = activeSession, session.quickView else { return false }
        let eligible =
            session.id.uuidString == identifier && activeSession === session && !session.editingAddress
            && store.shortcuts(for: .dismissFeature).contains(.escape)
        switch AuxiliaryBrowsing.escape(
            eligible: eligible, highlighted: session.closeHighlighted, rendererUnhandled: rendererUnhandled)
        {
        case .ignore:
            return false
        case .highlight:
            session.closeHighlighted = true
            return false
        case .close:
            DispatchQueue.main.async { [weak self] in self?.close(session.id) }
            return true
        }
    }
    var activeSession: GlanceSession? {
        // A Library preview can cover a link Quick View in the browser, but never a separate Glance window.
        if let mainWindow, NSApp.keyWindow === mainWindow, store.mediaLibrary.preview != nil {
            return nil
        }
        for preview in sessions.values where preview.quickView && isQuickViewVisible(preview) {
            let owner = preview.sourceID.flatMap { windows[$0]?.window } ?? mainWindow
            if let owner, NSApp.keyWindow === owner { return preview }
        }
        return windows.first { $0.value.window === NSApp.keyWindow }.flatMap { sessions[$0.key] }
    }
    func handles(_ command: BrowserCommand) -> Bool {
        [
            .closeTab, .openLocation, .newTab, .back, .forward, .reload, .forceReload, .stop, .copyURL, .copyExactURL,
            .copyMarkdown, .zoomIn, .zoomOut, .resetZoom, .printPage, .savePage, .developerTools, .console,
            .inspectElements,
        ].contains(command)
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
        case .copyURL, .copyExactURL, .copyMarkdown:
            session.copyLink(command, in: store, source: session.sourceID.flatMap { sessions[$0] })
        default:
            let actions: [BrowserCommand: AVPageAction] = [.forceReload: .reloadBypassingCache, .zoomIn: .zoomIn, .zoomOut: .zoomOut, .resetZoom: .resetZoom, .printPage: .print, .savePage: .savePage, .developerTools: .developerTools, .console: .javaScriptConsole, .inspectElements: .inspectElements]
            if let action = actions[command] { session.page?.perform(action) }
        }
        return true
    }
    @discardableResult
    func show(_ id: UUID) -> Bool {
        guard !store.onboardingPresented, let session = sessions[id], let controller = windows[id],
            store.isProfileAccessible(session.record.profileID)
        else { return false }
        windows[id]?.window?.setAccessibilityHidden(false)
        windows[id]?.window?.isExcludedFromWindowsMenu = false
        controller.showWindow(nil)
        session.page?.setVisible(true)
        return true
    }

    private func protectionChanged() {
        for session in sessions.values {
            let locked = !store.isProfileAccessible(session.record.profileID)
                || (session.quickView && quickView(for: session.sourceID) == nil)
            session.page?.accessLocked = locked
            if locked {
                if session.quickView { lifecycle.suspendQuickView(session.id) }
                if let window = windows[session.id]?.window { NSApp.removeWindowsItem(window) }
                windows[session.id]?.window?.setAccessibilityHidden(true)
                windows[session.id]?.window?.isExcludedFromWindowsMenu = true
                windows[session.id]?.window?.title = "Locked Private Space"
                windows[session.id]?.window?.orderOut(nil)
            } else if session.quickView, lifecycle.quickViewID == nil,
                session.record.profileID == store.space.profileID
            {
                if lifecycle.resumeQuickView(session.id) { session.page?.setVisible(true) }
            }
            if !locked, let page = session.page, page.url == nil, session.record.url.absoluteString != "about:blank" {
                page.load(session.record.url)
            }
        }
        updateQuickViewVisibility()
        objectWillChange.send()
    }
    func confirmQuit(_ completion: @escaping (Bool) -> Void) {
        store.confirmClose(
            currentPages: { [weak self] _ in
                self?.sessions.values.compactMap(\.page) ?? []
            }, completion: completion)
    }
    private func archiveInactive() {
        guard !store.onboardingPresented else { return }
        let hours = store.preferences.glanceArchiveHours
        guard hours > 0 else { return }
        let now = Date()
        for session in sessions.values {
            guard store.isProfileAccessible(session.record.profileID) else { continue }
            if session.record.shouldArchive(
                now: now, hours: hours, quickView: session.quickView,
                keyWindow: windows[session.id]?.window?.isKeyWindow == true, audible: session.page?.audible == true,
                meeting: session.page?.meeting == true, pictureInPicture: session.page?.pictureInPicture == true,
                requiresConfirmation: session.page?.requiresCloseConfirmation == true)
            {
                close(session.id)
            }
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
        timer?.invalidate(); timer = nil; subscription = nil; presentationSubscription = nil; configureHotKey(.disabled)
        for controller in windows.values {
            if let window = controller.window {
                NSApp.removeWindowsItem(window)
                window.contentView = nil
                window.close()
            }
        }
        objectWillChange.send()
        lifecycle.shutdown()
        windows = [:]
        sessions = [:]
    }
    enum HotKeyState: Equatable {
        case disabled
        case unavailable
        case ready(ShortcutBinding, UInt32)

        static func resolve(_ binding: ShortcutBinding?, layout: ShortcutLayout) -> Self {
            guard let binding, binding.isValid, let code = layout.keyCode(for: binding.key) else { return .unavailable }
            return .ready(binding, code)
        }
    }

    private func configureHotKey(_ state: HotKeyState) {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let eventHandler { RemoveEventHandler(eventHandler); self.eventHandler = nil }
        guard case .ready(let binding, let code) = state else { return }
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
            MainActor.assumeIsolated { Unmanaged<GlanceCoordinator>.fromOpaque(data).takeUnretainedValue().open() }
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
        window.isExcludedFromWindowsMenu = false
        window.backgroundColor = .windowBackgroundColor; window.minSize = NSSize(width: 480, height: 360); window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        windowControls = WindowControlsCoordinator(window: window)
        super.init(window: window); window.delegate = self
        window.contentView = NSHostingView(rootView: GlanceBrowser(session: session, coordinator: coordinator).ignoresSafeArea(.container, edges: .top)); window.center()
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
    func updateWindowTitle() {
        guard let window, !window.isExcludedFromWindowsMenu else { return }
        window.title = session.record.title.isEmpty ? "Glance — Aven" : "\(session.record.title) — Glance"
        NSApp.addWindowsItem(window, title: window.title, filename: false)
        NSApp.changeWindowsItem(window, title: window.title, filename: false)
    }
    override func showWindow(_ sender: Any?) {
        guard let window else { return }
        updateWindowTitle()
        window.deminiaturize(sender)
        window.orderFront(sender)
        // App activation raises its main and key windows; both must already be Glance.
        window.makeMain()
        window.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }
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
            // Keep material vibrancy out of Chromium’s page view.
            glanceHeader.background(.regularMaterial)
            Divider()
            QuickViewHost(coordinator: coordinator, sourceID: session.id) {
                ZStack(alignment: .top) {
                    if let page = session.page {
                        PageHost(
                            page: page,
                            focused: !session.editingAddress && session.record.url.absoluteString != "about:blank",
                            contentVisible: !session.showsEmptyState, acceptsInput: !session.showsEmptyState
                        ).id(session.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error = session.error {
                        AvenUnavailableView(
                            "Couldn’t open Glance", avenSymbol: "exclamationmark.triangle", description: Text(error))
                    } else {
                        Color.clear
                    }
                    if session.showsEmptyState {
                        GlanceEmptyState()
                            .contentShape(Rectangle())
                            .onTapGesture { editAddress() }
                            .accessibilityHidden(true)
                    }
                    if let failure = session.page?.failureNotice {
                        Text(failure).padding(14).background(.regularMaterial)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        PageStatusControls(
                            loading: !session.showsEmptyState && session.page?.failure == nil && session.error == nil
                                && (session.page?.loading ?? true),
                            progress: session.page?.loadingProgress ?? 0
                        ) {
                            if coordinator.store.spaceVPN.available {
                                VPNButton(
                                    store: coordinator.store, vpn: coordinator.store.spaceVPN,
                                    spaceID: session.networkSpaceID)
                            }
                        }
                    }
            }
        }
        .overlay(alignment: .bottom) {
            ToastPresentation(toast: session.copyFeedback) { id in
                if session.copyFeedback?.matches(id) == true { session.copyFeedback = nil }
            }
            .padding(.bottom, 22)
        }
        .avenPopoverHost()
        .onAppear {
            address = session.record.url.absoluteString == "about:blank" ? "" : session.record.url.absoluteString
            if address.isEmpty { editAddress() }
        }
        .onChange(of: session.addressFocusRequest) { editAddress() }
        .onChange(of: addressFocused) { if !addressFocused { session.editingAddress = false } }
        .onChange(of: session.record.url) {
            if !session.editingAddress {
                address =
                    session.record.url.absoluteString == "about:blank" ? "" : session.record.url.absoluteString
            }
        }
        .alert(
            "Glance",
            isPresented: Binding(
                get: { session.error != nil && session.page != nil }, set: { if !$0 { session.error = nil } })
        ) {
            Button("OK") { session.error = nil }
        } message: {
            Text(session.error ?? "")
        }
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
            Button { session.page?.goBack() } label: { Image(avenSymbol: "arrow.left").frame(width: 24, height: 24) }.disabled(session.page?.canGoBack != true).help("Go Back").accessibilityLabel("Go Back")
            addressField
            Button { session.page?.reload() } label: { Image(avenSymbol: "arrow.clockwise").frame(width: 24, height: 24) }.help("Reload").accessibilityLabel("Reload")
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
        Label(
            coordinator.store.presentationWorkspace.profiles.first { $0.id == session.record.profileID }?.name
                ?? "Profile", avenSymbol: "person.crop.circle.fill"
        )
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
                            Image(avenSymbol: securitySymbol, size: 10)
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
                    ForEach(coordinator.store.presentationWorkspace.spaces) { space in Button(space.name) { coordinator.promote(session, to: space) } }
                } label: {
                    Image(avenSymbol: "chevron.down", size: 9, weight: .semibold)
                }
                .menuStyle(.button).menuIndicator(.hidden)
                .buttonStyle(AvenButtonStyle(layout: .icon(30), radius: 6)).accessibilityLabel("Choose Space")
            }.fixedSize().background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6)).disabled(session.page == nil)
        }.padding(.horizontal, 8).frame(height: 40).font(.system(size: 12, weight: .medium)).buttonStyle(AvenButtonStyle(layout: .row))
    }
}
