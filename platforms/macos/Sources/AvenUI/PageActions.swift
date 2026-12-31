import AppKit
import AvenBridge
import AvenKit
import SwiftUI

struct PageActions: View {
    @ObservedObject var store: AvenStore
    let confirmPlayback: (PlaybackOption) -> Void
    let dismiss: () -> Void
    enum Detail: Hashable {
        case transparency
        case protection(ObjectIdentifier, String, String)
    }

    @Observable final class Navigation {
        var detail: Detail?
    }

    @State var navigation = Navigation()
    private var detail: Detail? { navigation.detail }
    @FocusState private var focus: Detail?
    @State private var contentHeight: CGFloat = 304
    @Environment(\.avenPopoverSizeLimit) private var limit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var presentation: PageActionPresentation { store.pageActionPresentation }
    var body: some View {
        // Keep the same lookup and approval alive as the prompt or results change height.
        VStack(spacing: 0) {
            if detail == nil {
                header
                    .font(.system(size: 13))
                    .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                controls.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) {
                    contentHeight = $0.rounded(.up)
                }
            }
            .defaultScrollAnchor(.top)
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(contentHeight, limit.height))
        }
        .frame(width: 304)
        .onDisappear { navigation.detail = nil }
    }

    private var controls: some View {
        ZStack(alignment: .topLeading) {
            if detail == .transparency, let host = transparencyHost {
                SiteAppearanceControls(store: store, host: host, dismiss: dismiss) { navigation.detail = nil }
                    .id(host)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            } else if let detail, detail == protectionDetail {
                protectionPanel
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            } else {
                overview.transition(reduceMotion ? .opacity : .move(edge: .leading))
            }
        }
        .padding([.horizontal, .bottom], 14).padding(.top, detail == nil ? 0 : 14).frame(width: 304)
        .font(.system(size: 13)).foregroundStyle(.primary)
        .clipped()
        .buttonStyle(AvenButtonStyle(layout: .row))
        .animation(.easeOut(duration: 0.2), value: detail)
        .onChange(of: store.selectedTab?.id) { _, _ in navigation.detail = nil }
        .onChange(of: transparencyHost) { _, _ in navigation.detail = nil }
        .onChange(of: protectionDetail) { _, current in
            if case .protection = detail, detail != current { navigation.detail = nil }
        }
    }

    private var transparencyHost: String? { presentation.transparencyHost }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            quickActions
            if let tab = store.selectedTab?.id, !store.isPrivate, store.readerArticle == nil {
                PlaybackMenu(
                    store: store, profiles: store.localProfiles, vpn: store.spaceVPN, tab: tab,
                    dismiss: dismiss, confirm: confirmPlayback
                )
            }
            zoom
            if let target = store.fillTarget {
                ProfileFillPicker(store: store, profiles: store.localProfiles, target: target, dismiss: dismiss)
                    .id(target)
            }
            pageSettings
            if let host = presentation.blockingHost {
                protectionSummary(for: host)
            }
        }
    }

    private var header: some View {
        let _ = store.selectedPageLoad?.favicon
        return HStack(spacing: 10) {
            Group {
                if let favicon = store.selectedPage?.favicon {
                    Image(nsImage: favicon).resizable().scaledToFit()
                } else {
                    Image(avenSymbol: "globe").foregroundStyle(.secondary)
                }
            }.frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.selectedTab?.url.host ?? "This page").font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Text("Page actions").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PageConnectionIndicator(presentation: presentation) {
                guard let page = store.selectedPage, page.hasCertificate else { return }
                dismiss()
                page.perform(.showCertificate)
            }
        }.padding(.horizontal, 4).padding(.top, 2)
    }

    private var quickActions: some View {
        HStack(spacing: 2) {
            if let url = presentation.tabURL {
                ShareLink(item: url) { quickLabel("Share", symbol: "square.and.arrow.up") }
                    .help("Share Page").accessibilityLabel("Share Page")
            }
            quickAction("Save", symbol: "arrow.down.to.line", help: "Save Page", command: .savePage)
            quickAction("Print", symbol: "printer", help: "Print", command: .printPage)
            quickAction("DevTools", symbol: "curlybraces", help: "Developer Tools", command: .developerTools)
        }
        .padding(4).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .disabled(!presentation.hasPage)
    }

    private func quickLabel(_ title: String, symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(avenSymbol: symbol, size: 15).frame(height: 20)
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
            Label("Zoom", avenSymbol: "textformat.size")
                .labelStyle(.titleAndIcon)
            Spacer()
            HStack(spacing: 0) {
                Button {
                    store.performCommand(.zoomOut)
                } label: {
                    Image(avenSymbol: "minus")
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Zoom Out").accessibilityLabel("Zoom Out")
                Button("\(presentation.zoomPercent)%") {
                    store.performCommand(.resetZoom)
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit()).frame(width: 50, height: 28)
                .help("Actual Size").accessibilityLabel("Reset zoom to 100 percent")
                Button {
                    store.performCommand(.zoomIn)
                } label: {
                    Image(avenSymbol: "plus")
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Zoom In").accessibilityLabel("Zoom In")
            }.background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }.padding(.horizontal, 6).disabled(!presentation.hasPage)
    }

    var protectionDetail: Detail? {
        #if AVEN_LORICA
            let _ = store.selectedPageLoad?.protectionDocument
            let _ = store.selectedPageLoad?.committedURL
            guard !store.isPrivate, let host = presentation.blockingHost, let page = store.protectionPage,
                let token = page.profileDocument, !token.isEmpty,
                SiteBlockingException.normalizedHost(page.committedURL?.absoluteString ?? "") == host
            else { return nil }
            return .protection(ObjectIdentifier(page), token, host)
        #else
            return nil
        #endif
    }

    @ViewBuilder private var protectionPanel: some View {
        #if AVEN_LORICA
            if case .protection(_, let token, let host) = detail, let page = store.protectionPage {
                LoricaControls(
                    store: store,
                    document: .init(page: page, host: host, token: token, dismiss: dismiss) {
                        let previous = detail
                        navigation.detail = nil
                        focus = previous
                    }
                )
                .id(token)
                .frame(maxWidth: .infinity)
            }
        #endif
    }

    @ViewBuilder private func protectionSummary(for host: String) -> some View {
        let _ = store.selectedPageLoad?.committedURL
        if let page = store.protectionPage,
            SiteBlockingException.normalizedHost(page.committedURL?.absoluteString ?? "") == host
        {
            if store.isPrivate {
                let _ = store.selectedPageLoad?.blockedAds
                let _ = store.selectedPageLoad?.blockedTrackers
                VStack(alignment: .leading, spacing: 4) {
                    Text("Site protection").font(.headline)
                    Text("Ads blocked \(page.blockedAds) · Trackers blocked \(page.blockedTrackers)")
                    Text("Categories can overlap. Change saved settings in a regular window.")
                }.font(.caption).foregroundStyle(.secondary)
            }
            #if !AVEN_LORICA
                if !store.isPrivate { nativeProtection(for: host) }
            #endif
        }
    }

    private func nativeProtection(for host: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Content blocking", avenSymbol: "shield.lefthalf.filled")
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 12) {
                let _ = store.selectedPageLoad?.blockedAds
                let _ = store.selectedPageLoad?.blockedTrackers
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
                    Label("Reload", avenSymbol: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 5)
                }
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                .help("Reload Page").accessibilityLabel("Reload Page").disabled(!presentation.hasPage)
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
            row(presentation.readerTitle, symbol: "text.page") {
                store.toggleReader(); dismiss()
            }.disabled(!presentation.canRead)
            row(presentation.pictureInPictureTitle, symbol: "pip.enter") {
                store.selectedPage?.perform(.pictureInPicture); dismiss()
            }.disabled(!presentation.hasPage || (presentation.meeting && store.selectedPage?.canFloatMeeting != true))
                .help(
                    presentation.meeting && store.selectedPage?.canFloatMeeting != true
                        ? "Use the meeting’s own Picture in Picture control, if available."
                        : presentation.pictureInPictureTitle)
            if transparencyHost != nil {
                disclosure("Transparency and cleanup", symbol: "circle.lefthalf.filled", destination: .transparency)
            }
            if let target = protectionDetail {
                disclosure("Site protection", symbol: "shield.lefthalf.filled", destination: target)
            }
            row("Site Settings", symbol: "gearshape", action: siteSettings)
                .disabled(presentation.siteSettingsAddress == nil)
        }
    }

    private func disclosure(_ title: String, symbol: String, destination: Detail) -> some View {
        Button {
            navigation.detail = destination
        } label: {
            HStack(spacing: 10) {
                Image(avenSymbol: symbol, size: 14).foregroundStyle(.secondary).frame(width: 20)
                Text(title)
                Spacer(minLength: 0)
                Image(avenSymbol: "chevron.right", size: 10, weight: .semibold)
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .focused($focus, equals: destination)
    }

    private func row(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(avenSymbol: symbol, size: 14).foregroundStyle(.secondary).frame(width: 20)
                Text(title)
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
        }
    }

    private func siteSettings() {
        guard let tab = store.selectedTab?.id else { return }
        dismiss()
        store.openSiteSettings(forTab: tab)
    }
}

struct PageConnectionIndicator: View {
    let presentation: PageActionPresentation
    let inspectCertificate: () -> Void

    var symbol: String { presentation.connection.symbol }
    var title: String { presentation.connection.title }
    var detail: String { presentation.connection.detail }
    var canInspect: Bool { presentation.connection.canInspect }

    private var color: Color {
        switch presentation.connection.security {
        case .secure: .green
        case .dangerous: .red
        case .warning: .orange
        case .unknown: presentation.insecure ? .red : .secondary
        }
    }

    var body: some View {
        let icon = Image(avenSymbol: symbol, size: 17, weight: .medium)
            .foregroundStyle(color)
        let summary = detail.isEmpty ? title : "\(title)\n\(detail)"
        if canInspect {
            Button(action: inspectCertificate) { icon }
                .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                .help("\(summary)\nView Certificate")
                .accessibilityLabel(title)
                .accessibilityValue(detail)
                .accessibilityHint("Inspect this site's certificate")
        } else {
            icon.frame(width: 28, height: 28)
                .help(summary)
                .accessibilityLabel(title)
                .accessibilityValue(detail)
        }
    }
}
