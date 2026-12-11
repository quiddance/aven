import AppKit
import AvenKit
import SwiftUI
import UniformTypeIdentifiers
import QuickLookThumbnailing

struct DownloadButton: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrivals = 0

    private var flight: DownloadFlight? {
        guard store.sidebarShown, store.librarySection == nil,
            downloads.flight?.owner == ObjectIdentifier(store)
        else { return nil }
        return downloads.flight
    }

    var body: some View {
        let reducedMotion = reduceMotion
        Button(action: open) { DownloadProgress(downloads: downloads) }
            .buttonStyle(AvenButtonStyle(layout: .icon(28))).foregroundStyle(.secondary).help("Downloads")
            .accessibilityLabel(
                downloads.active.isEmpty ? "Downloads" : "Downloads, \(downloads.active.count) in progress"
            )
            .accessibilityValue(downloads.overallProgress.map { "\(Int($0 * 100)) percent" } ?? "")
            .keyframeAnimator(initialValue: 1.0, trigger: arrivals) { content, scale in
                content.scaleEffect(reducedMotion ? 1 : scale)
            } keyframes: { _ in
                CubicKeyframe(1.14, duration: 0.09)
                CubicKeyframe(0.97, duration: 0.12)
                CubicKeyframe(1, duration: 0.13)
            }
            .background(
                DownloadLandingPad(flight: flight, reducedMotion: reduceMotion) { arrivals &+= 1 }
                    .accessibilityHidden(true))
    }
}

struct DownloadProgress: View {
    @ObservedObject var downloads: DownloadStore
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            if downloads.active.isEmpty { Image(avenSymbol: "arrow.down.circle", size: size) }
            else {
                Circle().stroke(.primary.opacity(0.15), lineWidth: 2)
                if let progress = downloads.overallProgress {
                    Circle().trim(from: 0, to: progress).stroke(.primary.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || downloads.active.allSatisfy(\.paused))) { time in
                        Circle().trim(from: 0, to: 0.28).stroke(.primary.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(reduceMotion ? -90 : time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
                    }
                }
                Image(avenSymbol: 
                    downloads.active.allSatisfy(\.paused) ? "pause.fill" : "arrow.down", size: size / 2,
                    weight: .semibold)
            }
        }.frame(width: size, height: size)
    }
}

struct RecentDownloads: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    var body: some View {
        VStack(spacing: 4) {
            if downloads.recent.isEmpty { Text("No recent downloads").font(.callout).foregroundStyle(.secondary).padding(18) }
            ForEach(downloads.recent) { item in DownloadRow(store: store, item: item, compact: true) }
        }.padding(.horizontal, 8).padding(.top, 30)
    }
}

struct DownloadFilterMenu: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    let media: Bool

    var body: some View {
        Menu {
            Button("All Downloads") { downloads.filter = downloads.filter.resetting(mediaOnly: media) }
            Divider()
            Menu("Profile") {
                Toggle(
                    "All Profiles",
                    isOn: Binding(
                        get: { downloads.filter.profile == nil }, set: { if $0 { downloads.filter.profile = nil } }))
                ForEach(store.presentationWorkspace.profiles) { profile in
                    Toggle(
                        profile.name,
                        isOn: Binding(
                            get: { downloads.filter.profile == profile.id },
                            set: { if $0 { downloads.filter.profile = profile.id } }))
                }
            }
            Menu("Status") {
                Toggle(
                    "All States",
                    isOn: Binding(
                        get: { downloads.filter.state == nil }, set: { if $0 { downloads.filter.state = nil } }))
                ForEach(DownloadState.allCases, id: \.rawValue) { state in
                    Toggle(
                        state.title,
                        isOn: Binding(
                            get: { downloads.filter.state == state },
                            set: { if $0 { downloads.filter.state = state } }))
                }
            }
            Menu("File Type") {
                ForEach(DownloadKind.visible(mediaOnly: media), id: \.rawValue) { kind in
                    Toggle(
                        kind == .all ? "All Types" : kind.rawValue.capitalized,
                        isOn: Binding(
                            get: { downloads.filter.kind == kind }, set: { if $0 { downloads.filter.kind = kind } }))
                }
            }
        } label: {
            Label("Filter", avenSymbol: "line.3.horizontal.decrease.circle").font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12).frame(height: 42).background(
                    .primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .row, radius: 12))
        .fixedSize()
    }
}

struct DownloadList: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    let media: Bool
    let query: String
    var body: some View {
        VStack(spacing: 8) {
            if let failure = downloads.failure {
                Text(failure).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12)
            }
            ScrollView {
                if downloads.items.isEmpty {
                    AvenUnavailableView(
                        downloads.filter.query.isEmpty ? (media ? "No Media Yet" : "No Downloads Yet") : "No Matches",
                        avenSymbol: media ? "photo.on.rectangle" : "arrow.down.circle",
                        description: Text(
                            downloads.filter.query.isEmpty
                                ? "Your downloaded files will appear here." : "Try another name, source, or filter.")
                    )
                    .padding(.top, 80)
                } else if media {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14)], spacing: 18) {
                        ForEach(downloads.items) { item in
                            VStack(alignment: .leading, spacing: 7) {
                                DownloadThumbnail(url: item.previewURL)
                                    .id(item.previewURL)
                                    .frame(height: 116).frame(maxWidth: .infinity)
                                    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                                    .clipped()
                                Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(item.host).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }.padding(6)
                                .background(
                                    .primary.opacity(downloads.selection?.id == item.id ? 0.12 : 0),
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                                .modifier(SidebarHover(radius: 12)).contentShape(Rectangle()).onTapGesture {
                                    downloads.select(item)
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(
                                    downloads.selection?.id == item.id ? [.isButton, .isSelected] : .isButton
                                )
                                .accessibilityAction { downloads.select(item) }
                                .contextMenu { DownloadActions(store: store, item: item) }
                                .onAppear { loadAfter(item) }
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 20)
                } else {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(downloads.items.enumerated()), id: \.element.id) { index, item in
                            if index == 0
                                || !Calendar.current.isDate(
                                    item.started, inSameDayAs: downloads.items[index - 1].started)
                            {
                                Text(DownloadPresentation.day(item.started)).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary).padding(.top, index == 0 ? 0 : 20).padding(.bottom, 8)
                                    .padding(
                                        .leading, 8)
                            }
                            DownloadRow(
                                store: store, item: item, selected: downloads.selection?.id == item.id,
                                select: { downloads.select(item) }
                            ).onAppear { loadAfter(item) }
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 20)
                }
                if downloads.hasMore { ProgressView().controlSize(.small).padding() }
            }.scrollIndicators(.hidden)
        }.onAppear { configure() }.onChange(of: media) { configure() }
            .onChange(of: query, initial: true) { downloads.filter.query = query }
    }
    private func configure() { downloads.filter.configure(mediaOnly: media) }
    private func loadAfter(_ item: DownloadRecord) {
        if DownloadPresentation.shouldLoadMore(item.id, tail: downloads.items.lazy.map(\.id)) { downloads.loadMore() }
    }
}

struct DownloadRow: View {
    @ObservedObject var store: AvenStore
    let item: DownloadRecord
    var compact = false
    var selected = false
    var select: (() -> Void)?
    @State private var hovered = false
    private var detail: String {
        item.presentation.detail(
            received: item.received, total: item.total, type: item.fileTypeDescription, host: item.host)
    }
    var body: some View {
        Group {
            if select != nil {
                row.onTapGesture(count: 2) {
                    activate()
                    openFile()
                }.onTapGesture { activate() }
            } else {
                row.onTapGesture { activate() }
            }
        }.contextMenu { DownloadActions(store: store, item: item) }
            .accessibilityElement(children: .contain).accessibilityLabel(item.name + ", " + detail)
            .accessibilityAddTraits(select != nil || item.presentation.canOpen ? .isButton : [])
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction { activate() }
    }
    private var row: some View {
        HStack(spacing: 11) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable().scaledToFit().frame(
                width: compact ? 25 : 28, height: compact ? 30 : 34
            ).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.system(size: compact ? 12 : 13, weight: .medium)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if item.state == .running {
                    ProgressView(value: item.progress).controlSize(.mini).tint(.primary.opacity(0.65))
                }
            }
            Spacer(minLength: 0)
            if hovered {
                switch item.presentation.rowControl {
                case .playback(let action, let resumes):
                    Button {
                        store.downloadAction(action, item: item)
                    } label: {
                        Image(avenSymbol: resumes ? "play.fill" : "pause.fill")
                    }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help(item.paused ? "Resume" : "Pause")
                        .accessibilityLabel(item.paused ? "Resume Download" : "Pause Download")
                case .reveal:
                    if compact {
                        Button {
                            store.downloadAction("reveal", item: item)
                        } label: {
                            Image(avenSymbol: "magnifyingglass")
                        }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Show in Finder")
                            .accessibilityLabel("Show \(item.name) in Finder")
                    }
                case .none:
                    EmptyView()
                }
            }
            if !compact {
                Menu {
                    DownloadActions(store: store, item: item)
                } label: {
                    Image(avenSymbol: "ellipsis")
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .icon(28)))
                .help("Download Actions").accessibilityLabel("Actions for \(item.name)")
            }
        }.padding(.horizontal, 9).frame(height: item.state == .running ? 65 : 55)
            .background(.primary.opacity(selected ? 0.12 : hovered ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle()).onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.14), value: hovered)
    }
    private func activate() {
        if let select { select() } else { openFile() }
    }
    private func openFile() {
        guard item.presentation.canOpen else { return }
        store.downloadAction("open", item: item)
    }
}

private struct DownloadActions: View {
    @ObservedObject var store: AvenStore
    let item: DownloadRecord
    var body: some View {
        ForEach(item.presentation.contextActions(isScreenshot: item.isScreenshot), id: \.self) { action in
            if action == .remove { Divider() }
            Button(
                action == .open
                    ? "Open \(item.fileTypeDescription)" : action == .remove ? "Hide from Aven" : action.title
            ) {
                guard store.isProfileAccessible(item.profile) else { return }
                if action == .copyLink {
                    store.copyLink(item.source)
                } else {
                    store.downloadAction(action.rawValue, item: item)
                }
            }
            .disabled(
                ((action == .open || action == .reveal) && item.previewURL == nil)
                    || (action == .remove && item.state == .running))
            if action == .open {
                Button("Copy \(item.fileTypeDescription)") { store.downloadAction("copy", item: item) }
                    .disabled(item.previewURL == nil)
            }
        }
        if item.presentation.canOpen {
            Button("Move to Trash", role: .destructive) { store.downloadAction("trash", item: item) }
                .disabled(item.previewURL == nil)
        }
    }
}

struct DownloadThumbnail: View {
    let url: URL?
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(avenSymbol: "doc", size: 24).foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            guard let url else { return }
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 320, height: 220), scale: 2, representationTypes: .thumbnail)
            let result: NSImage? = await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    continuation.resume(returning: representation?.nsImage)
                }
            }
            guard !Task.isCancelled, let result else { return }
            image = result
        }
    }
}

extension DownloadRecord {
    var fileTypeDescription: String {
        let suffix = URL(fileURLWithPath: path.isEmpty ? name : path).pathExtension
        let type = UTType(filenameExtension: suffix) ?? UTType(mimeType: mime)
        return type?.localizedDescription ?? "File"
    }

    var presentation: DownloadPresentation {
        DownloadPresentation(state: state, blocked: blocked, paused: paused, canResume: canResume)
    }
}
