import AppKit
import AvenKit
import Quartz
import SwiftUI

struct DownloadPreview: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    let media: Bool
    var body: some View {
        VStack(spacing: 0) {
            if let item = downloads.selection, store.isProfileAccessible(item.profile),
                item.isPDF, let url = item.previewURL
            {
                PDFDownloadPreview(store: store, item: item)
                    .id([item.id, item.profile.uuidString, url.path, item.fileIdentity ?? ""])
            } else if let item = downloads.selection, store.isProfileAccessible(item.profile) {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable().scaledToFit().frame(
                        width: 20, height: 24)
                    Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    if item.previewURL != nil {
                        Button {
                            store.downloadAction("reveal", item: item)
                        } label: {
                            Image(avenSymbol: "magnifyingglass")
                        }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Show in Finder").accessibilityLabel(
                            "Show Previewed File in Finder")
                    }
                }.padding(.horizontal, 16).frame(height: 48)
                Divider()
                switch item.presentation.preview(verifiedURL: item.previewURL) {
                case .file(let url):
                    FilePreview(url: url).id(url).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("Preview of \(item.name)")
                case .blocked:
                    AvenUnavailableView(
                        "Preview Unavailable", avenSymbol: "exclamationmark.shield",
                        description: Text("Chromium blocked this download."))
                case .progress(let paused):
                    VStack(spacing: 12) {
                        ProgressView(value: item.progress).frame(maxWidth: 200)
                        Text(paused ? "Download paused" : "Downloading…").foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                case .missing:
                    AvenUnavailableView(
                        "Preview Unavailable", avenSymbol: "doc",
                        description: Text("This file is no longer available."))
                case .incomplete:
                    AvenUnavailableView(
                        "Preview Unavailable", avenSymbol: "doc",
                        description: Text("The download has not completed."))
                }
            } else {
                AvenUnavailableView(
                    media ? "Select Media" : "Select a Download",
                    avenSymbol: media ? "photo.on.rectangle" : "doc.viewfinder",
                    description: Text("Choose an item to preview it here."))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
