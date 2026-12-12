#if os(iOS)
    import AvenWebKit
    import SwiftUI
    import UniformTypeIdentifiers
    import WebKit

    struct MobileConnectionDetails: View {
        let connection: WebKitConnection
        let close: () -> Void

        var body: some View {
            NavigationStack {
                List {
                    Section {
                        Label(connection.title, systemImage: symbol)
                            .foregroundStyle(tint)
                        if let origin = connection.url?.host() {
                            LabeledContent("Website", value: origin)
                        }
                        if connection.insecure {
                            Text("Avoid entering passwords or other sensitive information on this page.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !connection.certificates.isEmpty {
                        Section("Certificate Chain") {
                            ForEach(connection.certificates.indices, id: \.self) { index in
                                LabeledContent(
                                    index == 0 ? "Website Certificate" : "Certificate Authority",
                                    value: connection.certificates[index])
                            }
                        }
                    }
                }
                .navigationTitle("Connection")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done", action: close) }
            }
        }

        private var symbol: String {
            if connection.insecure { return "lock.open.fill" }
            return connection.security == .secure ? "lock.fill" : "info.circle"
        }

        private var tint: Color {
            if connection.insecure { return .red }
            return connection.security == .secure ? .green : .secondary
        }
    }

    struct MobilePagePermission: UIViewControllerRepresentable {
        let request: WebKitMediaPermission
        let finish: (Bool) -> Void

        func makeUIViewController(context: Context) -> Presenter {
            Presenter(request: request, finish: finish)
        }

        func updateUIViewController(_ controller: Presenter, context: Context) {}

        static func dismantleUIViewController(_ controller: Presenter, coordinator: ()) {
            controller.dismiss(animated: false)
        }

        final class Presenter: UIViewController {
            let request: WebKitMediaPermission
            let finish: (Bool) -> Void
            private var shown = false

            init(request: WebKitMediaPermission, finish: @escaping (Bool) -> Void) {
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
                let embedding = request.embeddingOrigin.map { "\nEmbedded in \($0)." } ?? ""
                let panel = UIAlertController(
                    title: request.origin, message: "Allow this website to use your \(request.device)?\(embedding)",
                    preferredStyle: .alert)
                panel.addAction(UIAlertAction(title: "Block", style: .cancel) { [finish] _ in finish(false) })
                panel.addAction(UIAlertAction(title: "Allow", style: .default) { [finish] _ in finish(true) })
                present(panel, animated: true)
            }
        }
    }

    struct MobilePageExport: FileDocument {
        enum Kind {
            case pdf, archive, screenshot
            var contentType: UTType {
                switch self {
                case .pdf: return .pdf
                case .archive: return .webArchive
                case .screenshot: return .png
                }
            }

            @MainActor
            func data(from view: WKWebView) async throws -> Data {
                switch self {
                case .pdf: return try await view.pdf()
                case .archive:
                    return try await withCheckedThrowingContinuation { continuation in
                        view.createWebArchiveData { continuation.resume(with: $0) }
                    }
                case .screenshot:
                    let image = try await view.takeSnapshot(configuration: nil)
                    guard let data = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
                    return data
                }
            }
        }

        static let readableContentTypes: [UTType] = [.pdf, .webArchive, .png]
        let data: Data
        var contentType: UTType = .data
        var defaultName = "Web Page"

        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
            self.data = data
        }

        @MainActor
        init(kind: Kind, view: WKWebView) async throws {
            let title = view.title ?? view.url?.host() ?? "Web Page"
            defaultName = Self.filename(title)
            contentType = kind.contentType
            data = try await kind.data(from: view)
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }

        static func filename(_ title: String) -> String {
            let safe = title.components(
                separatedBy: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
            )
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if safe.isEmpty || safe.hasPrefix(".") { return "Web Page" }
            return String(safe.prefix(80))
        }
    }

    @MainActor
    func printMobilePage(_ view: WKWebView, animated: Bool, finish: @escaping (Error?) -> Void) {
        guard view.window != nil, UIPrintInteractionController.isPrintingAvailable else {
            finish(CocoaError(.featureUnsupported))
            return
        }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = MobilePageExport.filename(view.title ?? "Web Page")
        info.outputType = .general
        controller.printInfo = info
        controller.printFormatter = view.viewPrintFormatter()
        let completion: UIPrintInteractionController.CompletionHandler = { controller, _, error in
            controller.printFormatter = nil
            finish(error)
        }
        let shown: Bool
        if view.traitCollection.userInterfaceIdiom == .pad {
            let bounds = view.bounds
            let anchor = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
            shown = controller.present(from: anchor, in: view, animated: animated, completionHandler: completion)
        } else {
            shown = controller.present(animated: animated, completionHandler: completion)
        }
        if !shown {
            controller.printFormatter = nil
            finish(CocoaError(.featureUnsupported))
        }
    }
#endif
