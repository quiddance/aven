#if os(iOS)
    import AvenCore
    import UIKit

    package struct MobileBrowserShortcut: Identifiable {
        package let command: BrowserCommand
        package let binding: ShortcutBinding
        package var id: ShortcutBinding { binding }

        package var keys: String {
            let flags = UIKeyModifierFlags(rawValue: Int(binding.modifiers))
            let modifiers = [
                (UIKeyModifierFlags.control, "Control"),
                (.alternate, "Option"),
                (.shift, "Shift"),
                (.command, "Command"),
            ].compactMap { flags.contains($0.0) ? $0.1 : nil }
            let punctuation = ["[": "Left Bracket", "]": "Right Bracket", ",": "Comma", ".": "Period"]
            return (modifiers + [punctuation[binding.key] ?? binding.key.uppercased()]).joined(separator: " + ")
        }

        package static let all: [Self] = {
            var keys: [(BrowserCommand, String, UIKeyModifierFlags)] = [
                (.newTab, "t", .command),
                (.openLocation, "l", .command),
                (.closeTab, "w", .command),
                (.reopenTab, "t", [.command, .shift]),
                (.nextTab, "]", [.command, .shift]),
                (.previousTab, "[", [.command, .shift]),
                (.lastTab, "9", .command),
                (.nextSpace, "]", [.command, .alternate]),
                (.previousSpace, "[", [.command, .alternate]),
                (.back, "[", .command),
                (.forward, "]", .command),
                (.reload, "r", .command),
                (.stop, ".", .command),
                (.find, "f", .command),
                (.findNext, "g", .command),
                (.findPrevious, "g", [.command, .shift]),
                (.sidebar, "s", .command),
                (.settings, ",", .command),
                (.history, "y", .command),
                (.glance, "n", [.command, .alternate]),
            ]
            keys += BrowserCommand.numberedTabs.enumerated().map { ($0.element, String($0.offset + 1), .command) }
            // Option-number is printable text on hardware keyboards.
            keys += BrowserCommand.numberedSpaces.enumerated().map {
                ($0.element, String($0.offset + 1), [.command, .alternate])
            }
            let defaults = Dictionary(
                uniqueKeysWithValues: keys.map { ($0.0, [ShortcutBinding($0.1, modifiers: UInt($0.2.rawValue))]) })
            let resolved = ShortcutCatalog.resolve(nil, defaults: { defaults[$0] ?? [] })
            return keys.compactMap { command, _, _ in
                resolved[command]?.first.map { Self(command: command, binding: $0) }
            }
        }()
    }
#endif
