import AppKit
import AvenBridge
import AvenKit
import SwiftUI

struct PageActions: View {
    @ObservedObject var store: AvenStore
    let dismiss: () -> Void
    @State private var showingTransparency = false
    @State private var extensionPopup: AVExtensionPopup?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var security: AVConnectionSecurity { store.selectedPage?.connectionSecurity ?? .unknown }
    private var insecure: Bool {
        security.isInsecure(for: store.selectedPage?.url ?? store.selectedTab?.url)
    }
    private var securityTitle: String {
        switch security {
        case .secure: "Connection is secure"
        case .warning: "Connection is not secure"
        case .dangerous: "Connection is dangerous"
        default:
            insecure
                ? "Connection is not secure"
                : store.selectedTab?.url.scheme == "chrome"
                    ? "Aven internal page" : "Connection information unavailable"
        }
    }
    private var securitySymbol: String {
        security == .secure ? "lock.fill" : insecure ? "lock.open.fill" : "info.circle"
    }
    private var securityColor: Color {
        switch security {
        case .secure: .green
        case .warning: .orange
        case .dangerous: .red
        default: insecure ? .red : .secondary
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let extensionPopup {
                ExtensionPopupContent(popup: extensionPopup, dismiss: dismiss)
            } else {
                ViewThatFits(in: .vertical) {
                    controls
                    ScrollView { controls }.scrollBounceBehavior(.basedOnSize)
                }
                .frame(width: 304)
            }
        }
        .onDisappear {
            showingTransparency = false
            extensionPopup = nil
        }
        .onChange(of: store.selectedPage?.identifier) {
            if extensionPopup != nil { dismiss() }
        }
    }

    private var controls: some View {
        ZStack(alignment: .topLeading) {
            if showingTransparency, let host = transparencyHost {
                SiteAppearanceControls(store: store, host: host) { showingTransparency = false }
                    .id(host)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            } else {
                overview.transition(reduceMotion ? .opacity : .move(edge: .leading))
            }
        }
        .padding(14).frame(width: 304)
        .font(.system(size: 13)).foregroundStyle(.primary)
        .clipped()
        .buttonStyle(AvenButtonStyle(layout: .row))
        .animation(.easeOut(duration: 0.2), value: showingTransparency)
        .onChange(of: store.selectedTab?.id) { _, _ in showingTransparency = false }
        .onChange(of: transparencyHost) { _, _ in showingTransparency = false }
    }

    private var transparencyHost: String? {
        guard !store.isPrivate else { return nil }
        return store.selectedTab.flatMap { SiteTransparencyRule.normalizedHost($0.url.absoluteString) }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            quickActions
            zoom
            extensions
            pageSettings
            if let url = store.selectedTab?.url, let host = SiteBlockingException.normalizedHost(url.absoluteString) {
                protection(for: host)
            }
            connection
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Group {
                if let favicon = store.selectedPage?.favicon {
                    Image(nsImage: favicon).resizable().scaledToFit()
                } else {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                }
            }.frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.selectedTab?.url.host ?? "This page").font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Text("Page actions").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 4).padding(.top, 2)
    }

    private var quickActions: some View {
        HStack(spacing: 2) {
            if let url = store.selectedTab?.url {
                ShareLink(item: url) { quickLabel("Share", symbol: "square.and.arrow.up") }
                    .help("Share Page").accessibilityLabel("Share Page")
            }
            quickAction("Save", symbol: "arrow.down.to.line", help: "Save Page", command: .savePage)
            quickAction("Print", symbol: "printer", help: "Print", command: .printPage)
            quickAction("DevTools", symbol: "curlybraces", help: "Developer Tools", command: .developerTools)
        }
        .padding(4).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .disabled(store.selectedPage == nil)
    }

    private func quickLabel(_ title: String, symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 15)).frame(height: 20)
            Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1)
        }.frame(maxWidth: .infinity).padding(.vertical, 7).contentShape(Rectangle())
    }

    private func quickAction(_ title: String, symbol: String, help: String, command: BrowserCommand) -> some View {
        Button {
            store.performCommand(command)
        } label: {
            quickLabel(title, symbol: symbol)
        }
        .help(help).accessibilityLabel(help)
    }

    private var zoom: some View {
        HStack {
            Label("Zoom", systemImage: "textformat.size")
                .labelStyle(.titleAndIcon)
            Spacer()
            HStack(spacing: 0) {
                Button {
                    store.performCommand(.zoomOut)
                } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Zoom Out").accessibilityLabel("Zoom Out")
                Button("\(Int(((store.selectedPage?.zoomFactor ?? 1) * 100).rounded()))%") {
                    store.performCommand(.resetZoom)
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit()).frame(width: 50, height: 28)
                .help("Actual Size").accessibilityLabel("Reset zoom to 100 percent")
                Button {
                    store.performCommand(.zoomIn)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Zoom In").accessibilityLabel("Zoom In")
            }.background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }.padding(.horizontal, 6).disabled(store.selectedPage == nil)
    }

    private var extensions: some View {
        ExtensionActions(store: store) { page in
            dismiss()
            store.openExtensionPage(page)
        } onAction: { popup in
            if let popup { extensionPopup = popup } else { dismiss() }
        }.id(store.selectedPage?.identifier)
    }

    private func protection(for host: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Content blocking", systemImage: "shield.lefthalf.filled")
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 12) {
                blockingCount(store.selectedPage?.blockedAds ?? 0, label: "Ads blocked")
                blockingCount(store.selectedPage?.blockedTrackers ?? 0, label: "Trackers blocked")
            }.font(.system(size: 10)).foregroundStyle(.secondary)
                .help("Blocked network requests. Player ads aren’t counted. Categories can overlap.")
            SiteBlockingControls(store: store, host: host)
                .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            HStack(spacing: 8) {
                Text("Reload to apply changes").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    store.selectedPage?.reload(); dismiss()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 5)
                }
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                .help("Reload Page").accessibilityLabel("Reload Page").disabled(store.selectedPage == nil)
            }
        }
        .padding(12).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
    }

    private func blockingCount(_ count: UInt, label: String) -> some View {
        HStack(spacing: 4) {
            Text(count.formatted()).monospacedDigit()
            Text(label)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label).accessibilityValue(count.formatted())
        .accessibilityHint("Network requests blocked this page load. Categories can overlap.")
    }

    private var pageSettings: some View {
        VStack(spacing: 2) {
            row(store.readerArticle?.tabID == store.selectedTab?.id ? "Exit Reader Mode" : "Reader Mode", symbol: "text.page") {
                store.toggleReader(); dismiss()
            }.disabled(!store.canToggleReader)
            row(store.selectedPage?.meeting == true ? "Float Meeting" : "Picture in Picture", symbol: "pip.enter") {
                store.selectedPage?.perform(.pictureInPicture); dismiss()
            }.disabled(store.selectedPage == nil)
            if transparencyHost != nil {
                Button {
                    showingTransparency = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "circle.lefthalf.filled").font(.system(size: 14))
                            .foregroundStyle(.secondary).frame(width: 20)
                        Text("Transparency and cleanup")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
                }
            }
            row("Site Settings", symbol: "gearshape", action: siteSettings)
                .disabled(!["https", "http"].contains(store.selectedTab?.url.scheme ?? ""))
        }
    }

    private func row(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 20)
                Text(title)
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
        }
    }

    private var connection: some View {
        Group {
            if store.selectedPage?.hasCertificate == true {
                Button {
                    let page = store.selectedPage
                    dismiss()
                    page?.perform(.showCertificate)
                } label: {
                    connectionLabel
                }
                .help("View Certificate").accessibilityLabel(securityTitle)
                .accessibilityHint("Inspect this site's certificate")
            } else {
                connectionLabel
            }
        }
    }

    private var connectionLabel: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: securitySymbol).font(.system(size: 13)).foregroundStyle(securityColor)
                .frame(width: 20).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(securityTitle).font(.system(size: 11, weight: .medium))
                if security == .secure {
                    Text("Your connection to this site is encrypted.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                } else if insecure {
                    Text("Avoid entering sensitive information here.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(.horizontal, 6).padding(.vertical, 6).contentShape(Rectangle())
    }

    private func open(_ address: String) { dismiss(); store.commandBarEditsCurrentTab = false; store.navigate(address) }

    private func siteSettings() {
        guard let url = store.selectedTab?.url else { return }
        var address = URLComponents(string: "chrome://settings/content/siteDetails")!
        address.queryItems = [URLQueryItem(name: "site", value: url.absoluteString)]
        if let target = address.string { open(target) }
    }
}
