import AppKit
import AvenKit
import Quartz
import SwiftUI

struct DownloadPreview: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    let item: DownloadRecord
    let previewID: String

    var body: some View {
        let url = store.currentPreviewURL(item)
        Group {
            if let url {
                if item.isPDF {
                    PDFDownloadPreview(store: store, item: item, previewID: previewID)
                } else {
                    FilePreview(url: url).id(url)
                        .accessibilityLabel("Preview of \(item.name)")
                }
            }
        }
        .task(id: url) {
            if url == nil, store.mediaLibrary.preview?.id == previewID {
                store.mediaLibrary.closePreview(animated: false)
            }
        }
    }
}

struct FilePreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.identifier = NSUserInterfaceItemIdentifier("AvenFilePreview")
        view.autostarts = false
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: QLPreviewView, context: Context) -> CGSize? {
        CGSize(width: max(0, proposal.width ?? 0), height: max(0, proposal.height ?? 0))
    }
}
