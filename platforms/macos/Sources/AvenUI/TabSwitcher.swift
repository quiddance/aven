import AppKit
import AvenBridge
import AvenKit
import SwiftUI

/// A browser window only samples its own visible page. Never select or
/// unhide another renderer to fill an empty tile.
@MainActor
final class TabPreviews: ObservableObject {
    struct Source: Equatable {
        let key: TabPreviewKey
        let page: ObjectIdentifier
    }

    private struct Entry {
        let key: TabPreviewKey
        let image: NSImage
    }

    private var entries = [Entry]()
    private var pending = [UUID: UUID]()
    private var retained: Set<TabPreviewKey>?
    private var generation = UUID()
    private var pressure: ImageCachePressure?

    init() {
        pressure = ImageCachePressure { [weak self] in self?.trim() }
    }

    func trim() {
        generation = UUID()
        pending.removeAll()
        if entries.count > 7 { entries.removeSubrange(7...) }
    }

    private static func key(_ tab: AvenTab, in space: AvenSpace, store: AvenStore) -> TabPreviewKey {
        let profile = tab.liveItem == nil ? tab.profileID ?? space.profileID : space.profileID
        let persistent =
            !store.isPrivate && space.protection == nil && store.workspace.protectedSpace(forProfile: profile) == nil
            && ["http", "https"].contains(tab.url.scheme?.lowercased()) && tab.url.user == nil
            && tab.url.password == nil
        return TabPreviewKey(id: tab.id, space: space.id, profile: profile, url: tab.url, persistent: persistent)
    }

    static func key(_ id: UUID, in store: AvenStore) -> TabPreviewKey? {
        guard store.tabSwitcherPreferences.layout == .gallery,
            let tab = store.tab(id), let space = store.space(containingTab: id),
            store.profile(forTab: id) != nil
        else { return nil }
        if let page = store.pages[id] {
            guard !page.accessLocked, page.identifier == id.uuidString else { return nil }
            if let url = page.url, url != tab.url, url.absoluteString != "about:blank" { return nil }
        }
        return key(tab, in: space, store: store)
    }

    static func source(_ id: UUID, in store: AvenStore) -> Source? {
        _ = store.pageLoad(for: id)?.url
        _ = store.pageLoad(for: id)?.committedURL
        _ = store.pageLoad(for: id)?.loading
        guard let key = key(id, in: store), let page = store.pages[id], !page.loading,
            page.committedURL == key.url, page.url == key.url
        else { return nil }
        return Source(key: key, page: ObjectIdentifier(page))
    }

    func image(for id: UUID, in store: AvenStore) -> NSImage? {
        guard let key = Self.key(id, in: store) else { return nil }
        return entries.first { $0.key == key }?.image
    }

    func clear() {
        generation = UUID()
        retained = nil
        pending.removeAll()
        entries.removeAll()
    }

    private func insert(_ image: NSImage, for key: TabPreviewKey) {
        entries.removeAll { $0.key.id == key.id }
        entries.insert(Entry(key: key, image: image), at: 0)
        if entries.count > 24 { entries.removeLast() }
    }

    /// A missing renderer is a normal state for restored and unloaded tabs.
    /// Consult the saved identity, without creating a page or navigating.
    func restore(in store: AvenStore, ids: [UUID]? = nil) async {
        guard !store.isPrivate else { return }
        let gallery = store.tabSwitcherPreferences.layout == .gallery
        let keys: [TabPreviewKey]
        let prewarm = retained == nil || ids != nil
        if let ids {
            guard gallery else { return }
            keys = ids.compactMap { Self.key($0, in: store) }.filter { key in
                key.persistent && !entries.contains { $0.key == key }
            }
            if keys.isEmpty { return }
        } else {
            keys =
                gallery
                ? store.workspace.spaces.flatMap { space in
                    space.tabs.map { Self.key($0, in: space, store: store) }
                } : []
            let live = Set(keys)
            guard live != retained else { return }
            retained = live
            entries.removeAll { !live.contains($0.key) }
        }
        let revision = generation
        let images = await TabPreviewCache(workspace: store.workspaceURL).restore(
            keys, pruneMissing: ids == nil, prewarm: prewarm)
        guard !Task.isCancelled, generation == revision else { return }
        for (key, image) in images where Self.key(key.id, in: store) == key {
            guard !entries.contains(where: { $0.key == key }) else { continue }
            objectWillChange.send()
            insert(NSImage(cgImage: image, size: .zero), for: key)
        }
    }

    func capture(_ source: Source, in store: AvenStore) {
        let key = source.key
        let id = key.id
        guard store.selectedTab?.id == id, store.browsingContentVisible, store.readerArticle == nil,
            Self.source(id, in: store) == source, let page = store.pages[id],
            !page.screenshotViewport.isEmpty, pending[id] == nil
        else { return }
        let request = UUID()
        pending[id] = request
        let finish: (NSImage?) -> Void = { [weak self, weak store, weak page] image in
            MainActor.assumeIsolated {
                guard let self, self.pending[id] == request else { return }
                self.pending[id] = nil
                guard let store, let page, store.pages[id] === page, Self.source(id, in: store) == source,
                    let image, let thumbnail = Self.thumbnail(image)
                else { return }
                self.objectWillChange.send()
                self.insert(NSImage(cgImage: thumbnail, size: .zero), for: key)
                if key.persistent { TabPreviewCache(workspace: store.workspaceURL).save(thumbnail, for: key) }
            }
        }
        if let capture = page.captureTabPreview {
            capture(finish)
        } else {
            page.captureScreenshot(in: CGRect(x: 0, y: 0, width: 1, height: 1), completion: finish)
        }
    }

    private static func thumbnail(_ image: NSImage) -> CGImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        if cg.width <= 480, cg.height <= 320 { return cg }
        let scale = min(1, 480 / CGFloat(cg.width), 320 / CGFloat(cg.height))
        let width = max(1, Int(CGFloat(cg.width) * scale)), height = max(1, Int(CGFloat(cg.height) * scale))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

struct TabSwitcherLayer: View {
    @ObservedObject var store: AvenStore
    @StateObject private var previews = TabPreviews()

    var body: some View {
        let gallery = store.tabSwitcherPreferences.layout == .gallery
        let source = gallery ? store.selectedTab.flatMap { TabPreviews.source($0.id, in: store) } : nil
        ZStack {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            if !store.recentTabIDs.isEmpty {
                RecentTabSwitcher(store: store, previews: previews)
                    .task(id: store.recentTabIDs) {
                        await previews.restore(in: store, ids: store.recentTabIDs)
                    }
                    .onAppear {
                        if let source { previews.capture(source, in: store) }
                    }
            }
        }
        .task(id: source) {
            guard let source else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            previews.capture(source, in: store)
        }
        .task(id: gallery) {
            if !gallery { previews.clear() }
            await previews.restore(in: store)
        }
        .onReceive(store.$workspace.debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in
            guard gallery, !store.isPrivate else { return }
            Task { await previews.restore(in: store) }
        }
        .onChange(of: store.privateSpaces.revision) {
            previews.clear()
            Task { await previews.restore(in: store) }
            if !store.recentTabIDs.isEmpty { store.finishRecentTabs(commit: false) }
        }
        .onDisappear { previews.clear() }
    }
}

struct TabGalleryLayout {
    let width: CGFloat
    let previewHeight: CGFloat
    static let gap: CGFloat = 8
    var compact: Bool { width < 132 }

    init(available: CGFloat, count: Int) {
        let columns = CGFloat(max(1, count))
        let spacing = (columns - 1) * Self.gap
        width = min(232, max(12, floor((available - 48 - spacing) / columns)))
        previewHeight = max(48, (width - 12) * 0.64)
    }

    func panelWidth(count: Int) -> CGFloat {
        24 + width * CGFloat(count) + Self.gap * CGFloat(max(0, count - 1))
    }
}

struct RecentTabSwitcher: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var previews: TabPreviews

    var body: some View {
        GeometryReader { geometry in
            let gallery = store.tabSwitcherPreferences.layout == .gallery
            let layout = TabGalleryLayout(available: geometry.size.width, count: store.recentTabIDs.count)
            ZStack {
                Color.black.opacity(0.16).contentShape(Rectangle())
                    .onTapGesture { store.finishRecentTabs(commit: false) }
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        if gallery, layout.compact, store.recentTabIDs.indices.contains(store.recentTabIndex) {
                            let id = store.recentTabIDs[store.recentTabIndex]
                            if let tab = store.tabForDisplay(id), let space = store.space(containingTab: id) {
                                TabFavicon(tab: tab, store: store, size: 16)
                                Text(title(for: tab)).foregroundStyle(.primary).lineLimit(1)
                                Text(space.name).lineLimit(1)
                            }
                        } else {
                            Text("Recent Tabs").accessibilityAddTraits(.isHeader)
                        }
                        Spacer()
                        Text("\(store.recentTabIndex + 1) of \(store.recentTabIDs.count)").monospacedDigit().fixedSize()
                    }
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    if gallery {
                        HStack(spacing: TabGalleryLayout.gap) { choices(layout) }
                    } else {
                        VStack(spacing: 3) { choices(nil) }
                    }
                }
                .padding(12)
                .frame(
                    width: gallery
                        ? layout.panelWidth(count: store.recentTabIDs.count) : min(440, geometry.size.width - 24)
                )
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
            }
            .accessibilityAddTraits(.isModal)
        }
    }

    private func title(for tab: AvenTab) -> String {
        tab.displayTitle.isEmpty ? tab.url.host ?? tab.url.absoluteString : tab.displayTitle
    }

    private func choices(_ layout: TabGalleryLayout?) -> some View {
        ForEach(Array(store.recentTabIDs.enumerated()), id: \.element) { index, id in
            if let tab = store.tabForDisplay(id), let space = store.space(containingTab: id) {
                let highlighted = index == store.recentTabIndex
                let title = title(for: tab)
                Button {
                    store.finishRecentTabs(selecting: id)
                } label: {
                    VStack(spacing: 6) {
                        if let layout {
                            preview(tab, layout: layout)
                        }
                        if layout?.compact == true {
                            Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                .frame(maxWidth: .infinity)
                        } else {
                            HStack(spacing: 8) {
                                TabFavicon(tab: tab, store: store, size: layout == nil ? 20 : 16)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    Text(space.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, layout == nil ? 12 : 6)
                            .frame(height: layout == nil ? 46 : 36)
                        }
                    }
                    .padding(layout == nil ? 0 : 6)
                    .frame(width: layout?.width)
                    .background(
                        Color.accentColor.opacity(highlighted ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 11)
                    )
                    .overlay {
                        if highlighted {
                            RoundedRectangle(cornerRadius: 11).strokeBorder(Color.accentColor, lineWidth: 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(AvenButtonStyle(layout: .row))
                .middleClickClose(id, store: store)
                .accessibilityLabel("\(title), \(space.name)")
                .accessibilityValue("\(index + 1) of \(store.recentTabIDs.count)")
                .accessibilityAddTraits(highlighted ? .isSelected : [])
                .help(title)
            }
        }
    }

    private func preview(_ tab: AvenTab, layout: TabGalleryLayout) -> some View {
        ZStack {
            Color.primary.opacity(0.06)
            if let image = previews.image(for: tab.id, in: store) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                // A site card identifies a never-rendered page without a network request.
                let host = tab.url.host ?? ""
                let hue = host.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }
                let tint = Color(hue: Double(hue) / 360, saturation: 0.55, brightness: 0.86)
                LinearGradient(
                    colors: [tint.opacity(0.35), tint.opacity(0.09)], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
                VStack(spacing: 6) {
                    TabFavicon(tab: tab, store: store, size: min(36, layout.width / 3))
                        .padding(layout.compact ? 4 : 9)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    if !layout.compact && !host.isEmpty {
                        Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .truncationMode(.middle).padding(.horizontal, 6)
                    }
                }
            }
        }
        .frame(width: layout.width - 12, height: layout.previewHeight)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}
