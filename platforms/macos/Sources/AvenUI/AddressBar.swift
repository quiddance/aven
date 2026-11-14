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
                        Image(systemName: "lock.open.fill").foregroundStyle(.red).accessibilityHidden(true)
                    }
                    Text(
                        presentation.displayAddress(showFullURL: store.preferences.showFullURL)
                            ?? "Search or Enter URL…"
                    ).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.leading, 13).frame(height: 36)
            }.buttonStyle(AvenButtonStyle(layout: .row)).accessibilityLabel("Address bar")
                .accessibilityHint(insecure ? "Connection is not secure" : "")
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
        }.foregroundStyle(.secondary).font(.system(size: 13, weight: .medium))
            .padding(.trailing, 5).background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if let page = store.selectedPage, page.loading {
            let progress = min(1, max(0.04, page.loadingProgress))
            Capsule().fill(.primary.opacity(0.10)).frame(width: 180, height: 2)
                .overlay(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.65)).frame(width: 180 * progress, height: 2)
                }
                .padding(.top, 2).animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: progress)
                .transition(.opacity).accessibilityLabel("Loading page").accessibilityValue(
                    "\(Int(progress * 100)) percent"
                )
                .allowsHitTesting(false)
        }
    }
}
