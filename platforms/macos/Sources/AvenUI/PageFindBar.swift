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

struct RecentTabSwitcher: View {
    @ObservedObject var store: AvenStore
    var body: some View {
        ZStack {
            Color.black.opacity(0.16).contentShape(Rectangle()).onTapGesture { store.finishRecentTabs(commit: false) }
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent Tabs").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(store.recentTabIDs.enumerated()), id: \.element) { index, id in
                                if let tab = store.tab(id) {
                                    Button { store.finishRecentTabs(selecting: id) } label: {
                                        HStack(spacing: 12) {
                                            TabFavicon(tab: tab, store: store, size: 20)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(tab.displayTitle).font(.system(size: 13)).lineLimit(1)
                                                Text(store.space(containingTab: id)?.name ?? "").font(.system(size: 11)).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                        }.padding(.horizontal, 12).frame(height: 46).contentShape(Rectangle())
                                            .background(.primary.opacity(index == store.recentTabIndex ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 9))
                                    }.buttonStyle(AvenButtonStyle(layout: .row)).id(id)
                                }
                            }
                        }
                    }.scrollIndicators(.hidden).frame(height: min(414, CGFloat(store.recentTabIDs.count) * 49))
                        .onChange(of: store.recentTabIndex) { scroll(proxy) }
                        .onAppear { scroll(proxy) }
                }
            }.padding(12).frame(width: 440).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
        }.accessibilityAddTraits(.isModal)
    }
    private func scroll(_ proxy: ScrollViewProxy) {
        if store.recentTabIDs.indices.contains(store.recentTabIndex) { proxy.scrollTo(store.recentTabIDs[store.recentTabIndex], anchor: .center) }
    }
}
