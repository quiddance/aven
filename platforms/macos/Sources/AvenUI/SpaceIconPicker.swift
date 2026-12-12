import AvenCore
import SwiftUI

struct SpaceIconPicker: View {
    @Binding var symbol: String

    private var emoji: Binding<String> {
        Binding(
            get: { symbol.count == 1 ? symbol : "" },
            set: { value in
                guard !value.isEmpty || symbol.count == 1 else { return }
                symbol = value.isEmpty ? "circle.fill" : value
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Icon").font(.caption.weight(.medium)).foregroundStyle(Color.primary.opacity(0.72))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                        ForEach(SpaceSymbols.presets, id: \.symbol) { item in
                            let selected = symbol == item.symbol
                            Button {
                                symbol = item.symbol
                            } label: {
                                SpaceIcon(symbol: item.symbol)
                                    .font(.system(size: 16, weight: .medium))
                                    .frame(maxWidth: .infinity).frame(height: 34)
                                    .background(
                                        selected
                                            ? AnyShapeStyle(.tint.opacity(0.20))
                                            : AnyShapeStyle(.primary.opacity(0.045)),
                                        in: .rect(cornerRadius: 8)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(.tint.opacity(selected ? 0.7 : 0))
                                            .allowsHitTesting(false)
                                    }
                            }
                            .buttonStyle(AvenButtonStyle(layout: .row))
                            .accessibilityLabel(item.name).help(item.name)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .id(item.symbol)
                        }
                    }
                }.frame(height: 194).scrollBounceBehavior(.basedOnSize)
                    .accessibilityLabel("Icons")
                    .onAppear { proxy.scrollTo(symbol, anchor: .center) }
            }
            Divider()
            EmojiField(value: emoji)
        }
    }
}
