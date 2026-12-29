import AppKit
import AvenKit
import SwiftUI

@MainActor
final class AboutWindowController: NSWindowController {
    weak var source: AvenStore?

    init(store: AvenStore, offersFeedback: Bool = true) {
        source = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 390), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = "About " + BrowserDistribution.name()
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AboutView(store: store, offersFeedback: offersFeedback))
        super.init(window: window)
        window.center()
    }

    func configure(store: AvenStore, offersFeedback: Bool) {
        guard window?.attachedSheet == nil else { return }
        source = store
        (window?.contentView as? NSHostingView<AboutView>)?.rootView = AboutView(
            store: store, offersFeedback: offersFeedback)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }
}

struct AboutView: View {
    @ObservedObject var store: AvenStore
    var offersFeedback = true
    @State private var acknowledgmentsPresented = false

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                Image(nsImage: avenIcon(store.preferences.icon) ?? NSApp.applicationIconImage)
                    .resizable().interpolation(.high).frame(width: 80, height: 80)
                    .accessibilityHidden(true)
                Text(BrowserDistribution.name()).font(.system(size: 23, weight: .bold))
            }
            VStack(spacing: 4) {
                Text(
                    "Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development")"
                )
                Text(
                    store.engine.map { "Chromium Engine Version \($0.chromiumVersion)" }
                        ?? "Chromium Engine Not Running · Interface Preview"
                )
                .foregroundStyle(.secondary)
            }.textSelection(.enabled)
            Text("Copyright © 2026 Quiddance, LLC. All rights reserved.")
                .textSelection(.enabled)
            VStack(spacing: 8) {
                Text("Powered by [Chromium](https://www.chromium.org/) and the work of the open source community.")
                HStack(spacing: 16) {
                    Button("Open Source Acknowledgments…") { acknowledgmentsPresented = true }
                    if offersFeedback, FeedbackSheet.available(store) {
                        Button("Send Feedback…") { FeedbackSheet.present(in: NSApp.keyWindow, store: store) }
                    }
                }.buttonStyle(.link)
            }
        }
        .font(.system(size: 13))
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(width: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $acknowledgmentsPresented) { AcknowledgmentsView(store: store) }
        .environment(
            \.openURL,
            OpenURLAction { url in
                if store.engine != nil {
                    store.openProfileURL(url, profileID: store.space.profileID)
                    return .handled
                }
                return .systemAction
            })
    }
}

struct QuiddanceProject {
    let name: String
    let description: String
    let repository: String
    var notice: String?

    var url: URL { URL(string: "https://github.com/quiddance/" + repository)! }

    static var acknowledgments: [Self] {
        var projects = [
            Self(
                name: "Aven Core",
                description: "Aven’s shared browser logic manages Spaces, tabs and workspace data.",
                repository: "aven/tree/main/core"),
            Self(
                name: "Custos",
                description: "Custos manages keys for encrypted Spaces. Licensed under MIT or Apache 2.0.",
                repository: "custos", notice: "CustosNotices.txt"),
            Self(
                name: "Aven Updater",
                description: "The Go updater verifies signed updates, installs them and relaunches Aven.",
                repository: "aven/tree/main/updater"),
            Self(
                name: "Aven VPN",
                description: "Via inspired how Aven routes traffic from each Space through OpenConnect.",
                repository: "aven/tree/main/network/vpn", notice: "VPNNotices"),
        ]
        #if AVEN_FOLIO_SHARING
            projects.append(
                Self(name: "Tessera", description: "Tessera protects access to shared Folios.", repository: "tessera"))
        #elseif AVEN_TESSERA
            projects.append(
                Self(
                    name: "Tessera", description: "Tessera manages device identity for connected services.",
                    repository: "tessera"))
        #endif
        return projects
    }
}

private struct AcknowledgmentsView: View {
    @ObservedObject var store: AvenStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Open Source Acknowledgments").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    acknowledgment(
                        "Aven",
                        text: "Aven-owned source code is available under the Apache License 2.0."
                    ) {
                        if let release = LibraryAcknowledgments.release(in: Bundle.main.resourceURL) {
                            Link("Source code and relinking kit for this release", destination: release)
                        } else {
                            Link("Aven source code", destination: URL(string: "https://github.com/quiddance/aven")!)
                        }
                        Link("How to rebuild and relink", destination: LibraryAcknowledgments.guide)
                        noticeLink("Apache License 2.0", path: "Libraries/Aven-LICENSE.txt")
                        noticeLink("Aven notices", path: "Libraries/Aven-NOTICE.txt")
                    }
                    acknowledgment(
                        "OpenConnect",
                        text:
                            "Aven VPN uses OpenConnect. OpenConnect and its use in Aven are covered by the GNU LGPL 2.1. Copyright © 2008–2016 Intel Corporation, © 2008 Nick Andrew, © 2013 John Morrissey and other contributors."
                    ) {
                        noticeLink("OpenConnect license", path: "VPNNotices/openconnect/COPYING.LGPL")
                        noticeLink("VPN library credits and licenses", path: "Libraries/VPN.txt")
                        Link("OpenConnect project", destination: URL(string: "https://www.infradead.org/openconnect/")!)
                    }
                    acknowledgment(
                        "FFmpeg",
                        text:
                            "Aven uses FFmpeg for media containers and other codecs. macOS handles H.264 and AAC through VideoToolbox and AudioToolbox. FFmpeg and its use in Aven are covered by the GNU LGPL 2.1 or later. Copyright © the FFmpeg developers and contributors."
                    ) {
                        noticeLink("GNU Lesser General Public License 2.1", path: "Libraries/LGPL-2.1.txt")
                        noticeLink("FFmpeg credits and licenses", path: "Libraries/FFmpeg.txt")
                        Link("FFmpeg licensing", destination: URL(string: "https://ffmpeg.org/legal.html")!)
                    }
                    Divider()
                    Text("Quiddance projects").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(QuiddanceProject.acknowledgments, id: \.repository) { project in
                        acknowledgment(project.name, text: project.description) {
                            Link("\(project.name) source", destination: project.url)
                            if let path = project.notice {
                                noticeLink("\(project.name) notices", path: path)
                            }
                        }
                    }
                    Divider()
                    acknowledgment(
                        "Chromium",
                        text:
                            "Aven’s browser engine and its third-party libraries. Copyright The Chromium Authors and contributors."
                    ) {
                        Text(
                            "[Chromium Project](https://www.chromium.org/) · [Chromium License](https://chromium.googlesource.com/chromium/src/+/main/LICENSE)"
                        )
                        Link(
                            "Third-Party Sources and Licenses",
                            destination: URL(
                                string: "https://chromium.googlesource.com/chromium/src/+/main/third_party/"
                            )!)
                    }
                    acknowledgment(
                        "Swift",
                        text:
                            "Swift language, standard library, and runtime. Apache License 2.0 with Runtime Library Exception."
                    ) {
                        Text("[Swift License](https://github.com/swiftlang/swift/blob/main/LICENSE.txt)")
                    }
                    acknowledgment(
                        "SQLite", text: "Local browser data storage. Dedicated to the public domain by its authors."
                    ) {
                        Text("[SQLite Copyright and Public Domain Dedication](https://sqlite.org/copyright.html)")
                    }
                    acknowledgment(
                        "Brave adblock-rust, EasyList & EasyPrivacy",
                        text:
                            "Content blocking uses Brave’s adblock-rust (MPL-2.0) and filter lists by The EasyList authors (CC BY-SA 3.0). Bundled notices also credit the blocker’s Rust dependencies."
                    ) {
                        Text(
                            "[adblock-rust](https://github.com/brave/adblock-rust) · [The EasyList authors](https://easylist.to/) · [Filter List License](https://easylist.to/pages/licence.html)"
                        )
                        noticeLink("Content Blocking Notices", path: "ContentBlockingNotices.txt")
                    }
                    acknowledgment(
                        "Zen Internet",
                        text:
                            "Bundled website transparency and cleanup styles. Copyright © 2025 Transparent Zen. MIT License."
                    ) {
                        Text(
                            "[Zen Internet](https://github.com/sameerasw/zeninternet) · [Website Styles](https://github.com/sameerasw/my-internet)"
                        )
                        noticeLink(
                            "Zen Internet License", path: "Aven_AvenKit.bundle/Resources/Zen-Internet-LICENSE.txt")
                    }
                    acknowledgment(
                        "Arc data migration",
                        text: "Arc user-data compatibility informed by arc-export and Arc to Zen. MIT License."
                    ) {
                        noticeLink("Arc Import Notices", path: "Aven_AvenKit.bundle/Resources/Arc-Import-LICENSE.txt")
                    }
                    acknowledgment(
                        "Apple Frameworks",
                        text:
                            "Aven’s native interface uses AppKit, SwiftUI, Foundation, Combine, and other macOS system frameworks provided by Apple."
                    ) {
                        Text("[Apple Developer Documentation](https://developer.apple.com/documentation/)")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(AvenButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13))
        .padding(24)
        .frame(width: 560, height: 520)
        .onExitCommand { dismiss() }
    }

    private func acknowledgment<Content: View>(
        _ title: String, text: String, @ViewBuilder links: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary)
            links()
        }
    }

    @ViewBuilder
    private func noticeLink(_ title: String, path: String) -> some View {
        if let url = Bundle.main.resourceURL?.appendingPathComponent(path),
            FileManager.default.fileExists(atPath: url.path)
        {
            Button(title) { NSWorkspace.shared.open(url) }.buttonStyle(.link)
        }
    }
}
