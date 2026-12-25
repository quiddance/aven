import AvenCore
import Foundation
import WebKit

@MainActor
package final class WebKitDriver: BrowserDriver {
    private final class ArchivedInteraction {
        let profile: UUID
        let url: URL
        let destinations: [URL]
        let state: Any

        init(profile: UUID, url: URL, destinations: [URL], state: Any) {
            self.profile = profile
            self.url = url
            self.destinations = destinations
            self.state = state
        }
    }

    package let engine: BrowserEngine = .webKit
    private let privateStore: WKWebsiteDataStore?
    private var pages: [UUID: WebKitPage] = [:]
    private var dataStores: [UUID: WKWebsiteDataStore] = [:]
    private let archivedInteractions = NSCache<NSUUID, ArchivedInteraction>()
    package let downloads: WebKitDownloads
    private var contentRules: [WKContentRuleList] = []
    private var allowsNetworkNavigation = true

    private let websiteStyles: ((UUID, URL) -> [String])?

    package init(
        isPrivate: Bool = false,
        websiteStyles: ((UUID, URL) -> [String])? = nil
    ) {
        self.websiteStyles = websiteStyles
        privateStore = isPrivate ? .nonPersistent() : nil
        downloads = WebKitDownloads(isPrivate: isPrivate)
    }

    package func createPage(_ id: UUID, profile: UUID, completion: @escaping (WebKitPage?, String?) -> Void) {
        if let page = pages[id] {
            if page.profile == profile {
                completion(page, nil)
            } else {
                completion(nil, "The tab already belongs to another profile.")
            }
            return
        }
        let configuration = WKWebViewConfiguration()
        let dataStore = privateStore ?? dataStores[profile] ?? WKWebsiteDataStore(forIdentifier: profile)
        if privateStore == nil { dataStores[profile] = dataStore }
        configuration.websiteDataStore = dataStore
        for rule in contentRules { configuration.userContentController.add(rule) }
        #if os(iOS)
            configuration.allowsPictureInPictureMediaPlayback = true
            configuration.allowsInlineMediaPlayback = true
        #endif
        let page = WebKitPage(configuration: configuration, profile: profile, downloads: downloads)
        if privateStore == nil, let websiteStyles {
            page.websiteStyles = WebKitWebsiteStyles { websiteStyles(profile, $0) }
        }
        page.allowsNetworkNavigation = allowsNetworkNavigation
        pages[id] = page
        completion(page, nil)
    }

    package func refreshWebsiteStyles(in profile: UUID) {
        for page in pages.values where page.profile == profile { page.refreshWebsiteStyles() }
    }

    package func applyContentRules(_ rules: [WKContentRuleList]) {
        for page in pages.values {
            let controller = page.view.configuration.userContentController
            for rule in contentRules { controller.remove(rule) }
            for rule in rules { controller.add(rule) }
        }
        contentRules = rules
    }

    package func setAllowsNetworkNavigation(_ allowed: Bool) {
        allowsNetworkNavigation = allowed
        for page in pages.values { page.allowsNetworkNavigation = allowed }
    }

    package func archiveInteraction(from id: UUID, as archiveID: UUID, at url: URL) {
        guard let page = pages[id], page.canArchiveInteraction, page.committedURL == url, page.view.url == url,
            !page.view.isLoading, page.failure == nil, page.view.canGoBack || page.view.canGoForward
        else { return }
        let history = page.view.backForwardList
        guard let current = history.currentItem, current.url == url, current.initialURL == url else { return }
        let destinations = (history.backList + [current] + history.forwardList).flatMap { [$0.url, $0.initialURL] }
        guard destinations.allSatisfy({ WebKitPage.supports($0) && $0.user == nil && $0.password == nil }),
            let state = page.view.interactionState
        else { return }
        archivedInteractions.setObject(
            ArchivedInteraction(profile: page.profile, url: url, destinations: destinations, state: state),
            forKey: archiveID as NSUUID)
    }

    package func prepareArchivedInteraction(_ archiveID: UUID, for tabID: UUID) {
        guard let saved = takeArchivedInteraction(archiveID) else { return }
        archivedInteractions.setObject(saved, forKey: tabID as NSUUID)
    }

    package func restoreArchivedInteraction(
        _ id: UUID, at url: URL, allowsDestination: (URL) -> Bool, retry: @escaping () -> Void
    ) -> Bool {
        guard let saved = takeArchivedInteraction(id), let page = pages[id],
            allowsNetworkNavigation, page.profile == saved.profile, saved.url == url,
            saved.destinations.allSatisfy(allowsDestination)
        else { return false }
        page.restoreInteraction(saved.state, at: url, retry: retry)
        return true
    }

    private func takeArchivedInteraction(_ id: UUID) -> ArchivedInteraction? {
        let key = id as NSUUID
        let saved = archivedInteractions.object(forKey: key)
        archivedInteractions.removeObject(forKey: key)
        return saved
    }

    package func discardArchivedInteraction(_ id: UUID) { archivedInteractions.removeObject(forKey: id as NSUUID) }

    package func discardArchivedInteractions(_ ids: [UUID]) {
        for id in ids { discardArchivedInteraction(id) }
    }

    package func discardAllArchivedInteractions() { archivedInteractions.removeAllObjects() }

    package func reidentifyPage(_ id: UUID, as replacement: UUID) {
        pages[replacement] = pages.removeValue(forKey: id)
    }

    package func closePage(_ id: UUID) {
        discardArchivedInteraction(id)
        pages.removeValue(forKey: id)?.close()
    }
}

@MainActor
package final class WebKitPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    package enum RoutedNavigation: Equatable {
        case ordinaryGET, formGET, unsupported
    }

    private struct ArchivedNavigation {
        let id = UUID()
        let url: URL
        let retry: () -> Void
        var rejected = false
    }

    private struct SavedHistoryLoad {
        let address: URL
        let finish: (Bool) -> Void
        var allowedRequest = false
        var acceptedResponse = false
        var finished = false
    }

    package let view: WKWebView
    package let profile: UUID
    package private(set) var failure: String?
    package private(set) var committedURL: URL?
    package private(set) var requestedURL: URL?
    package private(set) var tlsFailureURL: URL?
    package private(set) var pageActionRevision = UUID()
    package private(set) var documentRevision = UUID()
    package private(set) var mediaPermission: WebKitMediaPermission?
    package var canPresentMediaPermission: (() -> Bool)?
    package var webInspectionInvalidated: (() -> Void)?
    package var requestedClose: (() -> Void)?
    package var didChange: (() -> Void)?
    package var didFinishVisit: ((URL, String, Date) -> Void)?
    fileprivate var websiteStyles: WebKitWebsiteStyles?

    fileprivate func refreshWebsiteStyles() {
        guard let url = committedURL else { return }
        websiteStyles?.publish(for: url, in: view)
    }
    package var openTab: ((URL) -> Void)?
    package var route: ((URL, RoutedNavigation) -> Bool)?
    package var dialog: ((WebKitDialog) -> Void)?
    package var allowsNetworkNavigation = true {
        didSet {
            view.allowsBackForwardNavigationGestures = allowsNetworkNavigation && !isRestoringArchivedInteraction
            if !allowsNetworkNavigation {
                invalidateWebInspection()
                rejectArchivedNavigation()
                finishHistoryLoad(false)
                if view.isLoading { view.stopLoading() }
            }
        }
    }
    #if os(iOS)
        package var linkPreview: ((URL, LinkPresentation) -> Void)?
        package var linkPresentation: ((URL, Bool, Bool, Bool) -> LinkPresentation?)?
        package var allowsGlance: (() -> Bool)?
    #endif

    private let downloads: WebKitDownloads?
    private var observations: [NSKeyValueObservation] = []
    private var currentNavigation: WKNavigation?
    private var committedDocumentRevision: UUID?
    package var hasCommittedDocument: Bool { committedDocumentRevision == documentRevision }
    private weak var workspaceRestoration: WKNavigation?
    private var archivedNavigation: ArchivedNavigation?
    private(set) var canArchiveInteraction = true
    package var isRestoringArchivedInteraction: Bool { archivedNavigation != nil }
    package var collectsNavigationTrail = false
    package var restoredNavigationTrail: WebKitNavigationTrail? {
        get { restoredHistory }
        set {
            restoredHistory = newValue
            restoredHistoryAnchor = nil
            bindRestoredHistoryAnchor()
        }
    }
    private var restoredHistory: WebKitNavigationTrail?
    private var restoredHistoryAnchor: WKBackForwardListItem?
    private var eligibleHistoryItems: [WKBackForwardListItem: URL] = [:]
    private weak var finishedHistoryItem: WKBackForwardListItem?
    private var appHistoryAddress: URL?
    private var proposedHistoryAddress: URL?
    private var activeHistoryAddress: URL?
    private var proposedHistoryReusesItem = false
    private var activeHistoryReusesItem = false
    private var historyResponseAccepted: Bool?
    private var savedHistoryLoad: SavedHistoryLoad?
    private var visitStartedAt: Date?
    private var visitMayBeSaved = false
    private var credentialedNavigation = false
    private var finishedVisit: (url: URL, date: Date, recordedTitle: String?)?

    package init(configuration: WKWebViewConfiguration, profile: UUID, downloads: WebKitDownloads?) {
        #if os(iOS)
            view = WebKitBrowserView(frame: .zero, configuration: configuration)
        #else
            view = WKWebView(frame: .zero, configuration: configuration)
        #endif
        self.profile = profile
        self.downloads = downloads
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isInspectable = false
        view.allowsBackForwardNavigationGestures = true
        #if os(iOS)
            view.isFindInteractionEnabled = true
        #endif
        observations = [
            observe(\.title, changesTitle: true), observePageURL(), observe(\.isLoading), observe(\.estimatedProgress),
            observe(\.canGoBack), observe(\.canGoForward),
            observe(\.hasOnlySecureContent), observe(\.serverTrust), observe(\.underPageBackgroundColor),
        ]
    }

    private func observe<Value>(_ key: KeyPath<WKWebView, Value>, changesTitle: Bool = false) -> NSKeyValueObservation {
        view.observe(key) { [weak self] _, _ in
            Task { @MainActor in
                if changesTitle { self?.recordFinishedVisit() }
                self?.didChange?()
            }
        }
    }

    private func observePageURL() -> NSKeyValueObservation {
        view.observe(\.url, options: [.old, .new]) { [weak self] _, change in
            guard change.oldValue != change.newValue else { return }
            // WKWebView updates its displayed URL on the UI actor.
            MainActor.assumeIsolated {
                self?.pageActionRevision = UUID()
                self?.invalidateWebInspection()
            }
            Task { @MainActor in self?.didChange?() }
        }
    }

    package static func supports(_ url: URL) -> Bool {
        url.absoluteString == "about:blank"
            || (["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false)
    }

    @discardableResult
    package func load(_ url: URL, restoringWorkspace: Bool = false) -> Bool {
        invalidateWebInspection()
        guard Self.supports(url) else {
            failure = "This address can’t open in WebKit."
            didChange?()
            return false
        }
        guard allowsNetworkNavigation || url.absoluteString == "about:blank" else { return false }
        archivedNavigation = nil
        view.allowsBackForwardNavigationGestures = allowsNetworkNavigation
        requestedURL = url
        pageActionRevision = UUID()
        tlsFailureURL = nil
        failure = nil
        appHistoryAddress = url
        currentNavigation = view.load(URLRequest(url: url))
        if restoringWorkspace { workspaceRestoration = currentNavigation }
        didChange?()
        return true
    }

    package func loadSavedHistoryAddress(_ address: URL, finish: @escaping (Bool) -> Void) {
        guard savedHistoryLoad == nil, WebKitNavigationTrail.supports(address),
            WebKitHistory.historyAddress(address) == address
        else { finish(false); return }
        savedHistoryLoad = SavedHistoryLoad(address: address, finish: finish)
        if !load(address) { finishHistoryLoad(false) }
    }

    package func completeSavedHistoryLoad() { savedHistoryLoad = nil }

    private func finishHistoryLoad(_ succeeded: Bool) {
        guard let load = savedHistoryLoad, !load.finished else { return }
        savedHistoryLoad?.finished = true
        if !succeeded { view.stopLoading() }
        Task { @MainActor in load.finish(succeeded) }
    }

    package func clearNavigationTrail() {
        restoredNavigationTrail = nil
        eligibleHistoryItems.removeAll()
        finishedHistoryItem = nil
        proposedHistoryAddress = nil
        activeHistoryAddress = nil
    }

    package var canUseRestoredNavigationTrail: Bool {
        savedHistoryLoad == nil && !isRestoringArchivedInteraction && !view.isLoading && failure == nil
            && committedURL != nil && committedURL == view.url
            && finishedHistoryItem === view.backForwardList.currentItem
            && !view.canGoBack && !view.canGoForward
    }

    package var isAwaitingRestoredNavigationAnchor: Bool {
        restoredNavigationTrail != nil && restoredHistoryAnchor == nil
    }

    package var navigationTrail: WebKitNavigationTrail? {
        guard collectsNavigationTrail, canArchiveInteraction, !view.isLoading, failure == nil,
            let current = view.backForwardList.currentItem, finishedHistoryItem === current,
            let url = committedURL, view.url == url, eligibleHistoryItems[current] == url
        else { return nil }
        let back = view.backForwardList.backList.suffix(24)
        let forward = view.backForwardList.forwardList.prefix(24)
        let items = Array(back) + [current] + Array(forward)
        let addresses = items.compactMap { eligibleHistoryItems[$0] == $0.url ? $0.url : nil }
        guard addresses.count == items.count else { return nil }
        if let restored = restoredNavigationTrail, let anchor = restoredHistoryAnchor, anchor === items.first {
            if canUseRestoredNavigationTrail { return restored }
            // A new live branch supersedes saved Forward. Only the older prefix precedes the original native item.
            let older = restored.addresses.prefix(restored.index).suffix(24 - back.count)
            return WebKitNavigationTrail(
                profile: profile, addresses: Array(older) + addresses, index: older.count + back.count)
        }
        return WebKitNavigationTrail(profile: profile, addresses: addresses, index: back.count)
    }

    func restoreInteraction(_ state: Any, at url: URL, retry: @escaping () -> Void) {
        invalidateWebInspection()
        archivedNavigation = ArchivedNavigation(url: url, retry: retry)
        view.allowsBackForwardNavigationGestures = false
        requestedURL = url
        view.interactionState = state
        if view.backForwardList.currentItem?.url != url { rejectArchivedNavigation() }
    }

    private func rejectArchivedNavigation() {
        guard let attempt = archivedNavigation, !attempt.rejected else { return }
        archivedNavigation?.rejected = true
        Task { @MainActor [weak self] in
            guard let self, archivedNavigation?.id == attempt.id else { return }
            archivedNavigation = nil
            attempt.retry()
        }
    }

    package func close() {
        invalidateWebInspection()
        archivedNavigation = nil
        savedHistoryLoad = nil
        answerMediaPermission(allowed: false)
        pageActionRevision = UUID()
        documentRevision = UUID()
        observations.removeAll()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.stopLoading()
    }

    private func invalidateWebInspection() {
        if view.isInspectable { view.isInspectable = false }
        webInspectionInvalidated?()
    }

    package func snapshot() -> PageNavigationSnapshot {
        PageNavigationSnapshot(
            url: committedURL == view.url ? committedURL : nil, committedURL: committedURL,
            title: committedURL == view.url ? view.title ?? "" : "", favicon: nil, muted: false,
            loading: view.isLoading, failed: failure != nil, history: nil)
    }

    package func readerArticle(tabID: UUID) async -> ReaderArticle? {
        guard let url = committedURL, !view.isLoading else { return nil }
        let script = """
            const article = document.querySelector('article, main, [role=main]');
            if (!article) return null;
            const blocks = Array.from(article.querySelectorAll('h1,h2,h3,h4,h5,h6,p,blockquote'))
                .slice(0, 400)
                .map(node => ({text: node.innerText.trim().slice(0, 4000), heading: /^H[1-6]$/.test(node.tagName)}))
                .filter(block => block.text.length);
            return {title: document.title, blocks};
            """
        let result = try? await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard let snapshot = result as? [String: Any], committedURL == url, !view.isLoading else { return nil }
        return ReaderArticle(tabID: tabID, sourceURL: url, fallbackTitle: view.title ?? "", snapshot: snapshot)
    }

    package func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if let load = savedHistoryLoad {
            guard !load.finished, !load.allowedRequest, allowsNetworkNavigation,
                action.targetFrame?.isMainFrame == true, action.request.url == load.address,
                !action.shouldPerformDownload,
                Self.routedNavigation(action.request, type: action.navigationType) == .ordinaryGET
            else {
                decisionHandler(.cancel)
                if action.targetFrame?.isMainFrame == true { finishHistoryLoad(false) }
                return
            }
            savedHistoryLoad?.allowedRequest = true
            allowNavigation(action, decisionHandler: decisionHandler)
            return
        }
        if let attempt = archivedNavigation, action.targetFrame?.isMainFrame != false {
            guard !attempt.rejected, allowsNetworkNavigation, action.targetFrame?.isMainFrame == true,
                action.request.url == attempt.url, !action.shouldPerformDownload,
                Self.isEligibleForArchivedInteraction(action.request, type: action.navigationType)
            else {
                decisionHandler(.cancel)
                rejectArchivedNavigation()
                return
            }
            archivedNavigation = nil
            view.allowsBackForwardNavigationGestures = true
        }
        guard let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        if !allowsNetworkNavigation, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.cancel)
            return
        }
        let webDownload = action.shouldPerformDownload && ["blob", "data"].contains(url.scheme?.lowercased() ?? "")
        if let frame = action.targetFrame, !frame.isMainFrame {
            allowNavigation(action, decisionHandler: decisionHandler)
        } else if webDownload {
            decisionHandler(downloads == nil ? .cancel : .download)
        } else if !Self.supports(url) {
            decisionHandler(.cancel)
        } else if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, action.request.httpMethod == "GET" {
                #if os(iOS)
                    if let mode = previewMode(for: action, opensNewPage: true) {
                        linkPreview?(url, mode)
                        return
                    }
                #endif
                openTab?(url)
            }
        } else {
            #if os(iOS)
                if action.navigationType == .linkActivated, action.request.httpMethod == "GET",
                    let mode = previewMode(for: action, opensNewPage: false)
                {
                    decisionHandler(.cancel)
                    linkPreview?(url, mode)
                    return
                }
            #endif
            if route?(url, Self.routedNavigation(action.request, type: action.navigationType)) == true {
                decisionHandler(.cancel)
            } else {
                allowNavigation(action, decisionHandler: decisionHandler)
            }
        }
    }

    private func allowNavigation(
        _ action: WKNavigationAction, decisionHandler: (WKNavigationActionPolicy) -> Void
    ) {
        if action.shouldPerformDownload {
            decisionHandler(downloads == nil ? .cancel : .download)
        } else {
            // Close the inspector before a new top-level request, including a reload that could redirect.
            if action.targetFrame?.isMainFrame == true {
                invalidateWebInspection()
                observeHistoryRequest(action)
            }
            // Opaque history can retain a request even after the page navigates away.
            if !Self.isEligibleForArchivedInteraction(action.request, type: action.navigationType) {
                withholdArchivedInteraction()
            }
            decisionHandler(.allow)
        }
    }

    private func observeHistoryRequest(_ action: WKNavigationAction) {
        guard collectsNavigationTrail else { return }
        let requested = appHistoryAddress
        appHistoryAddress = nil
        proposedHistoryAddress = nil
        proposedHistoryReusesItem = false
        guard let address = action.request.url, WebKitNavigationTrail.supports(address),
            WebKitHistory.historyAddress(address) == address,
            Self.routedNavigation(action.request, type: action.navigationType) == .ordinaryGET
        else { return }
        switch action.navigationType {
        case .linkActivated:
            proposedHistoryAddress = address
        case .other where requested == address:
            proposedHistoryAddress = address
        case .backForward, .reload:
            proposedHistoryAddress = address
            proposedHistoryReusesItem = true
        default: break
        }
    }

    package func withholdArchivedInteraction() {
        canArchiveInteraction = false
        clearNavigationTrail()
    }

    static func isEligibleForArchivedInteraction(_ request: URLRequest, type: WKNavigationType) -> Bool {
        routedNavigation(request, type: type) == .ordinaryGET
    }

    static func routedNavigation(_ request: URLRequest, type: WKNavigationType) -> RoutedNavigation {
        guard request.httpMethod == "GET", request.httpBody == nil, request.httpBodyStream == nil else {
            return .unsupported
        }
        return type == .formSubmitted || type == .formResubmitted ? .formGET : .ordinaryGET
    }

    #if os(iOS)
        private func previewMode(for action: WKNavigationAction, opensNewPage: Bool) -> LinkPresentation? {
            guard !action.shouldPerformDownload, let url = action.request.url, linkPreview != nil else { return nil }
            if #available(iOS 18.4, *) {
                let modifiers = action.modifierFlags.intersection([.alternate, .command, .control, .shift])
                if modifiers.contains([.alternate, .command]), let mode = linkPresentation?(url, true, false, false) {
                    return mode
                }
                return linkPresentation?(url, false, modifiers == .shift, opensNewPage && modifiers.isEmpty)
            }
            return linkPresentation?(url, false, false, opensNewPage)
        }

        package func webView(
            _ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
            completionHandler: @escaping (UIContextMenuConfiguration?) -> Void
        ) {
            guard let url = elementInfo.linkURL, WebsiteProfile.host(of: url) != nil, linkPreview != nil else {
                completionHandler(
                    UIContextMenuConfiguration(identifier: nil, previewProvider: nil, actionProvider: nil))
                return
            }
            let glance = allowsGlance?() == true
            let revision = documentRevision
            completionHandler(
                UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] suggested in
                    func action(_ title: String, _ symbol: String, _ mode: LinkPresentation) -> UIAction {
                        UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in
                            guard let self, documentRevision == revision else { return }
                            linkPreview?(url, mode)
                        }
                    }
                    var actions = [action("Quick View", "rectangle.inset.filled", .quickView)]
                    if glance { actions.append(action("Open in Glance", "rectangle.on.rectangle", .glance)) }
                    let openInTab = UIAction(title: "Open Link in New Tab", image: UIImage(systemName: "plus.square")) {
                        [weak self] _ in
                        guard let self, documentRevision == revision else { return }
                        openTab?(url)
                    }
                    return UIMenu(children: suggested + [openInTab] + actions)
                })
        }
    #endif

    package func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let load = savedHistoryLoad {
            guard !load.finished, load.allowedRequest, response.isForMainFrame, response.response.url == load.address,
                let http = response.response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                response.canShowMIMEType, !Self.isAttachment(http)
            else {
                decisionHandler(.cancel)
                if response.isForMainFrame { finishHistoryLoad(false) }
                return
            }
            savedHistoryLoad?.acceptedResponse = true
        }
        if response.isForMainFrame, let url = response.response.url, route?(url, .unsupported) == true {
            decisionHandler(.cancel)
        } else {
            let http = response.response as? HTTPURLResponse
            let downloads = !response.canShowMIMEType || http.map(Self.isAttachment) == true
            if response.isForMainFrame {
                visitMayBeSaved = !downloads && http.map { (200..<400).contains($0.statusCode) } == true
                historyResponseAccepted =
                    !downloads && http.map { (200..<300).contains($0.statusCode) } == true
                    && response.response.url == activeHistoryAddress
            }
            decisionHandler(downloads ? (self.downloads == nil ? .cancel : .download) : .allow)
        }
    }

    private static func isAttachment(_ response: HTTPURLResponse) -> Bool {
        response.value(forHTTPHeaderField: "Content-Disposition")?.split(separator: ";").first?
            .trimmingCharacters(in: .whitespaces).lowercased() == "attachment"
    }

    package func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        invalidateWebInspection()
        currentNavigation = navigation
        activeHistoryAddress = proposedHistoryAddress
        activeHistoryReusesItem = proposedHistoryReusesItem
        proposedHistoryAddress = nil
        historyResponseAccepted = nil
        if isAwaitingRestoredNavigationAnchor, activeHistoryAddress != restoredNavigationTrail?.current {
            restoredNavigationTrail = nil
        }
        visitStartedAt = Date()
        finishedVisit = nil
        visitMayBeSaved = true
        credentialedNavigation = webView.url.map { $0.user != nil || $0.password != nil } ?? false
        answerMediaPermission(allowed: false)
        pageActionRevision = UUID()
        documentRevision = UUID()
        tlsFailureURL = nil
        requestedURL = webView.url ?? requestedURL
        failure = nil
        didChange?()
    }

    package func webView(
        _ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!
    ) {
        guard navigation === currentNavigation else { return }
        activeHistoryAddress = nil
        historyResponseAccepted = false
        restoredNavigationTrail = nil
        finishHistoryLoad(false)
    }

    package func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        committedDocumentRevision = documentRevision
        committedURL = webView.url
        requestedURL = committedURL
        refreshWebsiteStyles()
        didChange?()
    }

    package func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation === currentNavigation {
            refreshWebsiteStyles()
            finishHistoryItem()
            if let load = savedHistoryLoad {
                finishHistoryLoad(load.acceptedResponse && committedURL == load.address && view.url == load.address)
            }
        }
        if let navigation, navigation === currentNavigation, navigation !== workspaceRestoration,
            visitMayBeSaved, !credentialedNavigation, failure == nil,
            let url = committedURL, url == webView.url, let date = visitStartedAt
        {
            finishedVisit = (url, date, nil)
            recordFinishedVisit()
        }
        didChange?()
    }

    private func finishHistoryItem() {
        guard collectsNavigationTrail, let current = view.backForwardList.currentItem else { return }
        let live = Set(view.backForwardList.backList + [current] + view.backForwardList.forwardList)
        eligibleHistoryItems = eligibleHistoryItems.filter { live.contains($0.key) && $0.key.url == $0.value }
        finishedHistoryItem = current
        guard let address = activeHistoryAddress, address == current.url, address == current.initialURL,
            address == committedURL,
            activeHistoryReusesItem
                ? eligibleHistoryItems[current] == address && historyResponseAccepted != false
                : historyResponseAccepted == true
        else {
            eligibleHistoryItems[current] = nil
            restoredNavigationTrail = nil
            return
        }
        eligibleHistoryItems[current] = address
        if let anchor = restoredHistoryAnchor, let restored = restoredHistory {
            if eligibleHistoryItems[anchor] != restored.current {
                restoredNavigationTrail = nil
            } else if current !== anchor, restored.index < restored.addresses.count - 1 {
                restoredHistory = WebKitNavigationTrail(
                    profile: restored.profile, addresses: Array(restored.addresses.prefix(restored.index + 1)),
                    index: restored.index)
                if restoredHistory == nil { restoredHistoryAnchor = nil }
            }
        }
        bindRestoredHistoryAnchor()
    }

    private func bindRestoredHistoryAnchor() {
        guard isAwaitingRestoredNavigationAnchor, let item = finishedHistoryItem,
            let address = restoredNavigationTrail?.current, eligibleHistoryItems[item] == address,
            item === view.backForwardList.currentItem, !view.canGoBack, !view.canGoForward
        else { return }
        restoredHistoryAnchor = item
    }

    private func recordFinishedVisit() {
        guard let visit = finishedVisit, visit.url == committedURL, visit.url == view.url else { return }
        let title = view.title ?? view.backForwardList.currentItem?.title ?? ""
        guard title != visit.recordedTitle, !title.isEmpty || visit.recordedTitle == nil else { return }
        finishedVisit?.recordedTitle = title
        didFinishVisit?(visit.url, title, visit.date)
    }

    package func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard navigation === currentNavigation else { return }
        finishHistoryLoad(false)
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled { return }
        self.failure = error.localizedDescription
        if WebKitConnection.isTLSFailure(failure) {
            tlsFailureURL = (failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? requestedURL
        }
        answerMediaPermission(allowed: false)
        didChange?()
    }

    package func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    package func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        invalidateWebInspection()
        rejectArchivedNavigation()
        finishHistoryLoad(false)
        answerMediaPermission(allowed: false)
        pageActionRevision = UUID()
        documentRevision = UUID()
        failure = "The page stopped responding. Reload to try again."
        didChange?()
    }

    package func webViewDidClose(_ webView: WKWebView) { requestedClose?() }

    package func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        downloads?.add(download, profile: profile)
    }

    package func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload)
    {
        downloads?.add(download, profile: profile)
    }

    package func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        present(WebKitDialog(frame: frame, message: message, kind: .notice, finish: { _ in completionHandler() }))
    }

    package func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        present(
            WebKitDialog(frame: frame, message: message, kind: .confirmation, finish: { completionHandler($0 != nil) }))
    }

    package func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void
    ) {
        present(WebKitDialog(frame: frame, message: prompt, kind: .text(defaultText ?? ""), finish: completionHandler))
    }

    package func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        guard canPresentMediaPermission?() == true, mediaPermission == nil,
            let source = WebKitMediaPermission.label(origin),
            let requester = WebKitMediaPermission.label(frame.securityOrigin)
        else {
            decisionHandler(.deny)
            return
        }
        let device: String
        switch type {
        case .camera: device = "camera"
        case .microphone: device = "microphone"
        case .cameraAndMicrophone: device = "camera and microphone"
        @unknown default:
            decisionHandler(.deny)
            return
        }
        let embedding = requester == source ? nil : source
        mediaPermission = WebKitMediaPermission(
            origin: requester, embeddingOrigin: embedding, device: device, decision: decisionHandler)
        didChange?()
    }

    package func answerMediaPermission(_ id: UUID? = nil, allowed: Bool) {
        guard let request = mediaPermission, id == nil || request.id == id else { return }
        mediaPermission = nil
        request.finish(allowed: allowed && canPresentMediaPermission?() == true)
        didChange?()
    }

    private func present(_ request: WebKitDialog) {
        if let dialog {
            dialog(request)
        } else {
            request.finish(nil)
        }
    }
}

package struct WebKitDialog: Identifiable {
    package enum Kind { case notice, confirmation, text(String) }

    package let id = UUID()
    package let origin: String
    package let message: String
    package let kind: Kind
    package let finish: (String?) -> Void

    init(frame: WKFrameInfo, message: String, kind: Kind, finish: @escaping (String?) -> Void) {
        let source = frame.securityOrigin
        let port = source.port == 0 ? "" : ":\(source.port)"
        origin = source.host.isEmpty ? "Web page" : "\(source.protocol)://\(source.host)\(port)"
        self.message = String(message.prefix(2000))
        self.kind = kind
        self.finish = finish
    }
}
