import AvenBridge
import AvenKit
import SwiftUI

struct PDFDownloadPreview: View {
    let store: AvenStore
    let item: DownloadRecord
    let previewID: String
    @State private var preview: AVPDFPreview?
    @State private var failure: String?

    var body: some View {
        ZStack {
            if let failure {
                VStack(spacing: 12) {
                    Text(failure).foregroundStyle(.secondary)
                    if isCurrent { Button("Reveal in Finder", action: reveal) }
                }
                .multilineTextAlignment(.center)
                .padding()
            } else if let preview {
                VStack(spacing: 0) {
                    PDFToolbar(controller: preview.pdfController, downloaded: true)
                    PDFSurface(preview: preview)
                }
            } else {
                ProgressView("Opening PDF…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            do {
                let data = try await item.pdfPreviewData()
                guard !Task.isCancelled else { return }
                guard isCurrent else {
                    failure = "This download is no longer available."
                    return
                }
                failure = nil
                preview = store.engine?.previewPDF?(
                    data, name: item.name, profile: item.profile.uuidString,
                    reveal: reveal, failed: { failure = "Couldn’t display this PDF." })
                if let preview {
                    store.setDownloadPDFController(preview.pdfController, previewID: previewID)
                } else {
                    failure = "PDF viewer unavailable."
                }
            } catch {
                if !Task.isCancelled {
                    failure =
                        (error as? CocoaError)?.code == .fileReadTooLarge
                        ? "This PDF is too large to preview." : "Couldn’t open this PDF."
                }
            }
        }
        .onDisappear {
            if store.downloadPDFController === preview?.pdfController {
                store.setDownloadPDFController(nil, previewID: previewID)
            }
            preview?.close()
            preview = nil
        }
    }

    private var isCurrent: Bool {
        store.mediaLibrary.preview?.id == previewID && store.currentPreviewURL(item) != nil
    }

    private func reveal() {
        guard isCurrent else { return }
        store.downloadAction("reveal", item: item)
    }
}

private struct PDFSurface: NSViewRepresentable {
    let preview: AVPDFPreview

    func makeNSView(context: Context) -> NSView {
        preview.nativeView
    }

    func updateNSView(_ view: NSView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}
