import AvenBridge
import AvenKit
import SwiftUI

struct AddressBar: View {
    @ObservedObject var store: AvenStore
    var permissionRequest: AVPermissionRequest?
    var playback: Binding<PlaybackOption?> = .constant(nil)
    private var presented: Binding<Bool> {
        Binding(
            get: { actionsPresented || playback.wrappedValue != nil },
            set: { value in
                actionsPresented = value
                if !value { playback.wrappedValue = nil }
            })
    }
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
            if let tab = store.selectedTab, tab.folioID == nil {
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
                    .modifier(SidebarSecondaryControl(presented: presented.wrappedValue))
                }
                Button {
                    store.copyLink(tab.id)
                } label: {
                    Image(avenSymbol: "link")
                }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help(
                    store.shortcutHelp(BrowserCommand.copyURL.title(on: .macOS), .copyURL)
                ).accessibilityLabel(BrowserCommand.copyURL.title(on: .macOS))
                    .contextMenu {
                        Button(BrowserCommand.copyExactURL.title) { store.copyLink(tab.id, format: .copyExactURL) }
                    }
                    .disabled(!tab.canCopyPageLink)
                    .modifier(FolioAddressDrag(store: store))
                    .modifier(SidebarSecondaryControl(presented: presented.wrappedValue))
                PermissionSiteButton(request: permissionRequest, actionsPresented: presented.wrappedValue) {
                    presented.wrappedValue.toggle()
                }
                .avenPopover(isPresented: presented, edge: .bottom) {
                    if let option = playback.wrappedValue {
                        PlaybackConfirmation(
                            host: option.host, enabled: store.canSwitch(option),
                            dismiss: { presented.wrappedValue = false },
                            accept: {
                                presented.wrappedValue = false
                                store.tryPlayback(option)
                            })
                    } else {
                        PageActions(store: store) { option in
                            guard store.canSwitch(option) else { return }
                            store.acknowledgePlayback(option)
                            actionsPresented = false
                            playback.wrappedValue = option
                        } dismiss: {
                            presented.wrappedValue = false
                        }
                    }
                }
            }
        }.foregroundStyle(.secondary).font(.system(size: 13, weight: .medium))
            .padding(.trailing, store.selectedTab == nil ? 0 : 5)
            .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            .onChange(of: permissionRequest.map(ObjectIdentifier.init)) {
                if permissionRequest != nil { presented.wrappedValue = false }
            }
            .onChange(of: store.selectedTab?.id) { _, id in
                if id == nil || playback.wrappedValue != nil { presented.wrappedValue = false }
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
