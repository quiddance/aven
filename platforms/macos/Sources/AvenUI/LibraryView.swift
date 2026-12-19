import AvenKit
import SwiftUI

struct LibraryView: View {
    @ObservedObject var store: AvenStore
    let section: LibrarySection
    let editSpace: (SpaceSheet, UUID) -> Void
    let editTab: (TabEdit, UUID) -> Void
    let removeSpace: (AvenSpace) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query: String

    static func openDownloads(_ store: AvenStore, reduceMotion: Bool, swipe: SidebarSwipeSession? = nil) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            swipe?.cancel()
            store.librarySection = .downloads
        }
    }

    static func dismiss(_ store: AvenStore, reduceMotion: Bool, swipe: SidebarSwipeSession? = nil) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            swipe?.cancel()
            store.librarySection = nil
            if swipe != nil { store.setSidebarRevealed(true) }
        }
    }

    init(
        store: AvenStore, section: LibrarySection, editSpace: @escaping (SpaceSheet, UUID) -> Void,
        editTab: @escaping (TabEdit, UUID) -> Void, removeSpace: @escaping (AvenSpace) -> Void
    ) {
        self.store = store; self.section = section; self.editSpace = editSpace; self.editTab = editTab
        self.removeSpace = removeSpace
        _query = State(initialValue: store.downloads.filter.query)
    }
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                Spacer()
                ForEach(LibrarySection.visible(isPrivate: store.isPrivate)) { item in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { store.librarySection = item }
                    } label: {
                        VStack(spacing: 7) {
                            if item == .downloads {
                                DownloadProgress(downloads: store.downloads, size: 22)
                            } else {
                                Image(avenSymbol: symbol(item), size: 22)
                            }
                            Text(item.rawValue).font(.system(size: 10, weight: .semibold)).multilineTextAlignment(
                                .center)
                        }.frame(maxWidth: .infinity).frame(height: 74)
                            .background(
                                .primary.opacity(section == item ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(AvenButtonStyle(layout: .row)).foregroundStyle(
                        section == item ? .primary : .secondary)
                }
                Spacer()
                Button {
                    Self.dismiss(store, reduceMotion: reduceMotion)
                } label: {
                    Image(avenSymbol: "arrow.left").frame(width: 32, height: 32).background(
                        .primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(AvenButtonStyle(layout: .icon(32)))
                    .help(store.shortcutHelp("Back to Browser", .dismissFeature)).accessibilityLabel("Back to Browser")
            }.padding(8).padding(.top, 44).padding(.bottom, 8).frame(width: 80).background(.primary.opacity(0.025))
            Divider()
            VStack(spacing: 12) {
                if section != .spaces {
                    HStack(spacing: 8) {
                        LibrarySearchField(prompt: searchPrompt, text: $query)
                        if section == .downloads {
                            DownloadFilterMenu(store: store, downloads: store.downloads, media: false)
                        }
                    }.padding(.horizontal, 12)
                }
                Group {
                    switch section {
                    case .spaces:
                        SpacesManager(store: store, editSpace: editSpace, editTab: editTab, remove: removeSpace)
                    case .downloads: DownloadList(store: store, downloads: store.downloads, media: false, query: query)
                    case .media: MediaPanel(store: store, query: query)
                    case .archived: ArchivedTabs(store: store, query: query)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).id(section)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 12)))
            }.padding(.top, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
        }.onReceive(store.downloads.$filter.dropFirst()) { filter in
            if section == .downloads, query != filter.query { query = filter.query }
        }
    }
    private var searchPrompt: String {
        switch section {
        case .media: "Search Media & Clipboard…"
        case .downloads: "Search Downloads…"
        case .archived: "Search Archived Tabs…"
        case .spaces: ""
        }
    }
    private func symbol(_ section: LibrarySection) -> String {
        switch section {
        case .media: "photo.on.rectangle";
        case .downloads: "arrow.down.circle";
        case .spaces: "rectangle.on.rectangle";
        case .archived: "archivebox"
        }
    }
}

struct LibrarySearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(avenSymbol: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(avenSymbol: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(AvenButtonStyle(layout: .icon(28))).accessibilityLabel("Clear Search").help(
                    "Clear Search")
            }
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 13).frame(height: 42)
        .background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct ArchivedTabs: View {
    @ObservedObject var store: AvenStore
    let query: String
    private var matches: [ArchivedTab] { store.presentationWorkspace.archiveMatches(query) }
    var body: some View {
        ScrollView {
            if matches.isEmpty {
                AvenUnavailableView(
                    "No Archived Tabs", avenSymbol: "archivebox",
                    description: Text("Closed tabs appear here. Click one to restore it.")
                ).padding(.top, 80)
            }
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(matches) { item in
                    Button {
                        store.restoreArchivedTab(item.id)
                    } label: {
                        HStack(spacing: 12) {
                            TabFavicon(tab: item.tab, store: store)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.tab.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(item.tab.url.host ?? "").font(.system(size: 11)).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(item.closedAt, format: .relative(presentation: .named)).font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            Image(avenSymbol: "arrow.uturn.backward").foregroundStyle(.secondary)
                        }.padding(12).contentShape(Rectangle())
                    }.buttonStyle(AvenButtonStyle(layout: .row)).help("Restore Tab")
                }
            }.padding(.horizontal, 12).padding(.bottom, 20)
        }.scrollIndicators(.hidden)
    }
}
