#if os(iOS)
    import AvenCore
    import UIKit
    import WebKit

    @MainActor
    package final class WebKitBrowserView: WKWebView {
        private weak var commandOwner: AnyObject?
        private var shortcuts: [MobileBrowserShortcut] = []
        private var browserCommand: ((BrowserCommand) -> Void)?

        package func bindBrowserCommands(
            to owner: AnyObject, shortcuts: [MobileBrowserShortcut], handler: @escaping (BrowserCommand) -> Void
        ) {
            commandOwner = owner
            self.shortcuts = shortcuts
            browserCommand = handler
        }

        package func unbindBrowserCommands(from owner: AnyObject) {
            guard commandOwner === owner else { return }
            commandOwner = nil
            shortcuts = []
            browserCommand = nil
        }

        override public var keyCommands: [UIKeyCommand]? {
            guard commandOwner != nil, browserCommand != nil, window?.isKeyWindow == true else {
                return super.keyCommands
            }
            let commands = shortcuts.flatMap { shortcut in
                shortcut.bindings.map { binding in
                    let command = UIKeyCommand(
                        title: shortcut.command.title, action: #selector(performBrowserCommand),
                        input: binding.key, modifierFlags: UIKeyModifierFlags(rawValue: Int(binding.modifiers)))
                    command.wantsPriorityOverSystemBehavior = !shortcut.defersToNativeKeyboard
                    return command
                }
            }
            return commands + (super.keyCommands ?? [])
        }

        @objc private func performBrowserCommand(_ key: UIKeyCommand) {
            guard commandOwner != nil, window?.isKeyWindow == true, let input = key.input else { return }
            let binding = ShortcutBinding(input, modifiers: UInt(key.modifierFlags.rawValue))
            guard let command = shortcuts.first(where: { $0.bindings.contains(binding) })?.command else { return }
            browserCommand?(command)
        }
    }
#endif
