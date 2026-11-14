#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI

    struct MobileReader: View {
        let article: ReaderArticle
        let dismiss: () -> Void

        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(article.title).font(.largeTitle).accessibilityAddTraits(.isHeader)
                        ForEach(article.blocks.indices, id: \.self) { index in
                            let block = article.blocks[index]
                            Text(block.text)
                                .font(block.isHeading ? Font.title2.bold() : Font.body)
                                .accessibilityAddTraits(block.isHeading ? .isHeader : [])
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding()
                }
                .navigationTitle("Reader")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done", action: dismiss) }
            }
        }
    }

    struct MobileDownloads: View {
        @ObservedObject var downloads: WebKitDownloads

        var body: some View {
            List(downloads.items) { item in
                VStack(alignment: .leading) {
                    Text(item.name)
                    switch item.state {
                    case .transferring:
                        ProgressView().accessibilityLabel("Downloading")
                        Button("Cancel Download") { downloads.cancel(item.id) }
                    case .complete(let file): ShareLink("Share File", item: file)
                    case .failed(let error): Text(error).foregroundStyle(.secondary)
                    case .cancelled: Text("Cancelled").foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if downloads.items.isEmpty { ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle") }
            }
        }
    }

    struct MobilePageDialog: UIViewControllerRepresentable {
        let request: WebKitDialog
        let finish: (String?) -> Void

        func makeUIViewController(context: Context) -> Presenter {
            Presenter(request: request, finish: finish)
        }

        func updateUIViewController(_ controller: Presenter, context: Context) {}

        static func dismantleUIViewController(_ controller: Presenter, coordinator: ()) {
            controller.dismiss(animated: false)
        }

        final class Presenter: UIViewController {
            let request: WebKitDialog
            let finish: (String?) -> Void
            private var shown = false

            init(request: WebKitDialog, finish: @escaping (String?) -> Void) {
                self.request = request
                self.finish = finish
                super.init(nibName: nil, bundle: nil)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { nil }

            override func viewDidAppear(_ animated: Bool) {
                super.viewDidAppear(animated)
                guard !shown else { return }
                shown = true
                let panel = UIAlertController(title: request.origin, message: request.message, preferredStyle: .alert)
                switch request.kind {
                case .notice: break
                case .confirmation:
                    panel.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [finish] _ in finish(nil) })
                case .text(let text):
                    panel.addTextField { $0.text = text }
                    panel.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [finish] _ in finish(nil) })
                }
                panel.addAction(
                    UIAlertAction(title: "OK", style: .default) { [weak panel, finish] _ in
                        finish(panel?.textFields?.first?.text ?? "")
                    })
                present(panel, animated: true)
            }
        }
    }
#endif
