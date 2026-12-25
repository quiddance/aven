import AvenCore
import AvenKit
import Foundation

extension CommandAction {
    static func browser(
        _ command: BrowserCommand, state: BrowserMenuState, bindings: [ShortcutBinding],
        title: String? = nil, restriction: String? = nil
    ) -> Self? {
        guard command.isAvailableOnMac else { return nil }
        return browser(
            command, state: state, shortcutLabels: bindings.map(\.display),
            title: title ?? (command == .copyURL ? command.title(on: .macOS) : nil), restriction: restriction)
    }

    var symbol: String {
        switch target {
        case .command(let command): command.libraryDestination?.librarySymbol ?? "keyboard"
        case .settings, .chromium, .siteSettings: "gearshape"
        case .move, .moveNew: "arrow.right"
        case .folder(.some): "folder"
        default: "keyboard"
        }
    }
}

/// A completed list may stay on screen during a local lookup. It never supplies a submission.
struct CommandDisplay {
    let lookup: CommandBarSession.Lookup
    let rows: [CommandRow]
    let unavailable: Bool

    func canRetain(for next: CommandBarSession.Lookup) -> Bool {
        lookup.sharesResultsContext(with: next) && !rows.isEmpty
    }
}
