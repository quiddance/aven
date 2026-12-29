import AppKit
import AvenCore
import AvenKit
import SwiftUI

enum FeedbackTransport {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 25
        return config
    }

    static func send(_ body: Data) async -> (Int?, Data) {
        let session = URLSession(configuration: configuration(), delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: PublicFeedback.endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Aven Feedback", forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            guard status == 201 else { return (status, Data()) }
            var result = Data()
            for try await byte in bytes {
                guard result.count < 1024 else { return (nil, Data()) }
                result.append(byte)
            }
            return (status, result)
        } catch {
            return (nil, Data())
        }
    }
}

@MainActor
struct FeedbackSheet: View {
    @ObservedObject var store: AvenStore
    let close: () -> Void
    @State private var report: PublicFeedback
    @FocusState private var titleFocused: Bool

    init(store: AvenStore, initial: PublicFeedback? = nil, close: @escaping () -> Void) {
        self.store = store
        self.close = close
        let version =
            store.engine == nil
            ? nil : Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        _report = State(initialValue: initial ?? PublicFeedback(version: version, platform: .macos))
    }

    static func available(_ store: AvenStore) -> Bool {
        PublicFeedback.available(privateWindow: store.isPrivate, protectedSpace: store.space.protection != nil)
    }

    static func present(in parent: NSWindow?, store: AvenStore) {
        guard available(store), let parent, parent.attachedSheet == nil else { return }
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Send Feedback"
        panel.isReleasedWhenClosed = false
        let view = FeedbackSheet(store: store) { [weak parent, weak panel] in
            if let panel { parent?.endSheet(panel) }
        }
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        parent.beginSheet(panel) { _ in
            panel.orderOut(nil)
            panel.contentView = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if case .published(let url) = report.state {
                Text("Your issue is public on GitHub.").font(.headline)
                Text(url.absoluteString).textSelection(.enabled)
                HStack {
                    Button("Copy Link") { store.copyLink(url.absoluteString) }
                    Spacer()
                    Button("Done", action: close).keyboardShortcut(.cancelAction)
                    Button("View Issue") { open(url) }.buttonStyle(.borderedProminent)
                        .disabled(!Self.available(store))
                }
            } else {
                fields.disabled(report.state == .sending || !Self.available(store))
                VStack(alignment: .leading) { status }.font(.callout).frame(minHeight: 18)
                HStack {
                    Button("Report a security issue privately") { open(PublicFeedback.security) }
                        .buttonStyle(.link).disabled(report.state == .sending || !Self.available(store))
                    Spacer()
                    Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(report.state == .sending)
                    Button("Publish on GitHub", action: publish)
                        .buttonStyle(.borderedProminent)
                        .disabled(!report.canPublish || !Self.available(store))
                }
            }
        }
        .padding(22).frame(width: 510)
        .onAppear { titleFocused = true }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Feedback type", selection: $report.kind) {
                Text("Bug").tag(PublicFeedback.Kind.bug)
                Text("Suggestion").tag(PublicFeedback.Kind.suggestion)
            }.pickerStyle(.segmented).labelsHidden()
            TextField("Title", text: $report.title).focused($titleFocused)
                .accessibilityLabel("Issue title")
            Text(
                report.kind == .bug
                    ? "What happened? Include steps and what you expected." : "What would you like Aven to do?"
            )
            .font(.callout)
            TextEditor(text: $report.details)
                .font(.body).frame(height: 116).padding(5)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                .accessibilityLabel("Details")
            HStack {
                Text("Aven \(report.version) · macOS")
                Spacer()
                Text("\(report.details.utf16.count) / \(PublicFeedback.detailLimit)")
            }.font(.caption).foregroundStyle(.secondary)
            Divider()
            Text(
                "Aven’s bot will post your text, Aven version and platform to quiddance/aven. No sign-in required. Leave out personal details and private links."
            )
            .fixedSize(horizontal: false, vertical: true)
            Toggle("I agree to make this a public issue on GitHub.", isOn: $report.consent)
                .toggleStyle(.checkbox).disabled(!report.valid || report.state == .uncertain)
        }
    }

    @ViewBuilder private var status: some View {
        if !Self.available(store) {
            Text("Feedback is unavailable in private browsing.")
        } else if report.state == .sending {
            HStack {
                ProgressView().controlSize(.small); Text("Publishing…")
            }
        } else if report.state == .uncertain {
            Button("Delivery unconfirmed. Check GitHub before sending again.") {
                open(PublicFeedback.issues, keepDraft: true)
            }
            .buttonStyle(.link)
        } else if report.title.utf16.count > PublicFeedback.titleLimit {
            Text("Shorten the title to \(PublicFeedback.titleLimit) characters.")
        } else if report.details.utf16.count > PublicFeedback.detailLimit {
            Text("Shorten the details to \(PublicFeedback.detailLimit) characters.")
        } else if report.state == .invalid || (!report.valid && !report.title.isEmpty && !report.details.isEmpty) {
            Text("Check the title and details for empty or unsupported text.")
        } else if report.state == .limited {
            Text("Too many reports. Try again later.")
        } else if report.state == .unavailable {
            Text("Feedback is unavailable right now. Try again later.")
        }
    }

    private func open(_ url: URL, keepDraft: Bool = false) {
        guard Self.available(store) else { return }
        if !keepDraft { close() }
        if store.engine == nil || keepDraft {
            NSWorkspace.shared.open(url)
        } else {
            store.openURL(url, inSpace: store.space.id)
            store.focusBrowser()
        }
    }

    private func publish() {
        guard Self.available(store), let data = report.begin() else { return }
        Task { @MainActor in
            let (status, body) = await FeedbackTransport.send(data)
            report.finish(status: status, body: body)
        }
    }
}
