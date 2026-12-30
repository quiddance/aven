#if AVEN_FOLIO
    import AppKit
    import WebKit

    // WebKit only lays out a disposable copy. Requests still go through the
    // Space's cookie-free Chromium adapter, never the user's browsing session.
    @MainActor final class FolioPageSnapshot: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
        typealias Fetch = @MainActor (URL) async throws -> (Data, HTTPURLResponse)
        private let document: Data
        private let address: URL
        private let base: URL
        private let encoding: String?
        private let fetch: Fetch
        private var active = 0
        private var remaining = 24
        private var budget = 8 * 1024 * 1024
        private var tasks = [ObjectIdentifier: Task<Void, Never>]()
        private var started = false
        private var finished = false
        private var failed = false
        private static let scheme = "aven-folio-page"

        init?(_ response: (Data, HTTPURLResponse)?, fetch: @escaping Fetch) {
            guard let (bytes, headers) = response, let url = headers.url, FolioLinkCache.allowed(url),
                (200..<300).contains(headers.statusCode), !bytes.isEmpty,
                ["text/html", "application/xhtml+xml"].contains(headers.mimeType ?? ""),
                var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { return nil }
            parts.scheme = Self.scheme
            parts.fragment = nil
            if parts.path.isEmpty { parts.path = "/" }
            guard let local = parts.url else { return nil }
            address = local
            base = url
            document = bytes
            encoding = headers.textEncodingName
            self.fetch = fetch
        }

        func render() async throws -> Data? {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let blockNetwork = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
            guard
                let rules = try await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "aven-folio-offline-v1", encodedContentRuleList: blockNetwork)
            else { return nil }
            try Task.checkCancellation()
            config.userContentController.add(rules)
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            config.mediaTypesRequiringUserActionForPlayback = .all
            config.setURLSchemeHandler(self, forURLScheme: Self.scheme)
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1152, height: 648), configuration: config)
            view.navigationDelegate = self
            defer {
                failed = true
                view.navigationDelegate = nil
                view.stopLoading()
                for task in tasks.values { task.cancel() }
                tasks.removeAll()
            }
            let deadline = ContinuousClock.now + .seconds(8)
            view.load(URLRequest(url: address))
            while !finished && !failed && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(40))
            }
            guard finished, !failed, view.url == address else { return nil }
            let options = WKSnapshotConfiguration()
            options.snapshotWidth = 1152
            let image = try await view.takeSnapshot(configuration: options)
            try Task.checkCancellation()
            guard !failed, view.url == address, Self.hasContent(image) else { return nil }
            return FolioLinkCache.snapshot(image)
        }

        // Script-only shells often paint a single flat color. Keep the text
        // card usable instead of filling the canvas with a blank rectangle.
        static func hasContent(_ image: NSImage) -> Bool {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                let context = CGContext(
                    data: nil, width: 128, height: 72, bitsPerComponent: 8, bytesPerRow: 512,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
            else { return false }
            context.interpolationQuality = .high
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 128, height: 72))
            for i in stride(from: 4, to: 512 * 72, by: 4) {
                for c in 0..<3 where abs(Int(pixels[i + c]) - Int(pixels[c])) > 8 { return true }
            }
            return false
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            let allow = !started && action.targetFrame?.isMainFrame == true && action.request.url == address
            decisionHandler(allow ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed = true }
        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
        ) {
            failed = true
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true }

        func resource(_ url: URL) -> URL? {
            guard url.scheme == Self.scheme, url.host == base.host, url.port == base.port,
                var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { return nil }
            parts.scheme = base.scheme
            guard let target = parts.url, FolioLinkCache.allowed(target) else { return nil }
            return target
        }

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard !failed, let url = task.request.url, let target = resource(url) else {
                task.didFailWithError(URLError(.unsupportedURL))
                return
            }
            if !started && url == address {
                started = true
                deliver(document, mime: "text/html", url: url, to: task)
                return
            }
            guard started, remaining > 0, budget > 0, target != base else {
                task.didFailWithError(URLError(.resourceUnavailable))
                return
            }
            remaining -= 1
            let id = ObjectIdentifier(task)
            tasks[id] = Task {
                defer { tasks[id] = nil }
                do {
                    while active >= 4 { try await Task.sleep(for: .milliseconds(40)) }
                    try Task.checkCancellation()
                    guard budget > 0 else { throw URLError(.dataLengthExceedsMaximum) }
                    active += 1
                    defer { active -= 1 }
                    let (bytes, headers) = try await fetch(target)
                    try Task.checkCancellation()
                    guard let final = headers.url, final.scheme == base.scheme, final.host == base.host,
                        final.port == base.port, FolioLinkCache.allowed(final),
                        (200..<300).contains(headers.statusCode),
                        let mime = headers.mimeType,
                        mime == "text/css" || mime.hasPrefix("image/") || mime.hasPrefix("font/"),
                        bytes.count <= budget
                    else { throw URLError(.badServerResponse) }
                    budget -= bytes.count
                    deliver(bytes, mime: mime, url: url, to: task)
                } catch {
                    if !Task.isCancelled { task.didFailWithError(error) }
                }
            }
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
            tasks.removeValue(forKey: ObjectIdentifier(task))?.cancel()
        }

        private func deliver(_ bytes: Data, mime: String, url: URL, to task: WKURLSchemeTask) {
            // Deny active content and all network schemes, including absolute
            // third-party resources. Relative assets resolve via this handler.
            let policy =
                "default-src 'none'; base-uri 'none'; form-action 'none'; "
                + "style-src 'unsafe-inline' aven-folio-page:; img-src data: aven-folio-page:; font-src data: aven-folio-page:"
            let type = mime == "text/html" ? mime + "; charset=" + (encoding ?? "utf-8") : mime
            let headers = ["Content-Type": type, "Content-Security-Policy": policy, "X-DNS-Prefetch-Control": "off"]
            guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)
            else { task.didFailWithError(URLError(.badServerResponse)); return }
            var body = bytes
            // Route absolute references to the same origin through this adapter too.
            if mime == "text/html" || mime == "text/css",
                let root = URL(string: "/", relativeTo: base)?.absoluteString,
                let text = String(data: bytes, encoding: .utf8), text.contains(root)
            {
                let pattern = #"([\"'(=])"# + NSRegularExpression.escapedPattern(for: root)
                body = Data(
                    text.replacingOccurrences(
                        of: pattern, with: "$1/", options: .regularExpression
                    ).utf8)
            }
            task.didReceive(response)
            task.didReceive(body)
            task.didFinish()
        }
    }
#endif
