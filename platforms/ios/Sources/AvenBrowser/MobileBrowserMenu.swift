#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import UIKit

    struct MobileBrowserMenuContext {
        let shortcuts: [MobileBrowserShortcut]
        let available: Set<BrowserCommand>
        let pinTitle: String
        let keyboardShortcutsAvailable: Bool
        let openKeyboardShortcuts: () -> Void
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
                    ForEach(context?.shortcuts ?? MobileBrowserShortcut.defaults.filter(\.appearsInBrowserMenu)) {
                        shortcut in
                        let title =
                            shortcut.command == .pinTab ? context?.pinTitle ?? shortcut.menuTitle : shortcut.menuTitle
                        Button(title) { context?.perform(shortcut.command) }
                            .keyboardShortcut(
                                shortcut.defersToNativeKeyboard ? nil : shortcut.binding?.keyboardShortcut
                            )
                            .disabled(context?.available.contains(shortcut.command) != true)
                    }
                }
                CommandGroup(after: .help) {
                    Button("Keyboard Shortcuts…") { context?.openKeyboardShortcuts() }
                        .disabled(context?.keyboardShortcutsAvailable != true)
                }
            }
        }
    }

    extension MobileBrowserShortcut {
        var menuTitle: String {
            switch command {
            case .recentTab: "Recent Tabs…"
            case .previousRecentTab: "Recent Tabs Backward…"
            default: command.title
            }
        }

        var appearsInBrowserMenu: Bool {
            switch command {
            case .newTab, .openLocation, .reopenTab, .back, .forward, .reload, .stop,
                .find, .sidebar, .history, .glance, .downloads, .zoomIn, .zoomOut, .resetZoom,
                .recentTab, .previousRecentTab, .newFolder, .pinTab, .moveTabUp, .moveTabDown, .addSplit, .closeSplit,
                .focusBrowserToolbar:
                true
            default: false
            }
        }
    }
#endif
