import AppKit
import AvenKit
import SwiftUI

struct PageFindBar: View {
    static let edgeInset: CGFloat = 12
    static let height: CGFloat = 40

    static func topInset(for store: AvenStore) -> CGFloat {
        let controls = store.space.activeSplit == nil ? 0 : SplitTileControls.bottomInset
        return edgeInset + controls + (store.readerArticle == nil ? 0 : ReaderView.toolbarHeight)
    }

    @ObservedObject var store: AvenStore
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 9) {
            Image(avenSymbol: "magnifyingglass").foregroundStyle(Color.primary.opacity(0.8)).accessibilityHidden(true)
            TextField("Find in page", text: $store.findQuery).textFieldStyle(.plain).focused($focused)
                .onSubmit {
                    store.performCommand(
                        NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? .findPrevious : .findNext)
                }
            if !store.findQuery.isEmpty {
                let _ = store.selectedPageLoad?.matches
                let _ = store.selectedPageLoad?.activeMatch
                let current = store.selectedPage?.findActiveMatch ?? 0
                let total = store.selectedPage?.findMatchCount ?? 0
                Text("\(current) of \(total)")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Color.primary).fixedSize()
                    .accessibilityLabel("Match \(current) of \(total)")
            }
            Button {
                store.performCommand(.findPrevious)
            } label: {
                Image(avenSymbol: "chevron.up")
            }
            .help(store.shortcutHelp("Find Previous", .findPrevious)).accessibilityLabel("Find Previous").disabled(
                store.findQuery.isEmpty)
            Button {
                store.performCommand(.findNext)
            } label: {
                Image(avenSymbol: "chevron.down")
            }
            .help(store.shortcutHelp("Find Next", .findNext)).accessibilityLabel("Find Next").disabled(
                store.findQuery.isEmpty)
            Button {
                store.dismissFind()
            } label: {
                Image(avenSymbol: "xmark")
            }
            .help(store.shortcutHelp("Close Find", .dismissFeature)).accessibilityLabel("Close Find")
        }.buttonStyle(AvenButtonStyle(layout: .icon(24))).font(.system(size: 13)).padding(.horizontal, 12)
            .frame(maxWidth: 360).frame(height: Self.height)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .padding(.horizontal, Self.edgeInset)
            .padding(.top, Self.topInset(for: store))
            .onAppear { focused = true }
            .onChange(of: store.findFocusRequest) { focused = true }
    }
}
