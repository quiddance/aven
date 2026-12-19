import AppKit
import AvenKit
import SwiftUI

struct WebsiteFavicon: View {
    let url: URL
    @ObservedObject var store: AvenStore
    var size: CGFloat = 16
    var fallback = "globe"
    var profileID: UUID?
    var fallbackStyle: HierarchicalShapeStyle = .secondary
    private var profile: UUID { profileID ?? store.commandProfileID }
    @State private var image: NSImage?

    private struct Request: Equatable {
        let url: URL
        let profile: UUID
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(avenSymbol: fallback).foregroundStyle(fallbackStyle)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
        .task(id: Request(url: url, profile: profile)) {
            image = nil
            let profile = self.profile
            guard store.isProfileAccessible(profile) else { return }
            if let tab = store.presentationWorkspace.faviconTab(for: url, profile: profile),
                let cached = store.pages[tab.id]?.favicon ?? tab.faviconData.flatMap(NSImage.init(data:))
            {
                image = cached
                return
            }
            guard let engine = store.engine else { return }
            let cached = await withCheckedContinuation { continuation in
                engine.favicon(for: url, profile: profile.uuidString) { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return }
            image = cached
        }
    }
}
