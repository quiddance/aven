import AvenKit
import SwiftUI

struct LiveFolderIcon: View {
    let source: LiveFolderSource
    let expanded: Bool
    @ObservedObject var store: AvenStore

    var body: some View {
        FolderIconFace(expanded: expanded) {
            if let url = source.iconURL {
                WebsiteFavicon(
                    url: url, store: store, fallback: source.service.iconSymbol, profileID: source.profileID,
                    fallbackStyle: .primary
                )
                .scaleEffect(0.75).frame(width: 12, height: 12)
            } else {
                Image(avenSymbol: source.service.iconSymbol, size: 12, weight: .bold)
            }
        }
    }
}
