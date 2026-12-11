import AppKit
import SwiftUI

struct EmojiField: View {
    @Binding var value: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("Emoji").accessibilityHidden(true)
            Spacer()
            TextField(
                "Emoji",
                text: Binding(get: { value }, set: { value = String($0.prefix(1)) }),
                prompt: Text("☺")
            )
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .frame(width: 56)
            .focused($focused)

            Button {
                focused = true
                DispatchQueue.main.async {
                    guard focused, let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
                    editor.selectAll(nil)
                    NSApp.orderFrontCharacterPalette(nil)
                }
            } label: {
                Image(avenSymbol: "face.smiling")
            }
            .buttonStyle(AvenButtonStyle(layout: .icon(28)))
            .accessibilityLabel("Choose Emoji")
            .help("Choose Emoji…")
        }
    }
}
