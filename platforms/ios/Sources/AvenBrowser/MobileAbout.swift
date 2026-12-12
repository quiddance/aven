#if os(iOS)
    import AvenCore
    import SwiftUI

    enum MobileAboutPage: Hashable {
        case overview, acknowledgments, filterLicense, releaseNotes

        var title: String {
            switch self {
            case .overview: "About Aven"
            case .acknowledgments: "Open Source Acknowledgments"
            case .filterLicense: "Filter List License"
            case .releaseNotes: "What’s New"
            }
        }
    }

    struct MobileAbout: View {
        let page: MobileAboutPage

        private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        private static let icon = Bundle.main.url(forResource: "ivory", withExtension: "png")
            .flatMap { UIImage(contentsOfFile: $0.path) }
        private static let release: BrowserReleaseNotes? = {
            guard let url = Bundle.main.url(forResource: "MobileReleaseNotes", withExtension: "json"),
                let data = try? Data(contentsOf: url)
            else { return nil }
            return BrowserUpdateReceipt.installedRelease(data, version: version)
        }()

        var body: some View {
            Group {
                switch page {
                case .overview: overview
                case .acknowledgments: acknowledgments
                case .filterLicense: filterLicense
                case .releaseNotes:
                    if let release = Self.release {
                        MobileReleaseNotes(release: release)
                    } else {
                        ContentUnavailableView(
                            "No Release Notes", systemImage: "note.text",
                            description: Text("This build doesn’t include release notes.")
                        )
                    }
                }
            }
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
        }

        private var overview: some View {
            List {
                Section {
                    VStack(spacing: 12) {
                        if let icon = Self.icon {
                            Image(uiImage: icon)
                                .resizable().interpolation(.high).scaledToFit()
                                .frame(width: 80, height: 80)
                                .clipShape(.rect(cornerRadius: 18))
                                .accessibilityHidden(true)
                        }
                        Text("Aven").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text("Copyright © 2026 Aven LLC. All rights reserved.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                Section {
                    LabeledContent("Version", value: Self.version ?? "Development")
                        .accessibilityIdentifier("about-version")
                    if let build = Self.build {
                        LabeledContent("Build", value: build)
                            .accessibilityIdentifier("about-build")
                    }
                    LabeledContent("Browser Engine", value: "WebKit")
                        .accessibilityIdentifier("about-engine")
                    LabeledContent("System", value: systemVersion)
                        .accessibilityIdentifier("about-system")
                }
                Section {
                    aboutLink(.releaseNotes, symbol: "sparkles")
                    aboutLink(.acknowledgments, symbol: "doc.text")
                }
            }
        }

        private var systemVersion: String {
            let system = UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
            return "\(system) \(UIDevice.current.systemVersion)"
        }

        private var acknowledgments: some View {
            List {
                Section("WebKit and Apple Frameworks") {
                    Text("WebKit provides the browser engine. Apple supplies WebKit and the native system frameworks.")
                    Link("WebKit Project", destination: URL(string: "https://webkit.org/")!)
                    Link("WebKit Licensing", destination: URL(string: "https://webkit.org/licensing-webkit/")!)
                }
                Section("EasyList and EasyPrivacy") {
                    Text("Content blocking uses filter lists by The EasyList authors under CC BY-SA 3.0.")
                    aboutLink(.filterLicense, symbol: "doc.plaintext")
                    Link("The EasyList Authors", destination: URL(string: "https://easylist.to/")!)
                }
                Section("Swift") {
                    Text("Swift uses the Apache License 2.0 with Runtime Library Exception.")
                    Link("Swift License", destination: URL(string: "https://www.swift.org/LICENSE.txt")!)
                }
                Section("SQLite") {
                    Text(
                        "Aven uses SQLite for local browsing history. The SQLite authors dedicate it to the public domain."
                    )
                    Link(
                        "SQLite Public Domain Dedication",
                        destination: URL(string: "https://sqlite.org/copyright.html")!)
                }
            }
        }

        @ViewBuilder private var filterLicense: some View {
            if let url = Bundle.main.url(
                forResource: "LICENSE-CC-BY-SA-3.0", withExtension: nil, subdirectory: "lists"),
                let license = try? String(contentsOf: url, encoding: .utf8)
            {
                ScrollView {
                    Text(license)
                        .textSelection(.enabled)
                        .frame(maxWidth: 650, alignment: .leading)
                        .padding()
                }
                .accessibilityIdentifier("about-filter-license-text")
            } else {
                ContentUnavailableView("License Unavailable", systemImage: "doc.text")
            }
        }

        private func aboutLink(_ page: MobileAboutPage, symbol: String) -> some View {
            NavigationLink(value: page) { Label(page.title, systemImage: symbol) }
        }
    }

    private struct MobileReleaseNotes: View {
        let release: BrowserReleaseNotes

        var body: some View {
            let notes = ReleaseNotesLayout(markdown: release.markdown)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Aven \(release.version)").font(.subheadline).foregroundStyle(.secondary)
                    richText(notes.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    if let intro = notes.intro { richText(intro) }
                    ForEach(notes.sections.indices, id: \.self) { index in
                        let section = notes.sections[index]
                        if let title = section.title {
                            richText(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.blocks.indices, id: \.self) { blockIndex in
                            block(section.blocks[blockIndex])
                        }
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: 650, alignment: .leading)
                .padding()
            }
        }

        @ViewBuilder private func block(_ block: ReleaseNotesLayout.Block) -> some View {
            switch block {
            case .heading(let title): richText(title).font(.headline).accessibilityAddTraits(.isHeader)
            case .paragraph(let paragraph): richText(paragraph)
            case .callout(let callout): richText(callout).foregroundStyle(.secondary)
            case .code(let code): Text(code).font(.body.monospaced())
            case .bullets(let items):
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").accessibilityHidden(true)
                            richText(items[index])
                        }
                    }
                }
            }
        }

        private func richText(_ markdown: String) -> Text {
            let formatted = try? AttributedString(
                markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            return Text(formatted ?? AttributedString(markdown))
        }
    }
#endif
