#if AVEN_FOLIO
    import AVKit
    import CAvenFolio
    import WebKit
    import LinkPresentation

    extension FolioSession {
        func playerFrame(_ id: UInt32) -> (rect: CGRect, zoom: CGFloat)? {
            var v = [Double](repeating: 0, count: 5)
            guard aven_folio_media_frame(handle, id, &v) else { return nil }
            return (CGRect(x: v[0], y: v[1], width: v[2], height: v[3]), CGFloat(v[4]))
        }
    }

    @MainActor final class FolioInlinePlayers {
        private(set) var views: [UInt32: FolioInlinePlayer] = [:]
        let controls = FolioPlayerControls()

        func owner(of hit: NSView) -> FolioInlinePlayer? {
            views.values.first { hit === $0 || hit.isDescendant(of: $0) }
        }

        func clear() {
            for player in views.values { player.stop() }
            views.removeAll()
            controls.clear()
        }

        func sync(in canvas: FolioMetalView, load: Bool = true) {
            let session = canvas.session
            var visible = Set<UInt32>()
            for (key, item) in session.status.media {
                guard let id = UInt32(key), session.wantsPlayer(id, item: item),
                    let placement = session.playerFrame(id)
                else { continue }
                let angle = aven_folio_media_angle(session.handle, id)
                let rect = placement.rect
                let rotation = CGAffineTransform(translationX: rect.midX, y: rect.midY)
                    .rotated(by: angle).translatedBy(x: -rect.midX, y: -rect.midY)
                guard rect.applying(rotation).intersects(canvas.bounds) else { continue }
                visible.insert(id)
                if !item.samePlayer(as: views[id]?.item) {
                    views[id]?.stop()
                    let view = FolioInlinePlayer(item: item, id: id, session: session)
                    views[id] = view
                    if let editor = canvas.inlineEditor {
                        canvas.addSubview(view, positioned: .below, relativeTo: editor.container)
                    } else {
                        canvas.addSubview(view)
                    }
                    view.position(placement.rect, zoom: placement.zoom, angle: angle)
                    if load { view.scheduleStart() }
                } else {
                    views[id]?.position(placement.rect, zoom: placement.zoom, angle: angle)
                }
            }
            for id in views.keys where !visible.contains(id) {
                views.removeValue(forKey: id)?.stop()
            }
            if !views.isEmpty && (session.status.multiple > 1 || session.status.selection.flatMap({ views[$0] }) != nil)
            {
                controls.sync(in: canvas)
            } else {
                controls.clear()
            }
        }
    }

    @MainActor final class FolioInlinePlayer: NSView, WKNavigationDelegate {
        let item: FolioMedia
        let id: UInt32
        private static let cornerRadius: CGFloat = 14
        private weak var session: FolioSession?
        private let webLayout: CGSize?
        private let artwork = NSImageView()
        private var metadata: LPMetadataProvider?
        private let title = NSTextField(labelWithString: "")
        private let close = NSButton()
        private let external = NSButton()
        private let status = NSTextField(labelWithString: "")
        private let retry = NSButton()
        private var web: WKWebView?
        private var local: AVPlayerView?
        private var pending: Task<Void, Never>?
        private var observation: NSKeyValueObservation?
        private var content = CGRect.zero
        private var zoom: CGFloat = 1

        override var isFlipped: Bool { true }

        init(item: FolioMedia, id: UInt32, session: FolioSession) {
            self.item = item
            self.id = id
            self.session = session
            // Use the provider's preferred viewport as the reference for uniform scaling.
            webLayout =
                item.kind.local
                ? nil
                : FolioMedia.link(item.source).map {
                    CGSize(width: $0.width, height: $0.height)
                }
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
            appearance = NSAppearance(named: .darkAqua)
            setAccessibilityRole(.group)
            setAccessibilityLabel(item.displayName)
            let defaultTitle = !item.kind.local && item.displayName == FolioMedia.link(item.source)?.displayName
            title.stringValue = defaultTitle ? item.kind.title : item.displayName
            title.toolTip = "Drag to move · " + item.displayName
            setAccessibilityHelp(
                "Click the title bar to select. Drag it to move or Option-drag to duplicate. "
                    + "Drag a square to resize or just outside a corner to rotate.")
            title.font = .systemFont(ofSize: 12, weight: .medium)
            title.lineBreakMode = .byTruncatingMiddle
            title.textColor = .white
            addSubview(title)
            artwork.wantsLayer = true
            artwork.layer?.cornerRadius = 4
            artwork.layer?.masksToBounds = true
            artwork.imageScaling = .scaleProportionallyUpOrDown
            artwork.isHidden = true
            addSubview(artwork)
            button(close, "xmark", "Hide player", #selector(hidePlayer))
            if !item.kind.local, item.playerURL != nil {
                button(external, "arrow.up.right.square", "Open in " + item.kind.title, #selector(openOriginal))
            }
            status.stringValue = "Loading " + item.kind.title + "…"
            status.alignment = .center
            status.textColor = .white
            status.lineBreakMode = .byTruncatingTail
            addSubview(status)
            retry.title = "Try again"
            retry.target = self
            retry.action = #selector(start)
            retry.bezelStyle = .rounded
            retry.isHidden = true
            addSubview(retry)
        }

        required init?(coder: NSCoder) { nil }

        private func button(_ control: NSButton, _ symbol: String, _ label: String, _ selector: Selector) {
            control.title = ""
            control.isBordered = false
            control.image = AvenIcon.image(symbol, size: 15)
            control.toolTip = label
            control.setAccessibilityLabel(label)
            control.target = self
            control.action = selector
            addSubview(control)
        }

        func isHandle(_ hit: NSView) -> Bool {
            hit === title || hit === self || hit === status || hit === artwork
        }

        @objc func hidePlayer() { session?.hidePlayer(id) }
        @objc private func openOriginal() {
            guard item.playerURL != nil, let url = URL(string: item.source) else { return }
            NSWorkspace.shared.open(url)
        }

        private var lastPlacement: CGRect?
        private var lastAngle: CGFloat = 0

        func position(_ rect: CGRect, zoom: CGFloat, angle: CGFloat = 0) {
            guard lastPlacement != rect || self.zoom != zoom || angle != lastAngle else { return }
            lastPlacement = rect
            // AppKit computes the pivot using the current bounds. Remove the
            // player layout scale before rotating, then restore it below.
            if lastAngle != 0 { frameRotation = 0 }
            frame = rect
            if angle != 0 {
                bounds = CGRect(origin: .zero, size: rect.size)
                frameCenterRotation = angle * 180 / .pi
            }
            lastAngle = angle
            self.zoom = zoom
            // Scale the whole player uniformly. A side drag gives the embed more
            // layout room on that axis, while camera zoom leaves its viewport alone.
            let layoutScale = item.kind.local ? max(1, zoom) : 1
            let minimum = webLayout ?? CGSize(width: 176, height: 90)
            let fit = min(rect.width / minimum.width, rect.height / minimum.height)
            let factor = webLayout == nil ? min(fit, min(zoom, 1)) : fit
            guard factor > 0 else { return }
            // Quantize subpixel noise from camera transforms to avoid spurious web layouts.
            let size = CGSize(
                width: (rect.width / factor * 1024).rounded() / 1024,
                height: (rect.height / factor * 1024).rounded() / 1024)
            bounds = CGRect(origin: .zero, size: size)
            layer?.cornerRadius = min(Self.cornerRadius * layoutScale, 18)
            let bar = item.kind == .apple ? min(52, 48 * layoutScale) : min(36, 32 * layoutScale)
            let width = bounds.width
            close.frame = CGRect(x: width - 32, y: 0, width: 30, height: bar)
            external.frame = close.frame.offsetBy(dx: -30, dy: 0)
            layoutTitle()
            content = CGRect(x: 0, y: bar, width: width, height: max(1, bounds.height - bar))
            local?.frame = content
            if let web, web.frame != content { web.frame = content }
            layoutStatus()
        }

        private func layoutTitle() {
            let bar = close.frame.height
            artwork.frame = CGRect(x: 9, y: 6, width: bar - 12, height: bar - 12)
            let x: CGFloat = artwork.isHidden ? 12 : bar + 6
            title.frame = CGRect(
                x: x, y: (bar - 16) / 2, width: max(0, bounds.width - x - (item.kind.local ? 34 : 64)), height: 16)
        }

        // Keep a real song label available even when the Apple embed only
        // presents a placeholder. Nothing from Link Presentation is persisted.
        private func loadAppleTitle() {
            guard let url = URL(string: item.source) else { return }
            let provider = LPMetadataProvider()
            metadata = provider
            let token = ObjectIdentifier(provider)
            provider.startFetchingMetadata(for: url) { [weak self] result, _ in
                guard let result else { return }
                let name = result.title
                let image = result.imageProvider
                Task { @MainActor in
                    guard let self, self.metadata.map(ObjectIdentifier.init) == token else { return }
                    if let name, !name.isEmpty, self.item.name == FolioMedia.link(self.item.source)?.name {
                        self.title.stringValue = name
                        self.title.toolTip = name
                        self.setAccessibilityLabel(name)
                    }
                    image?.loadObject(ofClass: NSImage.self) { [weak self] value, _ in
                        guard let art = value as? NSImage else { return }
                        Task { @MainActor in
                            guard let self, self.metadata.map(ObjectIdentifier.init) == token else { return }
                            self.artwork.image = art
                            self.artwork.isHidden = false
                            self.layoutTitle()
                        }
                    }
                }
            }
        }

        private func configureWeb(_ web: WKWebView) {
            web.allowsMagnification = false
            // Fit older short cards once at creation, independently of camera zoom.
            let height: CGFloat =
                switch item.kind {
                case .music, .youtube: 200
                case .spotify: 152
                default: 175
                }
            let pageScale = max(0.25, min(1, content.height / height, content.width / 280))
            if pageScale < 1 { web.pageZoom = pageScale }
            if item.kind == .spotify {
                // Clip WebKit's opaque gutter to the card so the dark title strip
                // continues behind the player's rounded corners at any page zoom.
                web.wantsLayer = true
                web.layer?.masksToBounds = true
                web.layer?.cornerRadius = Self.cornerRadius * pageScale
            }
        }

        private func layoutStatus() {
            status.frame = CGRect(
                x: 6, y: content.midY - (retry.isHidden ? 9 : 24),
                width: max(0, bounds.width - 12), height: 18)
            retry.frame = CGRect(x: content.midX - 50, y: content.midY, width: 100, height: 28)
        }

        func scheduleStart() {
            if item.kind.local { start(); return }
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                self?.start()
            }
        }

        @objc func start() {
            releaseMedia()
            status.stringValue = "Loading " + item.kind.title + "…"
            status.isHidden = false
            retry.isHidden = true
            layoutStatus()
            if item.kind.local {
                guard let file = item.file(in: session?.mediaDirectory) else { failed(); return }
                let view = AVPlayerView(frame: content)
                view.controlsStyle = item.kind == .audio ? .inline : .floating
                let player = AVPlayer(url: file)
                view.player = player
                local = view
                addSubview(view)
                status.isHidden = true
                observation = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                    guard item.status == .failed else { return }
                    Task { @MainActor [weak self] in
                        if self?.local?.player?.currentItem === item { self?.failed() }
                    }
                }
                if window != nil { player.play() }
                return
            }
            guard let url = item.playerURL else { failed(); return }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
            config.mediaTypesRequiringUserActionForPlayback = .all
            let view = WKWebView(frame: content, configuration: config)
            web = view
            view.alphaValue = 0
            view.navigationDelegate = self
            addSubview(view)
            configureWeb(view)
            if item.kind == .apple { loadAppleTitle() }
            var request = URLRequest(url: url)
            if url.host == "www.youtube.com", let bundle = Bundle.main.bundleIdentifier {
                request.setValue("https://" + bundle.lowercased(), forHTTPHeaderField: "Referer")
            }
            view.load(request)
        }

        private func failed() {
            releaseMedia()
            status.stringValue = "Preview unavailable"
            status.isHidden = false
            retry.isHidden = false
            layoutStatus()
        }

        private func releaseMedia() {
            metadata?.cancel()
            metadata = nil
            observation = nil
            local?.player?.pause()
            local?.player = nil
            local?.removeFromSuperview()
            local = nil
            web?.navigationDelegate = nil
            web?.pauseAllMediaPlayback()
            web?.stopLoading()
            web?.removeFromSuperview()
            web = nil
        }

        func stop() {
            pending?.cancel()
            pending = nil
            if item.kind.local, let session, session.localPlayerID == id {
                // The canvas may be updating its view hierarchy. Publish after this pass.
                Task { @MainActor [weak session, id] in
                    if session?.localPlayerID == id { session?.localPlayerID = nil }
                }
            }
            releaseMedia()
            removeFromSuperview()
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            let url = action.request.url
            let embedded = action.targetFrame?.isMainFrame == false
            let allowed = url?.scheme == "https" && (embedded || url?.host == item.playerURL?.host)
            decisionHandler(allowed ? .allow : .cancel)
            if !allowed, webView === web, !status.isHidden, action.targetFrame?.isMainFrame == true {
                failed()
            }
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
        ) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                decisionHandler(.cancel)
                if webView === web { failed() }
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard webView === web else { return }
            webView.alphaValue = 1
            status.isHidden = true
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if webView === web && (error as NSError).code != NSURLErrorCancelled { failed() }
        }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
        ) {
            self.webView(webView, didFail: navigation, withError: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if webView === web { failed() }
        }
    }
#endif
