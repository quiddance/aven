#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import UIKit

    struct MobileBrowserMenuContext {
        let available: Set<BrowserCommand>
        let perform: (BrowserCommand) -> Void
    }

    extension FocusedValues {
        @Entry var mobileBrowserMenu: MobileBrowserMenuContext?
    }

    public struct MobileBrowserMenu: Commands {
        @FocusedValue(\.mobileBrowserMenu) private var context

        public init() {}

        static var isAvailable: Bool {
            if #available(iOS 26, *) { return UIDevice.current.userInterfaceIdiom == .pad }
            return false
        }

        public var body: some Commands {
            if Self.isAvailable {
                CommandMenu("Browser") {
                    ForEach(MobileBrowserShortcut.all.filter(\.appearsInBrowserMenu)) { shortcut in
                        if let key = shortcut.binding.key.first {
                            Button(shortcut.command.title) { context?.perform(shortcut.command) }
                                .keyboardShortcut(KeyEquivalent(key), modifiers: shortcut.eventModifiers)
                                .disabled(context?.available.contains(shortcut.command) != true)
                        }
                    }
                }
            }
        }
    }

    extension MobileBrowserShortcut {
        var appearsInBrowserMenu: Bool {
            switch command {
            case .newTab, .openLocation, .reopenTab, .back, .forward, .reload, .stop,
                .find, .sidebar, .history, .glance:
                true
            default: false
            }
        }
    }
#endif
