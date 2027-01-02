import AvenCore
import Foundation

/// Inactive Getting Started search page. A proposal belongs to the current
/// migration draft only. The host owns replacement of that draft and saving.
final class DesktopSetupSearch {
    typealias Setup = DesktopSetupBlocking

    private struct Engine: Encodable, Equatable {
        let name, keyword: String
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: Setup.Style
        let engines: [Engine]
        let selected: Int
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Setup.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let draft: BrowserMigrationOptions
    }

    private let scope: Setup.Scope
    private let delivery = DesktopSettingsDelivery<Presentation>()
    private let choices = SearchEngine.allCases
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }

    init(scope: Setup.Scope) {
        self.scope = scope
    }

    private func read(_ source: Setup.Source) -> Presentation? {
        guard scope.admits(source), let selected = choices.firstIndex(of: source.draft.searchEngine) else { return nil }
        switch (scope.style, source.page) {
        case (.mac, .mac(.search)), (.windows, .windows(.search, true)): break
        default: return nil
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: scope.style,
            engines: choices.map { Engine(name: $0.displayName, keyword: $0.keyword) }, selected: selected)
        return Presentation(scope: scope, frame: frame, sourceRevision: source.revision, draft: source.draft)
    }

    func present(_ source: Setup.Source) -> Data? {
        delivery.present { read(source) }
    }

    func resolve(_ bytes: Data, current: Setup.Source) -> SearchEngine? {
        delivery.resolve(bytes, read: { _ in read(current) }) { shown, action in
            guard let index = choices.indices.first(where: { action.elementsEqual("setupSearch|\($0)".utf8) }),
                index != shown.frame.selected
            else { return nil }
            return choices[index]
        }
    }

    func retire() {
        delivery.retire()
    }
}
