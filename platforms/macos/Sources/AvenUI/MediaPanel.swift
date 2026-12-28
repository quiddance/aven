import AppKit
import AvenKit
import SwiftUI
import UniformTypeIdentifiers

struct MediaPanel: View {
    @ObservedObject var store: AvenStore
    @ObservedObject private var clipboard: ClipboardHistory
    @ObservedObject private var library: MediaLibrary
    @ObservedObject private var downloads: DownloadStore
    let query: String
    init(store: AvenStore, query: String) {
        self.query = query
        self.store = store; clipboard = store.clipboard; library = store.mediaLibrary; downloads = store.downloads
    }
    private var clips: [MediaItem] { clipboard.visible(in: store).map(MediaItem.init).filter { $0.matches(query) } }
    private var files: [MediaItem] {
        let indexed = downloads.media.compactMap {
            $0.previewURL.flatMap { MediaItem.file($0, source: "Aven Downloads") }
        }
        var paths = Set<String>()
        return (indexed + library.files).filter { paths.insert($0.id).inserted && $0.matches(query) }
            .sorted { $0.date > $1.date }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Clipboard").font(.headline)
                    Spacer()
                    Menu {
                        Toggle("Pause Clipboard History", isOn: $clipboard.paused)
                        Button("Clear Clipboard History") { clipboard.clear() }.disabled(clipboard.entries.isEmpty)
                    } label: {
                        Image(avenSymbol: "ellipsis").frame(width: 28, height: 28)
                    }
                    .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().help(
                        "Clipboard History Options")
                    .accessibilityLabel("Clipboard History Options")
                }
                Text(
                    store.isPrivate
                        ? "Clipboard history is unavailable in private windows."
                        : "This session only. Temporary items disappear after 2 minutes."
                )
                .font(.caption).foregroundStyle(Color.primary.opacity(0.7))
                if clipboard.paused {
                    Text("Clipboard history is paused.").font(.caption).foregroundStyle(Color.primary.opacity(0.7))
                }
                if clips.isEmpty {
                    Text(query.isEmpty ? "Copy text, images or files to see them here." : "No clipboard matches.")
                        .font(.callout).foregroundStyle(Color.primary.opacity(0.7)).padding(.vertical, 12)
                }
                ForEach(clips) { item in
                    ClipboardRow(item: item, paste: { paste(item) }, preview: { preview(item) })
                        .onDrag { drag(item) }
                        .contextMenu {
                            if item.kind == .text {
                                Button("Paste into Page") { paste(item) }
                            } else {
                                Button("Preview") { preview(item) }
                            }
                            Button("Remove from History") { if let id = item.clipboardID { clipboard.remove(id) } }
                        }
                }
                HStack {
                    Text("Recent Files").font(.headline)
                    Spacer()
                    if library.loading { ProgressView().controlSize(.small) }
                    Button {
                        Task { await library.refresh() }
                    } label: {
                        Image(avenSymbol: "arrow.clockwise").frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain).disabled(library.loading).help("Refresh Media Folders")
                    .accessibilityLabel("Refresh Media Folders")
                    .accessibilityValue(Text(library.scanStatus))
                }.padding(.top, 16)
                Text("Pictures, Movies, Music, Desktop & Downloads")
                    .font(.caption).foregroundStyle(Color.primary.opacity(0.7))
                if !library.loading, let notice = library.notice {
                    Text(notice).font(.caption).foregroundStyle(Color.primary.opacity(0.7))
                }
                if files.isEmpty && !library.loading {
                    let incomplete = library.notice != nil
                    AvenUnavailableView(
                        incomplete
                            ? (query.isEmpty ? "No Available Media" : "No Matches in Available Files")
                            : (query.isEmpty ? "No Media Files" : "No Matching Files"),
                        avenSymbol: "photo.on.rectangle",
                        description: Text(
                            incomplete
                                ? "Check the scan details above, then refresh."
                                : query.isEmpty
                                    ? "Images, video and audio from your folders appear here." : "Try another filename."
                        )
                    )
                    .controlSize(.small).padding(.vertical, 16)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 12) {
                    ForEach(files) { item in
                        Button {
                            preview(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomTrailing) {
                                    DownloadThumbnail(url: item.fileURL).id(item.content).frame(height: 94).frame(
                                        maxWidth: .infinity)
                                    if item.kind == .audio || item.kind == .video {
                                        Image(avenSymbol: 
                                            item.kind == .video ? "play.circle.fill" : "waveform.circle.fill", size: 22
                                        )
                                            .foregroundStyle(.white).background(.black.opacity(0.7), in: Circle()).padding(6)
                                    }
                                }.background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                                    .clipped()
                                Text(item.title).font(.system(size: 11, weight: .medium)).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help(item.title).accessibilityLabel("Preview \(item.title)")
                            .onDrag { drag(item) }
                    }
                }
            }.padding(.horizontal, 12).padding(.bottom, 20)
        }.scrollIndicators(.hidden)
            .task {
                clipboard.capture()
                while !Task.isCancelled {
                    await library.refresh()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
    }
    private func paste(_ item: MediaItem) {
        guard let text = item.text, item.isAvailable(in: store) else { return }
        Task { await store.pasteMediaText(text) }
    }
    private func preview(_ item: MediaItem) {
        guard item.isAvailable(in: store) else { return }
        let pointer =
            NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp, .rightMouseUp].contains($0.type) } ?? false
        library.openPreview(item, screenPoint: pointer ? NSEvent.mouseLocation : nil)
    }
    private func drag(_ item: MediaItem) -> NSItemProvider {
        guard item.isAvailable(in: store) else { return NSItemProvider() }
        if let text = item.text { return NSItemProvider(object: text as NSString) }
        let url: URL?
        if case .image = item.content { url = clipboard.exportClipboardImage(item) } else { url = item.fileURL }
        guard let url else {
            store.showToast("This file is no longer available.", symbol: "doc"); return NSItemProvider()
        }
        return NSItemProvider(contentsOf: url) ?? NSItemProvider()
    }
}

private struct ClipboardRow: View {
    let item: MediaItem
    let paste: () -> Void
    let preview: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch item.content {
                case .text:
                    Image(avenSymbol: item.temporary ? "clock.badge.exclamationmark" : "text.alignleft", size: 18)
                case .image(let data):
                    if let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit() }
                case .file: DownloadThumbnail(url: item.fileURL)
                }
            }.frame(width: 42, height: 42).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(item.kind == .text ? 3 : 2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    if item.temporary { Text("Temporary").fontWeight(.medium) }
                    Text(item.date, style: .relative)
                }.font(.caption2).foregroundStyle(Color.primary.opacity(0.7))
            }
            Spacer(minLength: 0)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
            .onTapGesture(count: 2) { if item.kind == .text { paste() } }
            .onTapGesture { if item.kind != .text { preview() } }
            .focusable().onKeyPress(.return) {
                if item.kind == .text { paste() } else { preview() }; return .handled
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityAction(named: item.kind == .text ? "Paste into Page" : "Preview") {
                if item.kind == .text { paste() } else { preview() }
            }
            .help(item.kind == .text ? "Double-click or press Return to paste into the focused page input" : "Preview")
    }
}
