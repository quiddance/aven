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

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: Setup.Style
        let status: String
        let canOpen: Bool
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Setup.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let draft: BrowserMigrationOptions
        let observation: Observation
        let browser: Browser
    }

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
            status: status.rawValue, canOpen: available && status != .both)
        return Presentation(
            scope: scope, frame: frame, sourceRevision: source.revision, draft: source.draft,
            observation: observation, browser: browser)
    }

    func present(_ source: Setup.Source, observation: Observation) -> Data? {
        delivery.present { read(source, observation) }
    }

    func retire() {
        delivery.retire()
    }

    func resolve(_ bytes: Data, current: Setup.Source, observation: Observation) -> DesktopGeneralSettings.Effect? {
        delivery.resolve(bytes, read: { _ in read(current, observation) }) { shown, action in
            guard shown.frame.canOpen, action.elementsEqual("setupDefault|open".utf8) else { return nil }
            return shown.browser.openEffect
        }
    }
}
