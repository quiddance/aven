import AvenBrowser
import AvenBridge
import AvenKit
import SwiftUI

struct AddressBar: View {
    @ObservedObject var store: AvenStore
    var permissionRequest: AVPermissionRequest?
    @State private var actionsPresented = false
    private var presentation: PageActionPresentation { store.pageActionPresentation }
    private var insecure: Bool { presentation.insecure }

    var body: some View {
        BrowserAddress(
            address: presentation.displayAddress(showFullURL: store.preferences.showFullURL), insecure: insecure,
            edit: { store.showCommandBar(editCurrent: true) }
        ) {
            if store.selectedTab != nil {
                if store.readerAvailable {
                    let reading = store.readerArticle?.tabID == store.selectedTab?.id
                    let title = reading ? "Exit Reader Mode" : "Enter Reader Mode"
                    Button {
                        store.toggleReader()
                    } label: {
                        Image(systemName: reading ? "book.fill" : "book")
                            .foregroundStyle(reading ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .help(title)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(reading ? .isSelected : [])
                    .modifier(SidebarSecondaryControl(presented: actionsPresented))
                }
                PinnedExtensionActions(store: store).id(store.selectedPage?.identifier)
                Button {
                    if let id = store.selectedTab?.id { store.copyLink(id) }
                } label: {
                    Image(systemName: "link")
                }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help(
                    store.shortcutHelp("Copy Current URL", .copyURL)
                ).accessibilityLabel("Copy Current URL")
                    .modifier(SidebarSecondaryControl(presented: actionsPresented))
                PermissionSiteButton(request: permissionRequest, actionsPresented: actionsPresented) {
                    actionsPresented.toggle()
                }
                .avenPopover(isPresented: $actionsPresented, edge: .bottom) {
                    PageActions(store: store) { actionsPresented = false }
                }
            }
        }
        .onChange(of: permissionRequest.map(ObjectIdentifier.init)) {
            if permissionRequest != nil { actionsPresented = false }
        }
        .onChange(of: store.selectedTab?.id) { _, id in
            if id == nil { actionsPresented = false }
        }
    }
}

extension AVConnectionSecurity {
    var presentation: PageSecurity { PageSecurity(rawValue: rawValue) ?? .unknown }

    func isInsecure(for url: URL?) -> Bool { presentation.isInsecure(for: url) }
}

extension AvenStore {
    var pageActionPresentation: PageActionPresentation {
        let page = selectedPage
        var result = PageActionPresentation()
        result.tabURL = selectedTab?.url
        result.pageURL = page?.url
        result.security = (page?.connectionSecurity ?? .unknown).presentation
        result.isPrivate = isPrivate
        result.hasPage = page != nil
        result.hasCertificate = page?.hasCertificate == true
        result.canRead = canToggleReader
        result.reading = readerArticle?.tabID == selectedTab?.id
        result.meeting = page?.meeting == true
        result.zoom = page?.zoomFactor ?? 1
        return result
    }
}

struct PageLoadingIndicator: View {
    @ObservedObject var store: AvenStore
    var body: some View {
        if let page = store.selectedPage, page.loading {
            PageProgress(progress: page.loadingProgress)
        }
    }
}
