#if AVEN_LORICA
    import AppKit
    import AvenBridge
    import AvenKit
    import CAvenLorica
    import EidosBridge
    import EidosHost
    import SwiftUI

    /// Only current document hosts, counters and confirmed settings cross the UI boundary.
    struct ProtectionSnapshot: Encodable {
        struct Site: Encodable {
            let host: String
            let allowAds: Bool
            let allowTrackers: Bool
            let blockedAds: UInt
            let blockedTrackers: UInt
            let blockedRequests: UInt?
            var canRepair = false
            var repair: Repair?
            var hiddenElements: Int?
            var destinations: [Destination] = []
        }

        struct Repair: Encodable, Equatable {
            let canReveal: Bool
            let canReload: Bool
            let revealed: Bool
            let adsPaused: Bool
            let originalHost: String?

            init?(_ state: [String: NSNumber]?, originalHost: String? = nil) {
                guard let state, let reveal = state["canReveal"], let reload = state["canReload"],
                    let visible = state["revealed"], let paused = state["adsPaused"]
                else { return nil }
                canReveal = reveal.boolValue
                canReload = reload.boolValue
                revealed = visible.boolValue
                adsPaused = paused.boolValue
                self.originalHost = originalHost
            }
        }

        struct Destination: Encodable {
            let host: String
            let ads: UInt64
            let trackers: UInt64
            let requests: UInt64
        }

        struct Packs: Encodable, Equatable {
            let germany: Bool
            let italy: Bool
            let china: Bool?
            let dutch: Bool?
            let portuguese: Bool?
            let spanish: Bool?
            let cookie: Bool
            let suggested: String?

            init?(_ data: [String: NSNumber], prefs: ContentBlockingPreferences) {
                guard data["supportsPacks"]?.boolValue == true else { return nil }
                germany = prefs.germany
                italy = prefs.italy
                china = data["china"] == nil ? nil : prefs.china
                dutch = data["dutch"] == nil ? nil : prefs.dutch
                portuguese = data["portuguese"] == nil ? nil : prefs.portuguese
                spanish = data["spanish"] == nil ? nil : prefs.spanish
                cookie = prefs.cookieBanners
                switch data["suggested"]?.intValue {
                case 1: suggested = "germany"
                case 8: suggested = "italy"
                case 16 where china != nil: suggested = "china"
                case 32 where dutch != nil: suggested = "dutch"
                case 64 where portuguese != nil: suggested = "portuguese"
                case 128 where spanish != nil: suggested = "spanish"
                default: suggested = nil
                }
            }
        }

        struct Lists: Encodable, Equatable {
            let summary: String
            let details: String
            let canUpdate: Bool

            init(_ data: [String: NSNumber], packs: Packs? = nil) {
                let revision = data["revision"]?.uint64Value ?? 0
                let checking = data["checking"]?.boolValue == true
                let ready = data["ready"]?.boolValue == true
                let automatic = data["automatic"]?.boolValue == true
                let failed = data["failed"]?.boolValue == true
                let active = revision == 0 ? "Packaged" : "Verified"
                var names = ["EasyList", "EasyPrivacy"]
                if revision != 0, let mask = data["extraLists"]?.uint64Value {
                    if mask & 1 != 0 { names.append("EasyList Germany") }
                    if mask & 2 != 0 { names.append("EasyList Cookie") }
                    if mask & 4 != 0 { names.append("Fanboy’s Annoyance") }
                }
                var lines = [
                    names.joined(separator: ", ") + " · " + active
                        + (revision == 0 ? "" : " · Revision \(revision)")
                ]
                var missing = false
                if let packs {
                    for (name, key, selected) in [
                        ("EasyList Germany", "germany", packs.germany),
                        ("EasyList Italy", "italy", packs.italy),
                        ("EasyList China", "china", packs.china == true),
                        ("EasyList Dutch", "dutch", packs.dutch == true),
                        ("EasyList Portuguese", "portuguese", packs.portuguese == true),
                        ("EasyList Spanish", "spanish", packs.spanish == true),
                        ("EasyList Cookie", "cookie", packs.cookie),
                    ] where selected {
                        let version = data[key]?.uint64Value ?? 0
                        if version > 0 {
                            names.append(name)
                            lines.append("\(name) · Revision \(version)")
                        } else {
                            missing = true
                            lines.append("\(name) · Awaiting download")
                        }
                    }
                }
                let state = failed ? "Check failed" : missing ? "Download pending" : active
                summary = checking ? "Updating lists…" : "\(names.count) lists · \(state)"
                canUpdate = ready && !checking
                if !checking && failed {
                    lines.append("Check failed. The current rules remain active.")
                }
                lines.append("")
                if let date = Self.date(data["lastSuccess"]) { lines.append("Last checked \(date)") }
                if !ready {
                    lines.append("Update service unavailable.")
                } else if !automatic {
                    lines.append("Automatic downloads are off in General.")
                    if missing && !checking { lines.append("Choose Update now to download selected lists.") }
                } else if let date = Self.date(data["nextAttempt"]) {
                    lines.append("Next check \(date)")
                }
                lines.append("Powered by Brave’s adblock-rust.")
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
        var packs: Packs?
        var permissions: Permissions?
        var advanced: Advanced?

        struct Advanced: Encodable, Equatable {
            let dnsAliases: Bool
            let dnsForced: Bool
            let reduceWebgl: Bool
            let webglActive: Bool
            let webglForced: Bool

            init?(_ status: [String: NSNumber], defaults: UserDefaults = .standard) {
                guard let dns = status["dnsAliases"], let dnsLock = status["dnsForced"],
                    let active = status["webGLActive"], let graphicsLock = status["webGLForced"]
                else { return nil }
                dnsAliases = dns.boolValue
                dnsForced = dnsLock.boolValue || defaults.objectIsForced(forKey: "AvenDNSAliases")
                webglActive = active.boolValue
                webglForced = graphicsLock.boolValue || defaults.objectIsForced(forKey: "AvenReduceWebGL")
                reduceWebgl = graphicsLock.boolValue || defaults.bool(forKey: "AvenReduceWebGL")
            }
        }

        struct Permissions: Encodable, Equatable {
            let thirdPartyCookies: Bool?
            let siteCookies: Bool?
            let scripts: Bool?
            let upgrade: Bool?
            let forget: Bool?
            let domain: String?
            let custom: Bool
            let failed: Bool

            init(_ values: [String: Any]) {
                thirdPartyCookies = values["thirdPartyCookies"] as? Bool
                siteCookies = values["siteCookies"] as? Bool
                scripts = values["scripts"] as? Bool
                upgrade = values["upgrade"] as? Bool
                forget = values["forget"] as? Bool
                domain = values["domain"] as? String
                custom = values["custom"] as? Bool ?? false
                failed = values["failed"] as? Bool ?? false
            }
        }
    }

    struct LoricaControls: View {
        struct Document {
            let page: AVPage
            let host: String
            let token: String
            let dismiss: () -> Void
            let back: () -> Void
        }

        private struct Intent: Decodable {
            enum Operation: String, Decodable {
                case ads, trackers, hiding, standard, update, exceptions, dnsAliases, reduceWebgl
                case thirdPartyCookies, siteCookies, scripts, upgrade, forget, inherit
                case germany, italy, china, dutch, portuguese, spanish, cookie
                case back, protect, allowAds, allowTrackers, reset, reload, privacy, reveal, reloadOnce, inspect,
                    openOriginal
            }
            let op: Operation
            let value: Bool?
        }

        @ObservedObject var store: AvenStore
        var document: Document?
        var browserID: UUID?
        var profileID: UUID?
        @State private var permissions: ProtectionSnapshot.Permissions?
        var openExceptions: () -> Void = {}
        @State private var packs: ProtectionSnapshot.Packs?
        @State private var advanced: ProtectionSnapshot.Advanced?
        @State private var status: ProtectionSnapshot.Lists?
        @State private var error: String?
        @State private var repair: ProtectionSnapshot.Repair?
        @State private var hidden: Int?
        @State private var inspection: UUID?

        @State private var height: CGFloat = 120

        var body: some View {
            GeometryReader { area in
                LoricaSurface(snapshot: snapshot, receive: handle, back: goBack) { size in
                    guard size.height.isFinite, size.height > 0 else { return }
                    height = ceil(size.height)
                }
                .frame(width: area.size.width, height: area.size.height)
            }
            .frame(height: height)
            .onDisappear { inspection = nil }
            .task {
                if document == nil, let profileID, Self.permissionProfile(store, browserID: browserID) == profileID,
                    store.engine?.profilePermissions != nil, permissionState == nil
                {
                    // A profile without open tabs may not yet have a Chromium context.
                    store.refreshProfileSettings(profileID)
                }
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
                var details = ProtectionSnapshot.Site(
                    host: target.host, allowAds: rule.allowAds, allowTrackers: rule.allowTrackers,
                    blockedAds: target.page.blockedAds, blockedTrackers: target.page.blockedTrackers,
                    blockedRequests: target.page.blockedRequests)
                details.canRepair = repair != nil
                details.repair = repair
                if inspection != nil {
                    details.hiddenElements = hidden
                    details.destinations = (target.page.blockedDestinations ?? [:]).compactMap { host, row in
                        guard row.count == 3 else { return nil }
                        return ProtectionSnapshot.Destination(
                            host: host, ads: row[0].uint64Value, trackers: row[1].uint64Value,
                            requests: row[2].uint64Value)
                    }.sorted {
                        $0.requests == $1.requests ? $0.host < $1.host : $0.requests > $1.requests
                    }
                }
                return details
            }
            let canHide = store.engine?.setAutomaticHiding != nil
            return ProtectionSnapshot(
                ads: prefs.blockAds, trackers: prefs.blockTrackers,
                hiding: canHide ? prefs.hideElements : nil, exceptionCount: site == nil ? prefs.exceptions.count : 0,
                site: site, lists: status, error: error, packs: packs, permissions: permissions, advanced: advanced)
        }

        static func permissionProfile(_ owner: AvenStore, browserID: UUID?) -> UUID? {
            guard let browserID, let source = owner.browserSettingsSource(browserID), !source.isPrivate,
                source.isProfileAccessible(source.selectedProfileID)
            else { return nil }
            return source.selectedProfileID
        }

        private var permissionState: ProtectionSnapshot.Permissions? {
            guard !store.isPrivate else { return nil }
            if let target = document {
                guard current(target), let values = target.page.sitePermissions?(document: target.token)
                else { return nil }
                return .init(values)
            }
            guard let profileID, Self.permissionProfile(store, browserID: browserID) == profileID,
                let values = store.engine?.profilePermissions?(profileID.uuidString)
            else { return nil }
            return .init(values)
        }

        private func changePermission(_ intent: Intent) {
            defer { refresh() }
            guard let permissions, permissions == permissionState,
                intent.op == .inherit || intent.value != nil
            else {
                error = "Site permissions changed. Try again."
                return
            }
            let value = intent.value ?? false
            let saved: Bool?
            if let target = document {
                saved = target.page.setSitePermission?(intent.op.rawValue, value: value, document: target.token)
            } else if let profileID {
                saved = store.engine?.setProfilePermission?(
                    intent.op.rawValue, value: value, profile: profileID.uuidString)
            } else {
                return
            }
            if saved != true { error = "Could not save site permissions." }
        }

        private func refresh() {
            let values = permissionState
            if values != permissions { permissions = values }
            let data = store.engine?.filterListStatus
            let protection = data.flatMap { ProtectionSnapshot.Advanced($0) }
            if protection != advanced { advanced = protection }
            let selection = data.flatMap { ProtectionSnapshot.Packs($0, prefs: store.preferences.contentBlocking) }
            if packs != selection { packs = selection }
            let next = data.map { ProtectionSnapshot.Lists($0, packs: selection) }
            if next != status { status = next }
            guard let target = document, current(target) else { return }
            let available = ProtectionSnapshot.Repair(
                target.page.siteRepairState, originalHost: target.page.originalLinkHost ?? nil)
            if repair != available { repair = available }
            guard let session = inspection else { return }
            target.page.countHiddenElements?(document: target.token) { count in
                guard session == inspection, current(target) else { return }
                hidden = count >= 0 ? count : nil
            }
        }

        private func current(_ target: Document) -> Bool {
            !store.isPrivate && store.protectionPage === target.page && target.page.profileDocument == target.token
                && store.pageActionPresentation.blockingHost == target.host
                && SiteBlockingException.normalizedHost(target.page.committedURL?.absoluteString ?? "") == target.host
        }

        private func goBack() {
            guard let target = document, current(target) else { return }
            target.back()
        }

        private func handle(_ data: Data) {
            guard let intent = try? JSONDecoder().decode(Intent.self, from: data), !store.isPrivate else { return }
            error = nil
            switch intent.op {
            case .dnsAliases, .reduceWebgl:
                guard document.map(current) ?? true, let value = intent.value,
                    let data = store.engine?.filterListStatus, let settings = ProtectionSnapshot.Advanced(data),
                    settings == advanced, intent.op == .dnsAliases ? !settings.dnsForced : !settings.webglForced
                else { refresh(); return }
                UserDefaults.standard.set(
                    value, forKey: intent.op == .dnsAliases ? "AvenDNSAliases" : "AvenReduceWebGL")
                refresh()
                return
            case .thirdPartyCookies, .siteCookies, .scripts, .upgrade, .forget, .inherit:
                changePermission(intent)
                return
            default: break
            }
            if let target = document {
                guard current(target) else { return }
                switch intent.op {
                case .back: target.back()
                case .inspect:
                    hidden = nil
                    inspection = intent.value == true ? UUID() : nil
                    refresh()
                case .reveal:
                    guard let show = intent.value else { return }
                    if target.page.revealAutomaticElements?(show, document: target.token) != true {
                        error = "Could not change element hiding."
                    }
                    refresh()
                case .openOriginal:
                    if target.page.openOriginalLink?(document: target.token) == true {
                        target.dismiss()
                    } else {
                        error = "The original link is no longer available."
                        refresh()
                    }
                case .reloadOnce:
                    if target.page.reloadAllowingAdsOnce?(document: target.token) == true {
                        target.dismiss()
                    } else {
                        error = "This page can’t be reloaded with a temporary exception."
                        refresh()
                    }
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
                        if intent.op == .allowAds && ($0.blockAds || $0.cookieBanners) { rule.allowAds = value }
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
                case .germany, .italy, .china, .dutch, .portuguese, .spanish, .cookie:
                    guard let value = intent.value, store.engine?.applyProtection != nil,
                        let data = store.engine?.filterListStatus, data["supportsPacks"]?.boolValue == true,
                        data[intent.op.rawValue] != nil
                    else { return }
                    change {
                        switch intent.op {
                        case .germany: $0.germany = value
                        case .italy: $0.italy = value
                        case .china: $0.china = value
                        case .dutch: $0.dutch = value
                        case .portuguese: $0.portuguese = value
                        case .spanish: $0.spanish = value
                        case .cookie: $0.cookieBanners = value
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
            defer { refresh() }
            if !store.changeBlocking(edit) { error = "Could not save site protection settings." }
        }
    }

    struct LoricaSurface: NSViewRepresentable {
        let snapshot: ProtectionSnapshot
        let receive: (Data) -> Void
        let back: () -> Void

        let resize: (CGSize) -> Void

        func makeNSView(context: Context) -> Container { Container(page: snapshot.site != nil) }
        func updateNSView(_ view: Container, context: Context) {
            view.onBack = back
            view.host?.onPreferredSizeChanged = resize
            view.host?.onIntent = receive
            view.apply(snapshot)
        }

        static func dismantleNSView(_ view: Container, coordinator: ()) {
            view.close()
        }

        final class Container: NSView {
            private(set) var host: EidosHost?
            private var previous: Data?
            private let page: Bool
            var onBack: (() -> Void)?

            init(page: Bool) {
                self.page = page
                super.init(frame: .zero)
                guard let app = page ? aven_lorica_page() : aven_lorica_privacy() else {
                    unavailable()
                    return
                }
                let host = EidosHost(application: app, registry: EidosNativeRegistry())
                self.host = host
                addSubview(host.root)

                host.lifecycle(UInt32(EIDOS_LAUNCH))
            }

            required init?(coder: NSCoder) { nil }
            private var measuredWidth: CGFloat = 0
            override func layout() {
                super.layout()
                subviews.first?.frame = bounds
                // Measure only the final host width. SwiftUI can probe narrow
                // widths while negotiating a scroll view or a settings group.
                if bounds.width != measuredWidth, bounds.width > 0 {
                    measuredWidth = bounds.width
                    _ = host?.sizeThatFits(width: measuredWidth)
                }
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
                onBack = nil
                closeHost()
            }

            private func closeHost() {
                host?.onIntent = nil
                host?.onPreferredSizeChanged = nil
                host?.close()
                host = nil
            }

            @objc private func returnToOverview() { onBack?() }

            private func unavailable() {
                closeHost()
                subviews.forEach { $0.removeFromSuperview() }
                let message = NSTextField(labelWithString: "Site protection unavailable.")
                if page {
                    let back = NSButton(title: "Back", target: self, action: #selector(returnToOverview))
                    let row = NSStackView(views: [back, message])
                    row.orientation = .horizontal
                    row.alignment = .centerY
                    addSubview(row)
                } else {
                    addSubview(message)
                }
                invalidateIntrinsicContentSize()
            }
        }
    }
#endif
