import AppKit
import AvenKit
import SwiftUI

struct MediaPreview: View {
    @ObservedObject var store: AvenStore
    @ObservedObject private var library: MediaLibrary
    @ObservedObject private var clipboard: ClipboardHistory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: MediaItem?
    @State private var presentationID = UUID()
    @State private var phase = QuickViewPhase.origin

    init(store: AvenStore) {
        self.store = store
        library = store.mediaLibrary
        clipboard = store.clipboard
    }

    var body: some View {
        ZStack {
            if let item = displayed, item.isAvailable(in: store) {
                QuickViewPresentation(
                    phase: phase, screenPoint: library.previewOpeningScreenPoint,
                    interactive: phase == .presented && library.preview?.id == item.id,
                    closeHint: store.shortcutHelp("Close Quick View", .dismissFeature), focusClose: true,
                    begin: {
                        guard library.preview?.id == item.id else { return }
                        withAnimation(reduceMotion ? nil : QuickViewLayout.animation) { phase = .presented }
                    },
                    close: { library.closePreview() }
                ) {
                    Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary).padding(.horizontal, 8).help(item.title)
                } content: {
                    preview(item)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(.rect(cornerRadius: BrowserShape.cornerRadius))
                        .opacity(phase == .presented ? 1 : 0)
                } actions: {
                    fileActions(item)
                }
                .onExitCommand { library.closePreview() }
                .task(id: item.expiresAt) { await monitor(item) }
                .id(presentationID)
            }
        }
        .allowsHitTesting(library.preview != nil).accessibilityHidden(library.preview == nil)
        .onChange(of: clipboard.entries) {
            if let id = library.previewClipboardID {
                if let entry = clipboard.visible(in: store).first(where: { $0.id == id }) {
                    if library.preview?.clipboardID == id { library.preview = MediaItem(clipboard: entry) }
                } else {
                    library.closePreview(animated: false)
                }
            }
        }
        .onChange(of: library.preview, initial: true) { previous, current in
            if let current {
                guard current.isAvailable(in: store) else {
                    library.closePreview(animated: false)
                    return
                }
                if previous?.id != current.id {
                    phase = .origin
                    presentationID = UUID()
                }
                displayed = current
            } else if let previous {
                if previous.download == nil, store.browsingContentVisible, !store.commandBarPresented {
                    store.selectedPage?.focus()
                }
                // A privacy reset replaces this entire host, including any outgoing frame.
                withAnimation(reduceMotion || !library.previewDismissalAnimated ? nil : QuickViewLayout.animation) {
                    phase = .origin
                } completion: {
                    if library.preview == nil { displayed = nil }
                }
            }
        }
    }

    @ViewBuilder private func fileActions(_ item: MediaItem) -> some View {
        if let row = item.download {
            if !row.isPDF {
                Button {
                    guard library.preview?.id == item.id else { return }
                    guard store.currentPreviewURL(row) != nil else {
                        library.closePreview(animated: false)
                        return
                    }
                    store.downloadAction("reveal", item: row)
                } label: {
                    Image(avenSymbol: "magnifyingglass").frame(width: 28, height: 28)
                }
                .help("Show in Finder").accessibilityLabel("Show in Finder")
            }
        } else if item.fileURL != nil {
            Button {
                guard library.preview?.id == item.id else { return }
                guard item.isAvailable(in: store), let current = item.fileURL else {
                    library.closePreview(animated: false)
                    return
                }
                NSWorkspace.shared.open(current)
            } label: {
                Image(avenSymbol: "arrow.up.right.square").frame(width: 28, height: 28)
            }
            .help("Open in Default App").accessibilityLabel("Open in Default App")
        }
    }

    @ViewBuilder private func preview(_ item: MediaItem) -> some View {
        switch item.content {
        case .image(let bytes):
            if let image = NSImage(data: bytes) {
                Image(nsImage: image).resizable().scaledToFit().padding(16)
            }
        case .file:
            if let row = item.download {
                DownloadPreview(store: store, downloads: store.downloads, item: row, previewID: item.id)
            } else if let url = item.fileURL {
                if item.kind == .image, let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().scaledToFit().padding(16)
                } else {
                    FilePreview(url: url).id(url)
                }
            } else {
                AvenUnavailableView(
                    "File Unavailable", avenSymbol: "doc",
                    description: Text("The file was moved, removed or replaced."))
            }
        case .text: EmptyView()
        }
    }

    private func monitor(_ item: MediaItem) async {
        while !Task.isCancelled, library.preview?.id == item.id {
            if case .file = item.content, item.fileURL == nil {
                library.closePreview(animated: false)
                return
            }
            if !item.isAvailable(in: store)
                || item.download.map({ store.currentPreviewURL($0) == nil }) == true
            {
                library.closePreview(animated: false)
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
