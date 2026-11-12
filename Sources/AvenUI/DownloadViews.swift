import AppKit
import AvenKit
import SwiftUI
import QuartzCore
import UniformTypeIdentifiers
import QuickLookThumbnailing

struct DownloadButton: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    let open: () -> Void
    var body: some View {
        Button(action: open) { DownloadProgress(downloads: downloads) }
            .buttonStyle(AvenButtonStyle(layout: .icon(28))).foregroundStyle(.secondary).help("Downloads")
            .accessibilityLabel(downloads.active.isEmpty ? "Downloads" : "Downloads, \(downloads.active.count) in progress")
            .accessibilityValue(downloads.overallProgress.map { "\(Int($0 * 100)) percent" } ?? "")
    }
}

struct DownloadProgress: View {
    @ObservedObject var downloads: DownloadStore
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            if downloads.active.isEmpty { Image(systemName: "arrow.down.circle").font(.system(size: size)) }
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
                Image(systemName: downloads.active.allSatisfy(\.paused) ? "pause.fill" : "arrow.down").font(.system(size: size / 2, weight: .semibold))
            }
        }.frame(width: size, height: size)
            .background(DownloadLandingPad(flight: downloads.flight, reducedMotion: reduceMotion))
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

struct DownloadList: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var downloads: DownloadStore
    let media: Bool
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(media ? "Search Media…" : "Search Downloads…", text: $downloads.filter.query).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
                    if !downloads.filter.query.isEmpty { Button { downloads.filter.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(AvenButtonStyle(layout: .icon(28))).accessibilityLabel("Clear Search") }
                }.padding(.horizontal, 13).frame(height: 42).background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 13))
                Menu {
                    Button("All Downloads") { var filter = DownloadFilter(); filter.query = downloads.filter.query; filter.mediaOnly = media; downloads.filter = filter }
                    Divider()
                    Menu("Profile") {
                        Toggle("All Profiles", isOn: Binding(get: { downloads.filter.profile == nil }, set: { if $0 { downloads.filter.profile = nil } }))
                        ForEach(store.workspace.profiles) { profile in Toggle(profile.name, isOn: Binding(get: { downloads.filter.profile == profile.id }, set: { if $0 { downloads.filter.profile = profile.id } })) }
                    }
                    Menu("Status") {
                        Toggle("All States", isOn: Binding(get: { downloads.filter.state == nil }, set: { if $0 { downloads.filter.state = nil } }))
                        ForEach([DownloadState.running,.complete,.cancelled,.interrupted], id: \.rawValue) { state in
                            Toggle(statusName(state), isOn: Binding(get: { downloads.filter.state == state }, set: { if $0 { downloads.filter.state = state } }))
                        }
                    }
                    Menu("File Type") {
                        ForEach(DownloadKind.allCases.filter { !media || [.all,.image,.video,.audio].contains($0) }, id: \.rawValue) { kind in
                            Toggle(kind == .all ? "All Types" : kind.rawValue.capitalized, isOn: Binding(get: { downloads.filter.kind == kind }, set: { if $0 { downloads.filter.kind = kind } }))
                        }
                    }
                } label: { Label("Filter", systemImage: "line.3.horizontal.decrease.circle").font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).frame(height: 42).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12)) }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .row, radius: 12))
                .fixedSize()
            }.padding(.horizontal, 20).padding(.top, 48)
            if let failure = downloads.failure { Text(failure).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20) }
            ScrollView {
                if downloads.items.isEmpty {
                    ContentUnavailableView(downloads.filter.query.isEmpty ? (media ? "No Media Yet" : "No Downloads Yet") : "No Matches", systemImage: media ? "photo.on.rectangle" : "arrow.down.circle", description: Text(downloads.filter.query.isEmpty ? "Your downloaded files will appear here." : "Try another name, source, or filter."))
                        .padding(.top, 80)
                } else if media {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14)], spacing: 18) {
                        ForEach(downloads.items) { item in
                            VStack(alignment: .leading, spacing: 7) {
                                DownloadThumbnail(url: item.previewURL)
                                    .id(item.previewURL)
                                    .frame(height: 116).frame(maxWidth: .infinity)
                                    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12)).clipped()
                                Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(item.host).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }.padding(6)
                                .background(.primary.opacity(downloads.selection?.id == item.id ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 12))
                                .modifier(SidebarHover(radius: 12)).contentShape(Rectangle()).onTapGesture { downloads.select(item) }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(downloads.selection?.id == item.id ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { downloads.select(item) }
                                .contextMenu { DownloadActions(store: store, item: item) }
                                .onAppear { loadAfter(item) }
                        }
                    }.padding(20)
                } else {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(downloads.items.enumerated()), id: \.element.id) { index, item in
                            if index == 0 || !Calendar.current.isDate(item.started, inSameDayAs: downloads.items[index - 1].started) {
                                Text(day(item.started)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 20).padding(.bottom, 8).padding(.leading, 8)
                            }
                            DownloadRow(store: store, item: item, selected: downloads.selection?.id == item.id, select: { downloads.select(item) }).onAppear { loadAfter(item) }
                        }
                    }.padding(.horizontal, 20).padding(.bottom, 20)
                }
                if downloads.hasMore { ProgressView().controlSize(.small).padding() }
            }.scrollIndicators(.hidden)
        }.onAppear { configure() }.onChange(of: media) { configure() }
    }
    private func configure() { downloads.filter.mediaOnly = media; if media && ![.all,.image,.video,.audio].contains(downloads.filter.kind) { downloads.filter.kind = .all } }
    private func loadAfter(_ item: DownloadRecord) { if downloads.items.suffix(12).contains(where: { $0.id == item.id }) { downloads.loadMore() } }
    private func statusName(_ state: DownloadState) -> String { switch state { case .running: "In Progress"; case .complete: "Completed"; case .cancelled: "Cancelled"; case .interrupted: "Interrupted" } }
    private func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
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
        if item.blocked { return "Blocked by Chromium’s download protection" }
        if item.state == .cancelled { return "Cancelled" }
        if item.state == .interrupted { return "Interrupted" }
        if item.state == .running {
            let received = ByteCountFormatter.string(fromByteCount: item.received, countStyle: .file)
            let total = item.total > 0 ? " of " + ByteCountFormatter.string(fromByteCount: item.total, countStyle: .file) : ""
            return (item.paused ? "Paused · " : "") + received + total
        }
        let type = UTType(filenameExtension: URL(fileURLWithPath: item.path).pathExtension)?.localizedDescription ?? item.kind.rawValue.capitalized
        return type + (item.host.isEmpty ? "" : " from " + item.host)
    }
    var body: some View {
        row.contextMenu { DownloadActions(store: store, item: item) }
            .accessibilityElement(children: .contain).accessibilityLabel(item.name + ", " + detail)
            .accessibilityAddTraits(select != nil || item.state == .complete && !item.blocked ? .isButton : [])
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction { activate() }
    }
    private var row: some View {
        HStack(spacing: 11) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable().scaledToFit().frame(width: compact ? 25 : 28, height: compact ? 30 : 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.system(size: compact ? 12 : 13, weight: .medium)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if item.state == .running { ProgressView(value: item.progress).controlSize(.mini).tint(.primary.opacity(0.65)) }
            }
            Spacer(minLength: 0)
            if hovered {
                if item.state == .running || item.canResume {
                    Button { store.downloadAction(item.paused || item.state == .interrupted ? "resume" : "pause", item: item) } label: { Image(systemName: item.paused || item.state == .interrupted ? "play.fill" : "pause.fill") }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help(item.paused ? "Resume" : "Pause")
                } else if item.state == .complete && !item.blocked {
                    Button { store.downloadAction("reveal", item: item) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help("Show in Finder")
                }
            }
        }.padding(.horizontal, 9).frame(height: item.state == .running ? 65 : 55)
            .background(.primary.opacity(selected ? 0.12 : hovered ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle()).onHover { hovered = $0 }.onTapGesture { activate() }
            .animation(.easeOut(duration: 0.14), value: hovered)
    }
    private func activate() {
        if let select { select() }
        else if item.state == .complete && !item.blocked { store.downloadAction("open", item: item) }
    }
}

private struct DownloadActions: View {
    @ObservedObject var store: AvenStore
    let item: DownloadRecord
    var body: some View {
        if item.state == .complete && !item.blocked {
            Button("Open") { store.downloadAction("open", item: item) }
            Button("Show in Finder") { store.downloadAction("reveal", item: item) }
        }
        if item.state == .running {
            Button(item.paused ? "Resume" : "Pause") { store.downloadAction(item.paused ? "resume" : "pause", item: item) }
            Button("Cancel Download") { store.downloadAction("cancel", item: item) }
        } else if item.canResume { Button("Resume") { store.downloadAction("resume", item: item) } }
        if !item.isScreenshot { Button("Copy Download Link") { store.copyLink(item.source) } }
        Divider()
        Button("Remove from List") { store.downloadAction("remove", item: item) }
    }
}

private struct DownloadThumbnail: View {
    let url: URL?
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "doc").font(.system(size: 24)).foregroundStyle(.secondary)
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

private struct DownloadLandingPad: NSViewRepresentable {
    let flight: DownloadFlight?
    let reducedMotion: Bool
    func makeNSView(context: Context) -> LandingView { LandingView() }
    func updateNSView(_ view: LandingView, context: Context) {
        guard !reducedMotion, let flight, view.last != flight.id else { return }
        view.last = flight.id
        DispatchQueue.main.async { view.fly(from: flight.origin) }
    }
    final class LandingView: NSView {
        var last: UUID?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func fly(from screenPoint: NSPoint) {
            guard let window, let content = window.contentView else { return }
            let overlay = LandingView(frame: content.bounds); overlay.autoresizingMask = [.width,.height]; overlay.wantsLayer = true
            content.addSubview(overlay, positioned: .above, relativeTo: nil)
            let start = overlay.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            let end = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: overlay)
            let path = CGMutablePath(); path.move(to: start)
            path.addQuadCurve(to: end, control: CGPoint(x: start.x + (end.x - start.x) * 0.25, y: max(start.y, end.y) + 130))
            let layer = CALayer(); layer.bounds = CGRect(x: 0, y: 0, width: 26, height: 30); layer.position = end
            layer.contents = NSImage(systemSymbolName: "doc.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [.white]))?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            layer.shadowColor = NSColor.black.cgColor; layer.shadowOpacity = 0.35; layer.shadowRadius = 4
            layer.contentsGravity = .resizeAspect; overlay.layer?.addSublayer(layer)
            let move = CAKeyframeAnimation(keyPath: "position"); move.path = path
            let scale = CAKeyframeAnimation(keyPath: "transform.scale"); scale.values = [1,0.9,0.3]; scale.keyTimes = [0,0.7,1]
            let opacity = CAKeyframeAnimation(keyPath: "opacity"); opacity.values = [0,1,1,0]; opacity.keyTimes = [0,0.12,0.82,1]
            let group = CAAnimationGroup(); group.animations = [move,scale,opacity]; group.duration = 0.65
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.1, 0.67, 1)
            CATransaction.begin(); CATransaction.setCompletionBlock { overlay.removeFromSuperview() }
            layer.add(group, forKey: "AvenDownloadFlight"); CATransaction.commit()
        }
    }
}
