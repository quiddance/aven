import AvenKit
import SwiftUI

struct LibraryView: View {
    @ObservedObject var store: AvenStore
    let section: LibrarySection
    let editSpace: (SpaceSheet, UUID) -> Void
    let editTab: (TabEdit, UUID) -> Void
    let removeSpace: (AvenSpace) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                Spacer()
                ForEach(LibrarySection.allCases.filter { !store.isPrivate || $0 != .spaces }) { item in
                    Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { store.librarySection = item } } label: {
                        VStack(spacing: 7) {
                            if item == .downloads { DownloadProgress(downloads: store.downloads, size: 22) }
                            else { Image(systemName: symbol(item)).font(.system(size: 22)) }
                            Text(item.rawValue).font(.system(size: 10, weight: .semibold)).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).frame(height: 74)
                            .background(.primary.opacity(section == item ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(AvenButtonStyle(layout: .row)).foregroundStyle(section == item ? .primary : .secondary)
                }
                Spacer()
                Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { store.librarySection = nil } } label: {
                    Image(systemName: "arrow.left").frame(width: 32, height: 32).background(
                        .primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(AvenButtonStyle(layout: .icon(32)))
                    .help(store.shortcutHelp("Back to Browser", .dismissFeature)).accessibilityLabel("Back to Browser")
            }.padding(8).padding(.top, 44).padding(.bottom, 8).frame(width: 80).background(.primary.opacity(0.025))
            Divider()
            Group {
                switch section {
                case .spaces: SpacesManager(store: store, editSpace: editSpace, editTab: editTab, remove: removeSpace)
                case .downloads: DownloadList(store: store, downloads: store.downloads, media: false)
                case .media: DownloadList(store: store, downloads: store.downloads, media: true)
                case .archived: ArchivedTabs(store: store)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).id(section)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 12)))
        }
    }
    private func symbol(_ section: LibrarySection) -> String {
        switch section { case .media: "photo.on.rectangle"; case .downloads: "arrow.down.circle"; case .spaces: "rectangle.on.rectangle"; case .archived: "archivebox" }
    }
}

private struct ArchivedTabs: View {
    @ObservedObject var store: AvenStore
    @State private var query = ""
    private var matches: [ArchivedTab] { (store.workspace.archivedTabs ?? []).reversed().filter { query.isEmpty || $0.tab.displayTitle.localizedCaseInsensitiveContains(query) || $0.tab.url.absoluteString.localizedCaseInsensitiveContains(query) } }
    var body: some View {
        VStack {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Archived Tabs…", text: $query).textFieldStyle(.plain)
            }.padding(13).background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 13)).padding(.top, 48).padding(.horizontal, 20)
            ScrollView {
                if matches.isEmpty { ContentUnavailableView("No Archived Tabs", systemImage: "archivebox", description: Text("Closed tabs appear here. Click one to restore it.")).padding(.top, 80) }
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(matches) { item in
                        Button { store.restoreArchivedTab(item.id) } label: {
                            HStack(spacing: 12) {
                                TabFavicon(tab: item.tab, store: store)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.tab.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Text(item.tab.url.host ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(item.closedAt, format: .relative(presentation: .named)).font(.system(size: 11)).foregroundStyle(.tertiary)
                                Image(systemName: "arrow.uturn.backward").foregroundStyle(.secondary)
                            }.padding(12).contentShape(Rectangle())
                        }.buttonStyle(AvenButtonStyle(layout: .row)).help("Restore Tab")
                    }
                }.padding(20)
            }.scrollIndicators(.hidden)
        }
    }
}
