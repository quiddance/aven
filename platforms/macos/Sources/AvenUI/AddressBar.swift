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
        HStack(spacing: 2) {
            Button {
                store.showCommandBar(editCurrent: true)
            } label: {
                HStack(spacing: 7) {
                    if insecure {
                        Image(avenSymbol: "lock.open.fill").foregroundStyle(.red).accessibilityHidden(true)
                    }
                    Text(
                        presentation.displayAddress(showFullURL: store.preferences.showFullURL)
                            ?? "Search or Enter URL…"
                    ).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.leading, 13).frame(height: 36)
            }.buttonStyle(AvenButtonStyle(layout: .row, radius: store.selectedTab == nil ? 12 : 8))
                .accessibilityLabel("Address bar")
                .accessibilityHint(insecure ? "Connection is not secure" : "")
            if store.selectedTab != nil && store.selectedTab?.folioID == nil {
                if store.readerAvailable {
                    let reading = store.readerArticle?.tabID == store.selectedTab?.id
                    let title = reading ? "Exit Reader Mode" : "Enter Reader Mode"
                    Button {
                        store.toggleReader()
                    } label: {
                        Image(avenSymbol: reading ? "book.fill" : "book")
                            .foregroundStyle(reading ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .help(title)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(reading ? .isSelected : [])
                    .modifier(SidebarSecondaryControl(presented: actionsPresented))
                }
                Button {
                    if let id = store.selectedTab?.id { store.copyLink(id) }
                } label: {
                    Image(avenSymbol: "link")
                }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help(
                    store.shortcutHelp("Copy Current URL", .copyURL)
                ).accessibilityLabel("Copy Current URL")
                    .modifier(FolioAddressDrag(store: store))
                    .modifier(SidebarSecondaryControl(presented: actionsPresented))
                PermissionSiteButton(request: permissionRequest, actionsPresented: actionsPresented) {
                    actionsPresented.toggle()
                }
                .avenPopover(isPresented: $actionsPresented, edge: .bottom) {
                    PageActions(store: store) { actionsPresented = false }
                }
            }
        }.foregroundStyle(.secondary).font(.system(size: 13, weight: .medium))
            .padding(.trailing, store.selectedTab == nil ? 0 : 5)
            .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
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
        _ = selectedPageLoad?.url
        _ = selectedPageLoad?.site
        let page = selectedPage
        var result = PageActionPresentation()
        result.tabURL = selectedTab?.folioID == nil ? selectedTab?.url : nil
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
