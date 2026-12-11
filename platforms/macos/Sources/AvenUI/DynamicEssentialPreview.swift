import AvenCore
import AvenKit
import SwiftUI

struct DynamicEssentialPreview: ViewModifier {
    @ObservedObject var store: AvenStore
    let tab: AvenTab
    let spaceID: UUID
    let enabled: Bool
    @Binding var presented: Bool
    @Binding var configuring: Bool
    @ObservedObject private var previews: DynamicEssentials
    @EnvironmentObject private var drag: TabDragSession
    @State private var inside = false
    @State private var insidePanel = false
    @State private var explicit = false
    @State private var hoverTask: Task<Void, Never>?

    init(
        store: AvenStore, tab: AvenTab, spaceID: UUID, enabled: Bool, presented: Binding<Bool>,
        configuring: Binding<Bool>
    ) {
        self.store = store; self.tab = tab; self.spaceID = spaceID; self.enabled = enabled
        _presented = presented; _configuring = configuring
        previews = store.dynamicEssentials
    }
    private var source: EssentialSource? { enabled ? previews.source(for: tab.id) : nil }
    private var preferences: DynamicEssentialPreferences {
        store.dynamicEssentialPreferences(inSpace: spaceID)
    }
    private var edge: Edge { store.sidebarPosition == .left ? .trailing : .leading }
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                if source != nil, preferences.badges,
                    let count = previews.previews[tab.id]?.items.count, count > 0
                {
                    Text("\(count)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.primary.opacity(0.14), in: Capsule()).padding(5)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onHover {
                inside = $0; scheduleHover()
            }
            .accessibilityActions {
                if source != nil {
                    Button("Show Preview") {
                        explicit = true; presented = true
                    }
                }
            }
            .avenPopover(isPresented: $presented, edge: edge, hover: !explicit) {
                if let source {
                    EssentialPreviewPanel(
                        store: store, tabID: tab.id, source: source,
                        preview: previews.previews[tab.id] ?? .init(),
                        close: { presented = false },
                        customize: {
                            presented = false; configuring = true
                        }, focusRequested: explicit
                    )
                    .onHover {
                        insidePanel = $0; scheduleHover()
                    }
                }
            }
            .avenPopover(isPresented: $configuring, edge: edge, priority: 1) {
                EssentialPreviewEditor(store: store, tab: tab) { configuring = false }
            }
            .task(id: presented) {
                guard presented, source != nil else { return }
                previews.refresh(tab.id)
            }
            .onChange(of: source) { _, value in if value == nil { presented = false } }
            .onChange(of: drag.tabID) { _, value in if value != nil { presented = false; hoverTask?.cancel() } }
            .onChange(of: configuring) { _, value in if value { presented = false; hoverTask?.cancel() } }
            .onChange(of: presented) { _, value in
                if !value { explicit = false; insidePanel = false } else if !inside && !insidePanel { explicit = true }
            }
            .onChange(of: store.isSpaceLocked(spaceID)) { _, locked in
                if locked { presented = false; configuring = false }
            }
            .onChange(of: store.dynamicEssentialProfile(for: tab.id)) { _, _ in
                presented = false; configuring = false; hoverTask?.cancel()
            }
            .onDisappear {
                hoverTask?.cancel(); presented = false; configuring = false
            }
    }

    private func scheduleHover() {
        hoverTask?.cancel()
        guard !explicit, !configuring, drag.tabID == nil else { return }
        let entering = inside || insidePanel
        hoverTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(entering ? 320 : 220)) } catch { return }
            guard !Task.isCancelled, !configuring, drag.tabID == nil else { return }
            presented = entering && source != nil
        }
    }
}

struct EssentialPreviewPanel: View {
    @ObservedObject var store: AvenStore
    let tabID: UUID
    let source: EssentialSource
    let preview: DynamicEssentials.Preview
    let close: () -> Void
    let customize: () -> Void
    var focusRequested = false
    @FocusState private var refreshFocused: Bool
    @Environment(\.avenPopoverSizeLimit) private var sizeLimit

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.service.name).font(.system(size: 14, weight: .semibold))
                    Text(heading).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72))
                }
                Spacer(minLength: 4)
                if preview.refreshing { ProgressView().controlSize(.small).accessibilityLabel("Updating preview") }
                Button {
                    store.dynamicEssentials.refresh(tabID, force: true)
                } label: {
                    Image(avenSymbol: "arrow.clockwise")
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28))).disabled(preview.refreshing)
                .help("Refresh Preview").accessibilityLabel("Refresh Preview")
                .focused($refreshFocused)
                Button(action: customize) { Image(avenSymbol: "ellipsis") }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .help("Customize Preview").accessibilityLabel("Customize Preview")
            }.padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if let title = preview.mediaTitle, !title.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title).font(.system(size: 14, weight: .medium)).lineLimit(3)
                            if let artist = preview.mediaArtist, !artist.isEmpty {
                                Text(artist).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72))
                                    .lineLimit(2)
                            }
                            musicControls
                        }.padding(10)
                    }
                    ForEach(preview.items) { item in
                        Button {
                            close()
                            store.openEssentialItem(item, from: tabID)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if !item.detail.isEmpty {
                                        Text(item.detail).font(.system(size: 12)).foregroundStyle(
                                            Color.primary.opacity(0.72)
                                        ).lineLimit(2)
                                    }
                                    if let start = item.startsAt, start.isFinite,
                                        [.meet, .calendar, .teams, .outlookCalendar, .konturTalk].contains(
                                            source.service)
                                    {
                                        Text(Date(timeIntervalSince1970: start / 1000), style: .relative)
                                            .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72))
                                    }
                                }
                                if [.meet, .teams, .konturTalk].contains(source.service)
                                    || EssentialService.detect(item.url) == .meet
                                {
                                    Text("Join").font(.system(size: 12, weight: .medium))
                                } else {
                                    Image(avenSymbol: "arrow.up.right").font(.system(size: 11)).foregroundStyle(
                                        Color.primary.opacity(0.72))
                                }
                            }.padding(10).contentShape(Rectangle())
                        }.buttonStyle(AvenButtonStyle(layout: .row))
                            .accessibilityLabel("Open \(item.title)")
                    }
                    if let message = preview.message {
                        Text(message).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72)).padding(10)
                    } else if preview.items.isEmpty && preview.mediaTitle?.isEmpty != false {
                        Text(preview.refreshing ? "Reading your signed-in page…" : "Hover to load this preview.")
                            .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72)).padding(10)
                    }
                }.padding(4)
            }.frame(maxHeight: min(340, max(90, sizeLimit.height - 130)))
            Divider()
            HStack {
                Button("Open \(source.service.name)") {
                    close(); store.selectTab(tabID); store.focusBrowser()
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 4)
                if let checked = preview.checked {
                    Text(checked, style: .relative).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.72))
                        .help(preview.stale ? "Last successful update; showing saved preview" : "Last updated")
                }
            }.padding(14)
        }
        .frame(width: min(340, sizeLimit.width))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain).accessibilityLabel("\(source.service.name) Preview")
        .onChange(of: focusRequested, initial: true) { _, requested in if requested { refreshFocused = true } }
    }
    private var heading: String {
        source.settings.filter == .all
            ? "Inbox" : source.settings.filter == .starred ? "Starred" : source.service.heading
    }
    @ViewBuilder private var musicControls: some View {
        if let tab = store.tab(tabID) {
            let media = store.mediaPresentation(for: tab)
            HStack(spacing: 8) {
                mediaButton("backward.end.fill", "Previous Track", .previous, media)
                mediaButton(
                    media.playing ? "pause.fill" : "play.fill", media.playing ? "Pause" : "Play", .togglePlayback, media
                )
                mediaButton("forward.end.fill", "Next Track", .next, media)
            }
        }
    }
    private func mediaButton(
        _ symbol: String, _ label: String, _ command: TabMediaCommand, _ media: TabMediaPresentation
    ) -> some View {
        Button {
            store.performMediaCommand(command, tabID: tabID)
        } label: {
            Image(avenSymbol: symbol)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(30)))
        .disabled(!media.allows(command)).help(label).accessibilityLabel(label)
    }
}

struct EssentialPreviewEditor: View {
    @ObservedObject var store: AvenStore
    let tab: AvenTab
    let close: () -> Void
    @State private var settings: EssentialPreviewSettings
    @State private var address: String
    @State private var profileID: UUID?
    @Environment(\.avenPopoverSizeLimit) private var sizeLimit
    init(store: AvenStore, tab: AvenTab, close: @escaping () -> Void) {
        self.store = store; self.tab = tab; self.close = close
        let saved = store.essentialPreviewSettings(for: tab.id)
        _profileID = State(initialValue: store.dynamicEssentialProfile(for: tab.id))
        _settings = State(initialValue: saved)
        _address = State(initialValue: saved.source?.absoluteString ?? "")
    }
    private var service: EssentialService? {
        settings.service ?? EssentialService.detect(configuration.source ?? tab.pinnedURL ?? tab.url)
    }
    private var configuration: EssentialPreviewSettings {
        var value = settings
        value.source = address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : URL(string: address)
        return value
    }
    private var valid: Bool {
        configuration.isValid && (address.isEmpty || configuration.source != nil)
            && (service != nil || !settings.enabled)
            && service.map { $0.filters.contains(settings.filter) } != false
            && available
    }
    private var available: Bool {
        guard let profileID else { return false }
        return store.dynamicEssentialProfile(for: tab.id) == profileID
            && store.space(containingTab: tab.id)?.profileID == profileID
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Customize Preview").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(tab.displayTitle).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72)).lineLimit(2)
            Text("These preview settings apply to this Essential in its Space.")
                .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72))
            if !available {
                Text("Unlock this Space to customize its preview.")
                    .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72))
            }
            Toggle("Enable preview", isOn: $settings.enabled)
            Picker("Service", selection: $settings.service) {
                Text("Detect automatically").tag(Optional<EssentialService>.none)
                ForEach(EssentialService.allCases) { Text($0.name).tag(Optional($0)) }
            }.onChange(of: settings.service) { _, _ in settings.filter = .automatic }
            if let service, service.filters.count > 1 {
                Picker("Show", selection: $settings.filter) {
                    ForEach(service.filters) { Text($0.name).tag($0) }
                }
            }
            Stepper("Up to \(settings.limit) items", value: $settings.limit, in: 3...10)
            VStack(alignment: .leading, spacing: 6) {
                Text("Account or workspace address").font(.system(size: 12, weight: .medium))
                TextField("Use this Essential’s address", text: $address).textFieldStyle(.roundedBorder)
                Text(
                    "Uses this Space’s current profile and signed-in account. Leave blank to use its saved address."
                )
                .font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.72))
            }
            HStack {
                Button("Cancel", action: close)
                Spacer()
                Button("Save") {
                    store.updateEssentialPreview(tab.id, settings: configuration); close()
                }
                .disabled(!valid).keyboardShortcut(.defaultAction)
            }.buttonStyle(.bordered)
        }.padding(20).frame(width: min(360, sizeLimit.width))
            .onChange(of: available) { _, value in if !value { close() } }
    }
}
