#if AVEN_LORICA
    import AppKit
    import AvenBridge
    import AvenKit
    import CAvenLorica
    import EidosBridge
    import EidosHost
    import SwiftUI

    /// Only the current host, counters and confirmed settings cross the UI boundary.
    struct ProtectionSnapshot: Encodable {
        struct Site: Encodable {
            let host: String
            let allowAds: Bool
            let allowTrackers: Bool
            let blockedAds: UInt
            let blockedTrackers: UInt
            let blockedRequests: UInt?
            let canRepair = false
        }

        struct Lists: Encodable, Equatable {
            let summary: String
            let details: String
            let canUpdate: Bool

            init(_ data: [String: NSNumber]) {
                let revision = data["revision"]?.uint64Value ?? 0
                let checking = data["checking"]?.boolValue == true
                let ready = data["ready"]?.boolValue == true
                let automatic = data["automatic"]?.boolValue == true
                let failed = data["failed"]?.boolValue == true
                let active = revision == 0 ? "Packaged" : "Verified"
                let state = checking ? "Checking…" : failed ? "Check failed" : active
                var names = ["EasyList", "EasyPrivacy"]
                if revision != 0, let mask = data["extraLists"]?.uint64Value {
                    if mask & 1 != 0 { names.append("EasyList Germany") }
                    if mask & 2 != 0 { names.append("EasyList Cookie") }
                    if mask & 4 != 0 { names.append("Fanboy’s Annoyance") }
                }
                summary = "\(names.count) lists · \(state)"
                canUpdate = ready && !checking
                var lines = [
                    names.joined(separator: ", ") + " · \(active) rules"
                        + (revision == 0 ? "" : " · Revision \(revision)")
                ]
                if checking {
                    lines.append("Checking for updates…")
                } else if failed {
                    lines.append("Check failed. The current rules remain active.")
                }
                if let date = Self.date(data["lastSuccess"]) { lines.append("Last checked \(date)") }
                if !ready {
                    lines.append("Update service unavailable.")
                } else if !automatic {
                    lines.append("Automatic downloads are off in General.")
                } else if let date = Self.date(data["nextAttempt"]) {
                    lines.append("Next check \(date)")
                }
                lines.append("Powered by Brave’s open-source adblock-rust engine.")
                details = lines.joined(separator: "\n")
            }

            private static func date(_ seconds: NSNumber?) -> String? {
                guard let time = seconds?.doubleValue, time > 0 else { return nil }
                return Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .shortened)
            }
        }

        let ads: Bool
        let trackers: Bool
        let hiding: Bool?
        let exceptionCount: Int
        let site: Site?
        let lists: Lists?
        let error: String?
    }

    struct LoricaControls: View {
        struct Document {
            let page: AVPage
            let host: String
            let token: String
            let dismiss: () -> Void
        }

        private struct Intent: Decodable {
            enum Operation: String, Decodable {
                case ads, trackers, hiding, standard, update, exceptions
                case protect, allowAds, allowTrackers, reset, reload, privacy
            }
            let op: Operation
            let value: Bool?
        }

        @ObservedObject var store: AvenStore
        var document: Document?
        var openExceptions: () -> Void = {}
        @State private var status: ProtectionSnapshot.Lists?
        @State private var error: String?

        var body: some View {
            LoricaSurface(snapshot: snapshot, receive: handle)
                .task {
                    // Reading status never starts a worker. Sleep only while mounted.
                    while !Task.isCancelled {
                        refresh()
                        do { try await Task.sleep(for: .seconds(2)) } catch { break }
                    }
                }
        }

        private var snapshot: ProtectionSnapshot {
            let prefs = store.preferences.contentBlocking
            let site = document.map { target in
                let rule = prefs.exception(for: target.host)
                let _ = store.selectedPageLoad?.blockedAds
                let _ = store.selectedPageLoad?.blockedTrackers
                return ProtectionSnapshot.Site(
                    host: target.host, allowAds: rule.allowAds, allowTrackers: rule.allowTrackers,
                    blockedAds: target.page.blockedAds, blockedTrackers: target.page.blockedTrackers,
                    blockedRequests: target.page.blockedRequests)
            }
            let canHide = store.engine?.setAutomaticHiding != nil
            return ProtectionSnapshot(
                ads: prefs.blockAds, trackers: prefs.blockTrackers,
                hiding: canHide ? prefs.hideElements : nil, exceptionCount: site == nil ? prefs.exceptions.count : 0,
                site: site, lists: status, error: error)
        }

        private func refresh() {
            let next = store.engine?.filterListStatus.map(ProtectionSnapshot.Lists.init)
            if next != status { status = next }
        }

        private func handle(_ data: Data) {
            guard let intent = try? JSONDecoder().decode(Intent.self, from: data), !store.isPrivate else { return }
            error = nil
            if let target = document {
                guard store.protectionPage === target.page, target.page.profileDocument == target.token,
                    store.pageActionPresentation.blockingHost == target.host,
                    SiteBlockingException.normalizedHost(target.page.committedURL?.absoluteString ?? "") == target.host
                else { return }
                switch intent.op {
                case .privacy:
                    target.dismiss()
                    store.privacySettingsRequested = true
                    store.performCommand(.settings)
                case .reload:
                    target.page.reload()
                    target.dismiss()
                case .reset:
                    change { $0.removeException(target.host) }
                case .protect:
                    guard let value = intent.value else { return }
                    change { $0.setProtection(value, for: target.host) }
                case .allowAds, .allowTrackers:
                    guard let value = intent.value else { return }
                    change {
                        var rule = $0.exception(for: target.host)
                        if intent.op == .allowAds && $0.blockAds { rule.allowAds = value }
                        if intent.op == .allowTrackers && $0.blockTrackers { rule.allowTrackers = value }
                        $0.replaceException(rule)
                    }
                default: break
                }
            } else {
                switch intent.op {
                case .ads, .trackers, .hiding:
                    guard let value = intent.value else { return }
                    change {
                        switch intent.op {
                        case .ads: $0.blockAds = value
                        case .trackers: $0.blockTrackers = value
                        case .hiding: $0.hideElements = value
                        default: break
                        }
                    }
                case .standard: change { $0.useStandardProtection() }
                case .exceptions: openExceptions()
                case .update:
                    if store.engine?.checkFilterLists?() != true,
                        store.engine?.filterListStatus?["checking"]?.boolValue != true
                    {
                        error = "Could not start the update check."
                    }
                    refresh()
                default: break
                }
            }
        }

        private func change(_ edit: (inout ContentBlockingPreferences) -> Void) {
            if !store.changeBlocking(edit) { error = "Could not save site protection settings." }
        }
    }

    struct LoricaSurface: NSViewRepresentable {
        let snapshot: ProtectionSnapshot
        let receive: (Data) -> Void

        func makeNSView(context: Context) -> Container { Container(page: snapshot.site != nil) }
        func updateNSView(_ view: Container, context: Context) {
            view.host?.onIntent = receive
            view.apply(snapshot)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Container, context: Context) -> CGSize? {
            guard let width = proposal.width, width > 0, Float(width).isFinite else { return nil }
            return nsView.host?.sizeThatFits(width: width)
        }

        static func dismantleNSView(_ view: Container, coordinator: ()) {
            view.close()
        }

        final class Container: NSView {
            private(set) var host: EidosHost?
            private var previous: Data?

            init(page: Bool) {
                super.init(frame: .zero)
                guard let app = page ? aven_lorica_page() : aven_lorica_privacy() else {
                    unavailable()
                    return
                }
                let host = EidosHost(application: app, registry: EidosNativeRegistry())
                self.host = host
                addSubview(host.root)
                host.onPreferredSizeChanged = { [weak self] _ in self?.invalidateIntrinsicContentSize() }
                host.lifecycle(UInt32(EIDOS_LAUNCH))
            }

            required init?(coder: NSCoder) { nil }
            override var intrinsicContentSize: NSSize { subviews.first?.intrinsicContentSize ?? .zero }
            override func layout() {
                super.layout()
                subviews.first?.frame = bounds
            }

            func apply(_ snapshot: ProtectionSnapshot) {
                guard let host else { return }
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                guard let data = try? encoder.encode(snapshot) else { return unavailable() }
                guard previous != data else { return }
                guard host.updateSnapshot(data) else { return unavailable() }
                previous = data
            }

            func close() {
                host?.onIntent = nil
                host?.onPreferredSizeChanged = nil
                host?.close()
                host = nil
            }

            private func unavailable() {
                close()
                subviews.forEach { $0.removeFromSuperview() }
                addSubview(NSTextField(labelWithString: "Site protection unavailable."))
                invalidateIntrinsicContentSize()
            }
        }
    }
#endif
