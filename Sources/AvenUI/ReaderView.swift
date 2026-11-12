import AvenKit
import SwiftUI
import Translation

struct ReaderView: View {
    static let toolbarHeight: CGFloat = 34
    static let columnWidth: CGFloat = 680
    static let columnPadding: CGFloat = 28

    static func columnInset(in width: CGFloat) -> CGFloat {
        max(columnPadding, (width - columnWidth) / 2)
    }

    let article: ReaderArticle
    let topInset: CGFloat
    let sourceInset: CGFloat
    let close: () -> Void
    @State private var translated: [String]?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: article.sourceURL.host ?? "Reader Mode")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, sourceInset)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
                if #available(macOS 15, *) {
                    ReaderTranslation(article: article, translated: $translated)
                }
                Button("Exit Reader", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(AvenButtonStyle(layout: .icon(26)))
                    .help("Exit Reader")
            }
            .font(.system(size: 12, weight: .medium))
            .frame(maxWidth: Self.columnWidth)
            .padding(.horizontal, Self.columnPadding)
            .frame(height: Self.toolbarHeight)
            .frame(maxWidth: .infinity)
            .padding(.top, topInset)
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    Text(verbatim: translated?.first ?? article.title)
                        .font(.system(size: 38, weight: .bold, design: .serif))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(article.blocks.enumerated()), id: \.offset) { index, block in
                        Text(verbatim: translated?[index + 1] ?? block.text)
                            .font(
                                .system(
                                    size: block.isHeading ? 23 : 19,
                                    weight: block.isHeading ? .semibold : .regular, design: .serif)
                            )
                            .lineSpacing(6)
                            .accessibilityAddTraits(block.isHeading ? .isHeader : [])
                    }
                }
                .frame(maxWidth: Self.columnWidth, alignment: .leading)
                .padding(.horizontal, Self.columnPadding)
                .padding(.top, 10)
                .padding(.bottom, 34)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: BrowserShape.cornerRadius))
    }
}

@available(macOS 15, *)
private struct ReaderTranslation: View {
    let article: ReaderArticle
    @Binding var translated: [String]?
    @State private var languages = [Locale.Language]()
    @State private var configuration: TranslationSession.Configuration?
    @State private var working = false
    @State private var failed = false
    @State private var request: TranslationRequest?

    var body: some View {
        HStack(spacing: 8) {
            if working { ProgressView().controlSize(.small).accessibilityLabel("Translating article") }
            if translated != nil {
                Button("Show Original") {
                    translated = nil
                    configuration = nil
                    request = nil
                    working = false
                }.buttonStyle(AvenButtonStyle())
            }
            Menu("Translate", systemImage: "character.bubble") {
                ForEach(languages, id: \.self) { language in
                    let id = language.minimalIdentifier
                    Button(Locale.current.localizedString(forIdentifier: id) ?? id) {
                        failed = false
                        request = TranslationRequest(article: article, language: id)
                        let next = TranslationSession.Configuration(target: language)
                        if next == configuration { configuration?.invalidate() } else { configuration = next }
                        working = true
                    }
                }
            }
            .fixedSize()
            .disabled(working || languages.isEmpty)
            .help("Translate this article on your Mac")
        }
        .task {
            languages = await LanguageAvailability().supportedLanguages.sorted {
                let left = Locale.current.localizedString(forIdentifier: $0.minimalIdentifier) ?? $0.minimalIdentifier
                let right = Locale.current.localizedString(forIdentifier: $1.minimalIdentifier) ?? $1.minimalIdentifier
                return left.localizedStandardCompare(right) == .orderedAscending
            }
        }
        .translationTask(configuration) { session in
            guard let request else { return }
            defer { if request.matches(self.request, article: article) { working = false } }
            do {
                let strings = [article.title] + article.blocks.map(\.text)
                let requests = strings.enumerated().map { index, text in
                    TranslationSession.Request(sourceText: text, clientIdentifier: String(index))
                }
                let responses = try await session.translations(from: requests)
                if !Task.isCancelled, request.matches(self.request, article: article) {
                    translated = TranslationRequest.applying(
                        responses.map { ($0.clientIdentifier, $0.targetText) }, to: strings)
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled, request.matches(self.request, article: article) { failed = true }
            }
        }
        .onDisappear {
            request = nil; working = false
        }
        .alert("Couldn’t translate this article", isPresented: $failed) {
            Button("OK") {}
        } message: {
            Text("Try another language or check the language downloads in macOS.")
        }
    }
}
