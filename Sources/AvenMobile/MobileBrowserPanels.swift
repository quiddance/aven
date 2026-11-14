#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI

    struct MobileCommandBar: View {
        let space: AvenSpace
        let submit: (String) -> Bool
        let select: (UUID) -> Void
        let error: () -> String?
        let dismiss: () -> Void
        @State private var text: String
        @State private var validation: String?
        @FocusState private var focused: Bool

        init(
            space: AvenSpace, initialText: String, submit: @escaping (String) -> Bool,
            select: @escaping (UUID) -> Void, error: @escaping () -> String?, dismiss: @escaping () -> Void
        ) {
            self.space = space
            self.submit = submit
            self.select = select
            self.error = error
            self.dismiss = dismiss
            _text = State(initialValue: initialText)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    TextField("Search or enter a URL", text: $text)
                        .focused($focused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.webSearch)
                        .submitLabel(.go)
                        .onSubmit(go)
                        .onChange(of: text) { validation = nil }
                    Button("Go", action: go).accessibilityIdentifier("Submit Address").disabled(
                        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                }
                if let validation {
                    Text(validation).font(.footnote).foregroundStyle(.red)
                }
                ScrollView {
                    ForEach(CommandBarResult.openTabs(matching: text, in: space, excluding: space.selectedTabID)) {
                        tab in
                        Button {
                            select(tab.id)
                            dismiss()
                        } label: {
                            Label(tab.displayTitle, systemImage: "rectangle.on.rectangle")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                }
            }
            .padding()
            .presentationDetents([.medium, .large])
            .task { focused = true }
        }

        private func go() {
            if submit(text) { dismiss() } else { validation = error() }
        }
    }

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
