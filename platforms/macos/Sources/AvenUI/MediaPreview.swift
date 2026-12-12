import AppKit
import AvenKit
import SwiftUI

struct MediaPreview: View {
    @ObservedObject var store: AvenStore
    @ObservedObject private var library: MediaLibrary
    @ObservedObject private var clipboard: ClipboardHistory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var origin: CGPoint?
    @State private var resolvedItemID: String?
    @FocusState private var closeFocused: Bool
    init(store: AvenStore) { self.store = store; library = store.mediaLibrary; clipboard = store.clipboard }
    var body: some View {
        let presented = library.preview != nil
        GeometryReader { geometry in
            let layout = QuickViewLayout(area: geometry.size)
            let visible =
                presented
                && (reduceMotion || library.previewOpeningScreenPoint == nil || resolvedItemID == library.preview?.id)
            let point = layout.origin(origin)
            ZStack {
                if let item = library.preview, visible {
                    Color.black.opacity(0.45).contentShape(Rectangle()).onTapGesture { library.closePreview() }
                        .transition(.opacity)
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Button {
                                library.closePreview()
                            } label: {
                                Image(avenSymbol: "xmark").frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain).focused($closeFocused).help("Close Preview (Esc)").accessibilityLabel(
                                "Close Media Preview")
                            Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 0)
                            if item.fileURL != nil {
                                Button("Open in Default App", avenSymbol: "arrow.up.right.square") {
                                    guard let current = item.fileURL else {
                                        library.closePreview(animated: false); return
                                    }
                                    NSWorkspace.shared.open(current)
                                }
                                .buttonStyle(.bordered)
                            }
                        }.padding(.horizontal, 14).frame(height: 48)
                        Divider()
                        Group {
                            switch item.content {
                            case .image(let bytes):
                                if let image = NSImage(data: bytes) {
                                    Image(nsImage: image).resizable().scaledToFit().padding(16)
                                }
                            case .file:
                                if let url = item.fileURL {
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
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.frame(width: layout.preview.width, height: layout.preview.height)
                        .background(.background, in: RoundedRectangle(cornerRadius: 12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.25), radius: 22, x: 0, y: 10)
                        .accessibilityElement(children: .contain).accessibilityLabel("Media Preview")
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity
                                    .combined(with: .scale(scale: QuickViewLayout.originScale))
                                    .combined(with: .offset(x: point.x - layout.center.x, y: point.y - layout.center.y))
                        )
                        .onAppear { closeFocused = true }
                        .onExitCommand { library.closePreview() }
                        .task(id: "\(item.id)-\(item.expiresAt?.timeIntervalSince1970 ?? 0)") {
                            while !Task.isCancelled {
                                if item.expiresAt.map({ $0 <= Date() }) == true {
                                    library.closePreview(animated: false); return
                                }
                                if case .file = item.content, item.fileURL == nil {
                                    library.closePreview(animated: false); return
                                }
                                try? await Task.sleep(for: .seconds(1))
                            }
                        }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background(
                QuickViewOrigin(screenPoint: library.previewOpeningScreenPoint) { point in
                    if origin != point { origin = point }
                    if let item = library.preview, library.previewOpeningScreenPoint == nil || point != nil {
                        resolvedItemID = item.id
                    }
                }
            )
            .animation(
                reduceMotion || (!presented && !library.previewDismissalAnimated) ? nil : QuickViewLayout.animation,
                value: visible
            )
        }
        .allowsHitTesting(presented).accessibilityHidden(!presented)
        .onChange(of: clipboard.entries) {
            if let id = library.previewClipboardID {
                if let entry = clipboard.visible(in: store).first(where: { $0.id == id }) {
                    if library.preview?.clipboardID == id { library.preview = MediaItem(clipboard: entry) }
                } else {
                    library.closePreview(animated: false)
                }
            }
        }
        .onChange(of: presented) {
            if !presented {
                resolvedItemID = nil
                if store.browsingContentVisible { store.selectedPage?.focus() }
            }
        }
    }
}
