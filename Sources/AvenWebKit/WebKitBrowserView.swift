#if os(iOS)
    import AvenCore
    import UIKit
    import WebKit

    @MainActor
    package final class WebKitBrowserView: WKWebView {
        private weak var commandOwner: AnyObject?
        private var browserCommand: ((BrowserCommand) -> Void)?

        package func bindBrowserCommands(to owner: AnyObject, handler: @escaping (BrowserCommand) -> Void) {
            commandOwner = owner
            browserCommand = handler
        }

        package func unbindBrowserCommands(from owner: AnyObject) {
            guard commandOwner === owner else { return }
            commandOwner = nil
            browserCommand = nil
        }

        private static let browserBindings: [(String, BrowserCommand)] = [
            ("f", .find), ("l", .openLocation), ("t", .newTab),
        ]

        override public var keyCommands: [UIKeyCommand]? {
            guard commandOwner != nil, browserCommand != nil, window?.isKeyWindow == true else {
                return super.keyCommands
            }
            let commands = Self.browserBindings.map { input, command in
                let binding = UIKeyCommand(
                    title: command.title, action: #selector(performBrowserCommand), input: input,
                    modifierFlags: .command)
                binding.wantsPriorityOverSystemBehavior = true
                return binding
            }
            return commands + (super.keyCommands ?? [])
        }

        @objc private func performBrowserCommand(_ key: UIKeyCommand) {
            guard commandOwner != nil, window?.isKeyWindow == true,
                let command = Self.browserBindings.first(where: { $0.0 == key.input })?.1
            else { return }
            browserCommand?(command)
        }
    }
#endif
