import AvenCore
import SwiftUI

/// The browser surface. Hosts supply window chrome, platform panels and the live renderer.
package struct BrowserSurface<Backdrop: View, Sidebar: View, Pages: View, Columns: View, Panels: View>: View {
    private let sidebarPosition: SidebarPosition?
    private let spacing: CGFloat
    private let backdrop: Backdrop
    private let sidebar: () -> Sidebar
    private let pages: Pages
    private let columns: (BrowserColumns<Sidebar, Pages>) -> Columns
    private let panels: Panels

    package init(
        sidebarPosition: SidebarPosition?, spacing: CGFloat = 0,
        @ViewBuilder backdrop: () -> Backdrop, @ViewBuilder sidebar: @escaping () -> Sidebar,
        @ViewBuilder pages: () -> Pages, @ViewBuilder columns: @escaping (BrowserColumns<Sidebar, Pages>) -> Columns,
        @ViewBuilder panels: () -> Panels
    ) {
        self.sidebarPosition = sidebarPosition
        self.spacing = spacing
        self.backdrop = backdrop()
        self.sidebar = sidebar
        self.pages = pages()
        self.columns = columns
        self.panels = panels()
    }

    package var body: some View {
        ZStack(alignment: .top) {
            backdrop
            columns(BrowserColumns(position: sidebarPosition, spacing: spacing, sidebar: sidebar, pages: pages))
            panels
        }
    }
}

package struct BrowserColumns<Sidebar: View, Pages: View>: View {
    let position: SidebarPosition?
    let spacing: CGFloat
    let sidebar: () -> Sidebar
    let pages: Pages

    package var body: some View {
        HStack(spacing: spacing) {
            if position == .left { sidebar() }
            pages
            if position == .right { sidebar() }
        }
    }
}

package struct BrowserSidebar<Header: View, Space: View, Status: View, Preview: View, Footer: View>: View {
    let header: Header
    let space: Space
    let status: Status
    let preview: Preview
    let footer: Footer
    let spacing: CGFloat
    let footerInset: CGFloat?

    package init(
        spacing: CGFloat = 8, footerInset: CGFloat? = nil, @ViewBuilder header: () -> Header,
        @ViewBuilder space: () -> Space, @ViewBuilder status: () -> Status,
        @ViewBuilder preview: () -> Preview, @ViewBuilder footer: () -> Footer
    ) {
        self.spacing = spacing
        self.footerInset = footerInset
        self.header = header()
        self.space = space()
        self.status = status()
        self.preview = preview()
        self.footer = footer()
    }

    package var body: some View {
        VStack(spacing: spacing) {
            header
            space
            status
            if footerInset == nil { footer }
        }
        .padding(.bottom, footerInset ?? 0)
        .overlay(alignment: .bottom) { preview }
        .overlay(alignment: .bottom) {
            if footerInset != nil { footer }
        }
    }
}

package struct BrowserEmptyPage: View {
    let isPrivate: Bool
    let preview: Bool
    let searchHelp: String
    let open: () -> Void
    #if os(iOS)
        @ScaledMetric(relativeTo: .title) private var symbolSize: CGFloat = 30
    #endif

    package init(
        isPrivate: Bool, preview: Bool = false, searchHelp: String = "Search or enter a URL", open: @escaping () -> Void
    ) {
        self.isPrivate = isPrivate
        self.preview = preview
        self.searchHelp = searchHelp
        self.open = open
    }

    package var body: some View {
        VStack(spacing: 16) {
            #if os(macOS)
                Image(systemName: "globe").font(.system(size: 30, weight: .ultraLight)).foregroundStyle(.tertiary)
            #else
                Image(systemName: "globe").font(.system(size: symbolSize, weight: .ultraLight)).foregroundStyle(
                    .tertiary
                )
                .accessibilityHidden(true)
            #endif
            if preview {
                Text("Interface preview").font(.system(size: 16, weight: .medium))
                Text("Chromium is not connected in this preview.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text(isPrivate ? "Private Browsing" : "A little room to explore.")
                    #if os(macOS)
                        .font(.system(size: 17, weight: .medium))
                    #else
                        .font(.headline)
                    #endif
                if isPrivate {
                    #if os(macOS)
                        Text("Cookies and browsing activity are cleared when this window closes.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).padding(.horizontal, 12)
                    #else
                        Text("Cookies and browsing activity are cleared when you exit Private Browsing.")
                            .font(.footnote).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).padding(.horizontal, 12)
                    #endif
                }
                Button(searchHelp, action: open)
                    .buttonStyle(AvenButtonStyle()).foregroundStyle(.secondary)
                    #if os(iOS)
                        .frame(minHeight: 44)
                    #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
