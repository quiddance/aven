import AvenCore
import Foundation

/// Hosts retain engine admission and persistence. Exact host names require explicit admission on every read.
final class DesktopProtectionPresentation {
    typealias Navigation = DesktopSettingsNavigation

    struct MacSnapshot {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let preferences: BrowserPreferences
    }

    /// Host-sanitized summary only. Supply the Mac store identity or the Windows
    /// owner's primary window ID, and rotate revision on reporter changes.
    struct Diagnostics {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let style: Navigation.Host
        let enabled, paused, retry: Bool
        let warning: String?
    }

    enum Availability {
        /// Only for the Aven Armour pane built without AVEN_LORICA.
        case macFallback(MacSnapshot, enabled: Bool)
        case windows(enabled: Bool)
        case lorica
    }

    enum Effect: Equatable {
        case ads(Bool)
        case trackers(Bool)
        case diagnostics(Bool)
        case retryDiagnostics
        /// Apply with ContentBlockingPreferences.replaceException, including removal of the last allowance.
        case exception(SiteBlockingException)
        /// Add only if the host is still absent. Never overwrite an existing allowance.
        case addException(SiteBlockingException)
        case duplicateException
    }

    enum SiteValidation: Equatable {
        case invalid
        case limit
        case ready(UInt64)
    }

    private struct Summary: Encodable, Equatable {
        let enabled, paused, retry: Bool
        let warning: String?
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let ads, trackers, enabled: Bool
        let diagnostics: Summary?
        let exceptions: [SiteBlockingException]?

        private func exceptionEffect(_ bytes: Data) -> Effect? {
            let parts = bytes.split(separator: 124, omittingEmptySubsequences: false)
            guard let exceptions, parts.count >= 2,
                let index = Int(String(decoding: parts[1], as: UTF8.self)), exceptions.indices.contains(index),
                parts[1].elementsEqual(String(index).utf8)
            else { return nil }
            var rule = exceptions[index]
            if bytes.elementsEqual("siteAds|\(index)|\(rule.allowAds ? 0 : 1)".utf8) {
                rule.allowAds.toggle()
            } else if bytes.elementsEqual("siteTrackers|\(index)|\(rule.allowTrackers ? 0 : 1)".utf8) {
                rule.allowTrackers.toggle()
            } else if bytes.elementsEqual("siteRemove|\(index)".utf8) {
                rule = SiteBlockingException(host: rule.host)
            } else {
                return nil
            }
            return .exception(rule)
        }

        func effect(_ bytes: Data) -> Effect? {
            if let diagnostics {
                if diagnostics.retry, bytes.elementsEqual("retry|1".utf8) { return .retryDiagnostics }
                if !diagnostics.paused, !diagnostics.retry {
                    let value = diagnostics.enabled ? "0" : "1"
                    switch style {
                    case "mac" where bytes.elementsEqual("shareDiagnostics|\(value)".utf8),
                        "windows" where bytes.elementsEqual("localDiagnostics|\(value)".utf8):
                        return .diagnostics(!diagnostics.enabled)
                    default: break
                    }
                }
            }
            guard enabled else { return nil }
            if bytes.elementsEqual((ads ? "ads|0" : "ads|1").utf8) { return .ads(!ads) }
            if bytes.elementsEqual((trackers ? "trackers|0" : "trackers|1").utf8) { return .trackers(!trackers) }
            return exceptionEffect(bytes)
        }
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Navigation.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let access: UInt64?
        let diagnosticsRevision: UInt64?
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?
    private var siteToken: UInt64 = 0
    private var pendingSite: Effect?

    init(navigation: Navigation, owner: DesktopWorkspace) {
        self.navigation = navigation
        self.owner = owner
        macSource = nil
    }

    init(navigation: Navigation, macSource: UUID) {
        self.navigation = navigation
        self.macSource = macSource
    }

    func retire() {
        pendingSite = nil
        delivery.retire()
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability,
        diagnostics: Diagnostics? = nil, includeExceptions: Bool = false
    ) -> Data? {
        pendingSite = nil
        return delivery.present { read(scope, current, admitted, availability, diagnostics, includeExceptions) }
    }

    func isCurrent(
        current: Navigation.Host, admitted: Bool, availability: Availability, diagnostics: Diagnostics? = nil,
        includeExceptions: Bool = false
    ) -> Bool {
        delivery.isCurrent { read($0, current, admitted, availability, diagnostics, includeExceptions) }
    }

    /// Called only on explicit submission. Keep the draft URL out of frames and action envelopes.
    func validateSite(
        _ text: String, revision: UInt64, current: Navigation.Host, admitted: Bool, availability: Availability,
        diagnostics: Diagnostics? = nil
    ) -> SiteValidation? {
        guard revision == self.revision else { return nil }
        pendingSite = nil
        var observed: Presentation?
        guard siteToken < .max,
            delivery.isCurrent({
                observed = read($0, current, admitted, availability, diagnostics, true)
                return observed
            }), let frame = observed?.frame, frame.enabled, let rules = frame.exceptions
        else { return nil }
        guard text.utf8.count <= 16_384, !text.utf8.contains(0),
            let host = SiteBlockingException.normalizedHost(text),
            SiteBlockingException.normalizedHost(host) == host
        else { return .invalid }
        var blocking = ContentBlockingPreferences()
        blocking.exceptions = rules
        if let rule = blocking.newException(for: host) {
            guard Self.fits(rules + [rule]) else { return .limit }
            pendingSite = .addException(rule)
        } else {
            pendingSite = .duplicateException
        }
        siteToken += 1
        return .ready(siteToken)
    }

    // Match the frame decoder, including unreserved characters in IPv6 zone IDs.
    private static let hostBytes = Set("abcdefghijklmnopqrstuvwxyz0123456789.-:[]%_~".utf8)

    private static func fits(_ rules: [SiteBlockingException]) -> Bool {
        guard rules.count <= 4096 else { return false }
        var remaining = 960 << 10
        for rule in rules {
            let bytes = rule.host.utf8
            remaining -= bytes.count + 64
            guard remaining >= 0, bytes.count <= 4096,
                bytes.allSatisfy(hostBytes.contains)
            else { return false }
        }
        return true
    }

    func resolve(
        _ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability,
        diagnostics: Diagnostics? = nil, includeExceptions: Bool = false
    ) -> Effect? {
        let site = pendingSite
        return delivery.resolve(
            data,
            read: {
                pendingSite = nil
                return read($0, current, admitted, availability, diagnostics, includeExceptions)
            }
        ) { presentation, bytes in
            if bytes.elementsEqual("siteAdd|\(siteToken)".utf8) { return site }
            return presentation.frame.effect(bytes)
        }
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability,
        _ diagnostics: Diagnostics?, _ includeExceptions: Bool
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.privacy)
        else { return nil }
        let style: String
        let enabled: Bool
        let source: UUID
        let sourceRevision: UInt64
        let access: UInt64?
        let blocking: ContentBlockingPreferences
        switch (host, availability) {
        case (.macOS, .macFallback(let mac, let available)):
            guard mac.scope == scope, mac.source == macSource else { return nil }
            style = "mac"
            enabled = available
            source = mac.source
            sourceRevision = mac.revision
            access = nil
            blocking = mac.preferences.contentBlocking
        case (.windows, .windows(let available)):
            guard let owner, !owner.visiting, let workspace = owner.snapshot,
                owner.spaceIsAccessible(workspace.selectedSpaceID)
            else { return nil }
            style = "windows"
            enabled = available
            source = owner.primaryWindowID
            sourceRevision = owner.revision
            access = owner.protectedAccessRevision
            blocking = (workspace.preferences ?? BrowserPreferences()).contentBlocking
        default: return nil
        }
        if let diagnostics {
            guard diagnostics.scope == scope, diagnostics.style == host,
                diagnostics.source == source
            else { return nil }
            if let warning = diagnostics.warning {
                guard warning.utf8.count <= 4096,
                    warning.unicodeScalars.contains(where: { !$0.properties.isWhitespace }),
                    !warning.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
                else { return nil }
            }
        }
        var exceptions: [SiteBlockingException]?
        if includeExceptions {
            let rules = blocking.exceptions
            // Bound the preview without silently dropping rows or changing their indices.
            guard Self.fits(rules), blocking.hasValidExceptions else { return nil }
            exceptions = rules.sorted { $0.host < $1.host }
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: style,
            ads: blocking.blockAds, trackers: blocking.blockTrackers, enabled: enabled,
            diagnostics: diagnostics.map {
                Summary(enabled: $0.enabled, paused: $0.paused, retry: $0.retry, warning: $0.warning)
            }, exceptions: exceptions)
        return Presentation(
            scope: scope, frame: frame, sourceRevision: sourceRevision, access: access,
            diagnosticsRevision: diagnostics?.revision)
    }
}
