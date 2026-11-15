#if os(iOS)
    import AvenCore
    import UIKit
    import WebKit

    @MainActor
    package final class WebKitBrowserView: WKWebView {
        private weak var commandOwner: AnyObject?
        private var availableCommands: Set<BrowserCommand> = []
        private var browserCommand: ((BrowserCommand) -> Void)?

        package func bindBrowserCommands(
            to owner: AnyObject, available: Set<BrowserCommand>, handler: @escaping (BrowserCommand) -> Void
        ) {
            commandOwner = owner
            availableCommands = available
            browserCommand = handler
        }

        package func unbindBrowserCommands(from owner: AnyObject) {
            guard commandOwner === owner else { return }
            commandOwner = nil
            availableCommands = []
            browserCommand = nil
        }

        override public var keyCommands: [UIKeyCommand]? {
            guard commandOwner != nil, browserCommand != nil, window?.isKeyWindow == true else {
                return super.keyCommands
            }
            let commands = MobileBrowserShortcut.all.filter { availableCommands.contains($0.command) }.map { shortcut in
                let binding = UIKeyCommand(
                    title: shortcut.command.title, action: #selector(performBrowserCommand),
                    input: shortcut.binding.key,
                    modifierFlags: UIKeyModifierFlags(rawValue: Int(shortcut.binding.modifiers)))
                binding.wantsPriorityOverSystemBehavior = true
                return binding
            }
            return commands + (super.keyCommands ?? [])
        }

        @objc private func performBrowserCommand(_ key: UIKeyCommand) {
            guard commandOwner != nil, window?.isKeyWindow == true, let input = key.input else { return }
            let binding = ShortcutBinding(input, modifiers: UInt(key.modifierFlags.rawValue))
            guard let command = MobileBrowserShortcut.all.first(where: { $0.binding == binding })?.command,
                availableCommands.contains(command)
            else { return }
            browserCommand?(command)
        }
    }
#endif
