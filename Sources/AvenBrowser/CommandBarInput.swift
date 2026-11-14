#if os(macOS)
    import AppKit
    import SwiftUI

    package struct CommandBarInput: NSViewRepresentable {
        @Binding var text: String
        let placeholder: String
        let command: (Selector) -> Bool

        package init(text: Binding<String>, placeholder: String, command: @escaping (Selector) -> Bool) {
            _text = text
            self.placeholder = placeholder
            self.command = command
        }

        package func makeCoordinator() -> Coordinator { Coordinator(self) }

        package func makeNSView(context: Context) -> NSTextField {
            let field = NSTextField()
            field.isBordered = false
            field.drawsBackground = false
            field.font = .systemFont(ofSize: 19)
            field.focusRingType = .none
            field.delegate = context.coordinator
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return field
        }

        package func updateNSView(_ field: NSTextField, context: Context) {
            context.coordinator.parent = self
            if field.placeholderString != placeholder {
                field.placeholderString = placeholder
                field.setAccessibilityLabel(placeholder)
            }
            if field.stringValue != text {
                field.stringValue = text
                if let editor = field.currentEditor() {
                    editor.string = text
                    editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
                }
            }
            if !context.coordinator.focused {
                DispatchQueue.main.async { [weak field, weak coordinator = context.coordinator] in
                    guard let field, let window = field.window, let coordinator, !coordinator.focused else { return }
                    coordinator.focused = window.makeFirstResponder(field)
                    field.selectText(nil)
                }
            }
        }

        package final class Coordinator: NSObject, NSTextFieldDelegate {
            package var parent: CommandBarInput
            package var focused = false
            init(_ parent: CommandBarInput) { self.parent = parent }

            package func controlTextDidChange(_ notification: Notification) {
                guard let field = notification.object as? NSTextField else { return }
                parent.text = field.stringValue
            }

            package func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector)
                -> Bool
            {
                // Let input methods finish composing before interpreting command-bar keys.
                guard !textView.hasMarkedText() else { return false }
                return parent.command(commandSelector)
            }
        }
    }
#endif
