import AppKit
import SwiftUI

struct CommandBarInput: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var selectHistory: ((Int) -> Bool)?
    let command: (Selector, NSEvent.ModifierFlags) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: 19)
        field.maximumNumberOfLines = 1
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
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
                coordinator.field = field
                (window.windowController as? AvenWindowController)?.commandInput = coordinator
                coordinator.focused = window.makeFirstResponder(field)
                field.selectText(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandBarInput
        var focused = false
        weak var field: NSTextField?
        init(_ parent: CommandBarInput) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Let input methods finish composing before interpreting command-bar keys.
            guard !textView.hasMarkedText() else { return false }
            return parent.command(commandSelector, NSApp?.currentEvent?.modifierFlags ?? [])
        }
    }
}
