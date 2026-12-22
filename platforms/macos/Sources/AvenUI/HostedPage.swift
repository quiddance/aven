#if AVEN_MODULES
    import AppKit
    import AvenCore
    import EidosHost
    import WebKit

    /// Native web-content adapter. Only the validated destination enters WebKit.
    @MainActor
    final class HostedPage: NSObject, WKNavigationDelegate, WKUIDelegate {
        private enum Phase: UInt8 { case loading, ready, redirected, unavailable }
        private let host: String
        private var emit: ((Data) -> Void)?
        private var timeout: Task<Void, Never>?
        private var phase = Phase.loading {
            didSet {
                guard phase != oldValue else { return }
                timeout?.cancel()
                emit?(Data([phase.rawValue]))
            }
        }
        private init(host: String, emit: @escaping (Data) -> Void) {
            self.host = host
            self.emit = emit
        }

        static func register(in registry: EidosNativeRegistry, url: URL) {
            registry.register("aven.hosted-page", version: 1) { label, _, emit, _ in
                if NSApp.activationPolicy() == .prohibited {
                    return EidosNativeComponent(view: NSView(), update: { _ in }, measure: { _ in .zero }, dispose: {})
                }
                let config = WKWebViewConfiguration()
                config.websiteDataStore = .nonPersistent()
                config.preferences.javaScriptCanOpenWindowsAutomatically = false
                let web = WKWebView(frame: .zero, configuration: config)
                web.setAccessibilityLabel(label)
                let delegate = HostedPage(host: url.host ?? "", emit: emit)
                web.navigationDelegate = delegate
                web.uiDelegate = delegate
                web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
                delegate.timeout = Task { [weak delegate] in
                    try? await Task.sleep(for: .seconds(30))
                    if !Task.isCancelled, delegate?.phase == .loading { delegate?.phase = .unavailable }
                }
                return EidosNativeComponent(
                    view: web, update: { _ in }, measure: { _ in .zero },
                    dispose: {
                        delegate.timeout?.cancel()
                        delegate.emit = nil
                        web.navigationDelegate = nil
                        web.uiDelegate = nil
                        web.stopLoading()
                    })
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
            -> WKNavigationActionPolicy
        {
            if action.targetFrame?.isMainFrame == false {
                return ["https", "about", "data", "blob"].contains(action.request.url?.scheme ?? "")
                    ? .allow : .cancel
            }
            guard action.targetFrame != nil, let url = action.request.url,
                HostedAccountPage.accepts(url, host: host), !action.shouldPerformDownload
            else {
                phase = .redirected
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
            -> WKNavigationResponsePolicy
        {
            if response.isForMainFrame {
                guard let url = response.response.url, HostedAccountPage.accepts(url, host: host),
                    response.canShowMIMEType
                else {
                    phase = .redirected
                    return .cancel
                }
                if let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                    phase = .unavailable
                    return .cancel
                }
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if phase == .loading { phase = .ready }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            failed(error)
        }
        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
        ) { failed(error) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { phase = .unavailable }
        private func failed(_ error: Error) {
            if (error as NSError).code != NSURLErrorCancelled && phase != .redirected { phase = .unavailable }
        }
    }
#endif
