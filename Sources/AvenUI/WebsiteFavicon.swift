import AppKit
import AvenKit
import SwiftUI

struct WebsiteFavicon: View {
    let url: URL
    @ObservedObject var store: AvenStore
    var fallback = "globe"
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
                Image(systemName: fallback).foregroundStyle(.secondary)
            }
        }
        .frame(width: 16, height: 16).accessibilityHidden(true)
        .task(id: Request(url: url, profile: store.commandProfileID)) {
            image = nil
            let profile = store.commandProfileID
            let tabs =
                store.workspace.spaces.flatMap { space in space.tabs.filter { ($0.profileID ?? space.profileID) == profile } }
                + (store.workspace.archivedTabs ?? []).filter { $0.profileID == profile }.map(\.tab)
            if let tab = tabs.first(where: { $0.url == url }),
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
