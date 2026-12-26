import AppKit
import AvenBridge
import AvenCore
import AvenWebKit
import WebKit

/// The native tab still belongs to Aven. WebKit owns its documents and media keys.
@MainActor
final class StreamingPage: NSObject, AVPage {
    let identifier: String
    let profile: UUID
    let host: String
    private let page: WebKitPage
    private var web: WKWebView { page.view }
    var session: ProfileCookieSession?
    private(set) var switchRevision = 0
    private var pending: URL?
    private(set) var entryURL: URL?
    private(set) var entryCoverage: ProfileCookieSession.Coverage?
    private var retired = false
    private var notice: String?
    private var lastVisit: Date?
    var changed: (() -> Void)?
    var leave: ((URL) -> Void)?
    var allows: ((URL) -> Bool)?
    var visit: ((BrowserHistoryImport.Visit, Bool) -> Void)?

    init(id: UUID, profile: UUID, host: String, dataStore: WKWebsiteDataStore) {
        identifier = id.uuidString
        self.profile = profile
        self.host = host
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = true
        page = WebKitPage(configuration: configuration, profile: profile, downloads: nil)
        super.init()
        page.collectsNavigationTrail = true
        page.didChange = { [weak self] in self?.changed?() }
        page.route = { [weak self] url, _ in
            guard let self, !retired else { return true }
            if allows?(url) == true {
                notice = nil
                return false
            }
            // Never replay a form, response, or opaque request in another engine.
            notice = "This destination is outside the playback site. Continue in Chromium."
            changed?()
            return true
        }
        page.didFinishVisit = { [weak self] url, title, date in
            self?.finishedVisit(url, title: title, date: date)
        }
    }

    func finishedVisit(_ url: URL, title: String, date: Date) {
        guard !retired else { return }
        // WebKit keeps the original timestamp when the player supplies its title later.
        let isTitleUpdate = lastVisit == date
        lastVisit = date
        guard allows?(url) == true,
            let row = BrowserHistoryImport.Visit(
                url.absoluteString, title: title,
                microseconds: Int64(date.timeIntervalSince1970 * 1_000_000), now: Date())
        else { return }
        visit?(row, isTitleUpdate)
    }

    func retire() {
        guard !retired else { return }
        retired = true
        session = nil
        entryURL = nil
        entryCoverage = nil
        pending = nil
        changed = nil
        leave = nil
        allows = nil
        visit = nil
        page.close()
        web.isHidden = true
        web.removeFromSuperview()
        web.pauseAllMediaPlayback(completionHandler: nil)
        web.loadHTMLString("", baseURL: nil)
    }

    var accessLocked = false { didSet { if accessLocked { retire() } } }
    var nativeView: NSView { web }
    var permissionRequest: AVPermissionRequest? { nil }
    var openingURL: URL? { nil }
    var openingModifiers: UInt { 0 }
    var openingScreenPoint: NSValue? { nil }
    var openedFromContextMenu: Bool { false }
    var title: String { web.title ?? host }
    var favicon: NSImage? { nil }
    var url: URL? { pending ?? page.pageActionURL ?? page.committedURL ?? page.requestedURL }
    var committedURL: URL? { page.pageActionURL ?? page.committedURL }
    var loading: Bool { pending != nil || web.isLoading }
    var loadingProgress: Double { web.estimatedProgress }
    var connectionSecurity: AVConnectionSecurity {
        switch page.connection.security {
        case .secure: .secure
        case .warning: .warning
        case .dangerous: .dangerous
        case .unknown: .unknown
        }
    }
    var hasCertificate: Bool { false }
    var blockedAds: UInt { 0 }
    var blockedTrackers: UInt { 0 }
    var requiresCloseConfirmation: Bool { false }
    var audioMuted = false {
        didSet {
            if audioMuted != oldValue { web.setAllMediaPlaybackSuspended(audioMuted, completionHandler: nil) }
        }
    }
    var ignoresSiteStyles = false
    var audible: Bool { false }
    var mediaKind: AVMediaKind { .none }
    var mediaPlaying: Bool { false }
    var canTogglePlayback: Bool { false }
    var canGoToPreviousTrack: Bool { false }
    var canGoToNextTrack: Bool { false }
    var pictureInPicture: Bool { false }
    var meeting: Bool { false }
    var canFloatMeeting: Bool { false }
    var zoomFactor: Double { web.pageZoom }
    var findMatchCount = 0
    var findActiveMatch = 0
    var failure: String? { notice ?? page.failure }
    var canGoBack: Bool { web.canGoBack }
    var canGoForward: Bool { web.canGoForward }
    var navigationHistory: [String: Any]? {
        guard let trail = page.navigationTrail else { return nil }
        return ["urls": trail.addresses.map(\.absoluteString), "selectedIndex": trail.index]
    }
    func beginSwitch() -> Int {
        switchRevision += 1
        pending = nil
        return switchRevision
    }

    func load(_ url: URL) {
        guard !retired else { return }
        // Address entry still follows the exact host selected for this engine.
        guard StreamingRules.host(url) == host, allows?(url) == true else { leave?(url); return }
        notice = nil
        guard let session else { return }
        if entryURL == nil { entryURL = url }
        let revision = beginSwitch()
        pending = url
        session.synchronize { [weak self] success in
            guard let self, !retired, revision == switchRevision else { return }
            pending = nil
            guard success, allows?(url) == true else {
                notice = "Couldn’t reconcile sign-ins. Use Chromium and check playback settings."
                changed?()
                return
            }
            // Keep the handoff result stable as the site sets its own cookies.
            if entryCoverage == nil { entryCoverage = self.session?.coverage }
            page.load(url)
        }
    }
    func loadWebLink(_ url: URL) { load(url) }
    func loadLinkPreview(_ url: URL) { load(url) }
    func promoteLinkPreview() {}
    func goBack() { web.goBack() }
    func goForward() { web.goForward() }
    func stop() {
        _ = beginSwitch()
        web.stopLoading()
    }
    func reload() { notice = nil; web.reload() }
    func perform(_ action: AVPageAction) {
        switch action {
        case .reloadBypassingCache: web.reloadFromOrigin()
        case .zoomIn: web.pageZoom = min(5, web.pageZoom + 0.1)
        case .zoomOut: web.pageZoom = max(0.25, web.pageZoom - 0.1)
        case .resetZoom: web.pageZoom = 1
        default: return
        }
        changed?()
    }
    func findText(_ text: String, forward: Bool, next: Bool) {
        let options = WKFindConfiguration()
        options.backwards = !forward
        web.find(text, configuration: options) { [weak self] result in
            self?.findMatchCount = result.matchFound ? 1 : 0
            self?.findActiveMatch = self?.findMatchCount ?? 0
            self?.changed?()
        }
    }
    func stopFinding() { web.find("", configuration: WKFindConfiguration()) { _ in } }
    func setVisible(_ visible: Bool) { web.isHidden = !visible || retired }
    func resize(to size: NSSize) { web.setFrameSize(size) }
    func focus() { if !retired { web.window?.makeFirstResponder(web) } }
    func requestClose(_ completion: @escaping @Sendable (Bool) -> Void) { completion(true) }

    // Chromium-only capabilities are unavailable for this surface.
    var extensionActions: [[String: Any]] { [] }
    func performExtensionAction(
        _ identifier: String, completion: @escaping @Sendable (AVExtensionPopup?, String?) -> Void
    ) { completion(nil, "Extensions are unavailable during WebKit playback.") }
    func insertMediaText(_ text: String) -> Bool { false }
    func restoreNavigation(_ urls: [String], selectedIndex: Int) -> Bool { false }
    func extractReaderArticle(_ completion: @escaping @Sendable ([String: Any]?) -> Void) { completion(nil) }
    var screenshotViewport: NSRect { .zero }
    func captureScreenshot(in region: NSRect, completion: @escaping @Sendable (NSImage?) -> Void) { completion(nil) }
    func screenshotElement(at point: NSPoint, completion: @escaping @Sendable (NSValue?) -> Void) { completion(nil) }
}

extension StreamingPage {
    var profileDocument: String {
        guard page.hasCommittedDocument, let committedURL, ProfileSite.host(committedURL) == host else { return "" }
        return page.documentRevision.uuidString
    }

    func fillProfileFields(
        _ fields: [String: String], url: URL, document: String, automaticSignIn: Bool,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        guard !retired, !accessLocked, !web.isHidden, !loading, failure == nil, web.window?.isKeyWindow == true,
            web.url == url, profileDocument == document, !document.isEmpty, connectionSecurity == .secure,
            allows?(url) == true, ProfileSite.host(url) == host
        else { completion(false); return }
        web.callAsyncJavaScript(
            Self.fillScript,
            arguments: ["values": fields, "expected": "https://" + host, "automatic": automaticSignIn], in: nil,
            in: .defaultClient
        ) { result in
            completion((try? result.get() as? Bool) == true)
        }
    }

    // Fixed source, isolated world, main frame. No form data is returned to Aven.
    static let fillScript = """
        if (self !== top || !isSecureContext || location.origin !== expected || document.hidden) return false;
        const active = document.activeElement;
        const form = active?.form;
        if (!(form instanceof HTMLFormElement) || form.autocomplete === 'off' ||
            typeof form.action !== 'string' || new URL(form.action || location.href, location.href).origin !== expected) return false;
        const inputs = Array.from(form.elements).filter(input => input instanceof HTMLInputElement &&
            input.form === form && !input.disabled && !input.readOnly && input.autocomplete !== 'off' &&
            input.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}) && input.getClientRects().length);
        if (!inputs.includes(active)) return false;
        const targets = [];
        if (Object.hasOwn(values, 'password')) {
            if (active.type !== 'password' || active.value || active.autocomplete.includes('new-password') ||
                active.autocomplete.includes('one-time-code') || inputs.filter(i => i.type === 'password').length !== 1)
                return false;
            const users = inputs.filter(i => ['email','text'].includes(i.type) &&
                ['username','email'].includes(i.autocomplete));
            if (users.length > 1 || (users[0]?.value && users[0].value !== values.username)) return false;
            if (users.length && !users[0].value) targets.push([users[0], values.username]);
            targets.push([active, values.password]);
        } else {
            const payment = Object.hasOwn(values, 'cc-number');
            if (payment && (active.autocomplete !== 'cc-number' || active.value ||
                inputs.filter(i => i.autocomplete === 'cc-number').length !== 1)) return false;
            for (const i of inputs) {
                if (!i.value && ['email','text','tel','number'].includes(i.type) &&
                    i.autocomplete.startsWith('cc-') === payment && Object.hasOwn(values, i.autocomplete)
                    && values[i.autocomplete]) targets.push([i, values[i.autocomplete]]);
            }
            if (payment && !targets.some(([i]) => i === active)) return false;
        }
        const action = form.action;
        const submitters = () => Array.from(form.elements).filter(i => i.type === 'submit');
        const button = submitters()[0];
        const intent = [button?.name, button?.value];
        const canSubmit = () => (button instanceof HTMLButtonElement || button instanceof HTMLInputElement) &&
            button.form === form && button.type === 'submit' && !button.matches(':disabled') &&
            button.name === intent[0] && button.value === intent[1] && submitters().length === 1 &&
            !['formaction','formmethod','formtarget','formenctype','formnovalidate'].some(a => button.hasAttribute(a)) &&
            !form.ownerDocument.querySelector('base[target]') && !form.noValidate &&
            !Array.from(form.ownerDocument.querySelectorAll('input[type=image]')).some(i => i.form === form) &&
            button.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}) && button.getClientRects().length;
        const eligible = () => canSubmit() && active.type === 'password' && active.autocomplete === 'current-password' &&
            targets.length === 2 && ['email','text'].includes(targets[0][0].type) &&
            ['username','email'].includes(targets[0][0].autocomplete) && form.autocomplete !== 'off' &&
            form.action === action && form.method === 'post' && (!form.target || form.target === '_self') &&
            document.hasFocus() && document.activeElement === active && !document.hidden && form.isConnected &&
            targets.every(([i]) => i.form === form && !i.disabled && !i.readOnly &&
                i.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}) && i.getClientRects().length) &&
            Array.from(form.elements).filter(i => !['hidden','submit','button'].includes(i.type)).length === 2;
        const submit = typeof automatic !== 'undefined' && automatic === true &&
            Object.hasOwn(values, 'password') && eligible();
        for (const [i,v] of targets) i.value = v;
        for (const [i] of targets) i.dispatchEvent(new Event('input', {bubbles:true}));
        if (submit && eligible() && targets.every(([i,v]) => v && i.value === v)) {
            HTMLFormElement.prototype.requestSubmit.call(form, button);
        }
        return targets.length > 0;
        """
}
