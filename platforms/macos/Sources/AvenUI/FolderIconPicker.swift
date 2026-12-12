import AvenCore
import SwiftUI

struct FolderIconPicker: View {
    @Binding var icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                        ForEach(SpaceSymbols.presets, id: \.symbol) { item in
                            let selected = icon == item.symbol
                            Button {
                                icon = item.symbol
                            } label: {
                                SpaceIcon(symbol: item.symbol).font(.system(size: 16, weight: .medium))
                                    .frame(maxWidth: .infinity).frame(height: 34)
                                    .background(
                                        .primary.opacity(selected ? 0.16 : 0.04), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(AvenButtonStyle(layout: .row))
                            .accessibilityLabel(item.name).help(item.name)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .id(item.symbol)
                        }
                    }
                }.frame(height: 194).scrollBounceBehavior(.basedOnSize)
                    .accessibilityLabel("Folder icons")
                    .onAppear { proxy.scrollTo(icon, anchor: .center) }
            }
            EmojiField(
                value: Binding(
                    get: { icon.count == 1 ? icon : "" },
                    set: { value in
                        guard !value.isEmpty || icon.count == 1 else { return }
                        icon = value
                    }))
        }
    }
}
