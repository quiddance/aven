import AvenCore
import Foundation

/// One inactive Default Browser setup page. Rotate the opening on re-entry
/// and advance the setup revision when a status check or capability changes.
final class DesktopSetupDefault {
    typealias Setup = DesktopSetupBlocking
    typealias Browser = DesktopGeneralSettings.DefaultBrowser

    enum Observation: Equatable {
        case mac(isDefault: Bool, available: Bool)
        case windows(Browser.Status)
    }

    enum Report: String, Encodable, CaseIterable {
        case nightly, registrationFailed, launchFailed
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: Setup.Style
        let status: String
        let canOpen: Bool
        let report: Report?
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Setup.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let draft: BrowserMigrationOptions
        let observation: Observation
        let browser: Browser
    }

    private var pending: Presentation?
    private var displayedReport: Report?
    private let scope: Setup.Scope
    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }

    init(scope: Setup.Scope) {
        self.scope = scope
    }

    private func read(_ source: Setup.Source, _ observation: Observation) -> Presentation? {
        guard scope.admits(source) else { return nil }
        let status: Browser.Status
        let available: Bool
        let browser: Browser
        switch (scope.style, source.page, observation) {
        case (.mac, .mac(.defaultBrowser), .mac(let active, let enabled)):
            status = active ? .both : .neither
            available = enabled
            browser = .macOS
        case (.windows, .windows(.defaultBrowser, let enabled), .windows(let result)):
            status = result
            available = enabled
            browser = .windows(canOpen: enabled, status: result)
        default: return nil
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: scope.style,
            status: status.rawValue, canOpen: available && status != .both, report: displayedReport)
        return Presentation(
            scope: scope, frame: frame, sourceRevision: source.revision, draft: source.draft,
            observation: observation, browser: browser)
    }

    func present(_ source: Setup.Source, observation: Observation) -> Data? {
        pending = nil
        displayedReport = nil
        return delivery.present { read(source, observation) }
    }

    /// Use the session and revision captured at the accepted Windows action.
    /// Never re-stamp an earlier response with the current frame identity.
    func report(
        _ result: Report, session: UUID, revision: UInt64, current: Setup.Source, observation: Observation
    ) -> Data? {
        guard let pending, session == pending.frame.session, revision == pending.frame.revision else { return nil }
        self.pending = nil
        guard read(current, observation) == pending else { return nil }
        displayedReport = result
        return delivery.present { read(current, observation) }
    }

    func retire() {
        pending = nil
        displayedReport = nil
        delivery.retire()
    }

    func resolve(_ bytes: Data, current: Setup.Source, observation: Observation) -> DesktopGeneralSettings.Effect? {
        delivery.resolve(bytes, read: { _ in read(current, observation) }) { shown, action in
            guard shown.frame.canOpen, action.elementsEqual("setupDefault|open".utf8) else { return nil }
            let effect = shown.browser.openEffect
            if effect == .windowsOpenDefaultApps { self.pending = shown }
            return effect
        }
    }
}
