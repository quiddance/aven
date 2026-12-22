import AvenBridge
import AvenKit
import SwiftUI

struct SidebarMediaControls: View {
    @ObservedObject var store: AvenStore
    let captures: [DeviceCapture]
    @State private var hoveredTab: UUID?

    var body: some View {
        VStack(spacing: 4) {
            if captures.count > 2 {
                ScrollView {
                    captureRows
                }
                .frame(height: 100)
            } else {
                captureRows
            }
            ForEach(store.mediaTabs) { tab in
                TabMediaControls(tab: tab, store: store, hovered: hoveredTab == tab.id)
                    .onHover { inside in
                        if inside { hoveredTab = tab.id } else if hoveredTab == tab.id { hoveredTab = nil }
                    }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Media Controls")
    }

    private var captureRows: some View {
        VStack(spacing: 4) {
            ForEach(captures) { source in
                DeviceCaptureRow(source: source, store: store)
            }
        }
    }
}

private struct DeviceCaptureRow: View {
    let source: DeviceCapture
    @ObservedObject var store: AvenStore

    private var name: String {
        let title = source.tab.displayTitle
        guard let host = source.host, host != title else { return title }
        return "\(title) · \(host)"
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                store.selectCapture(source)
            } label: {
                HStack(spacing: 6) {
                    if source.camera { Image(avenSymbol: "camera").foregroundStyle(.green) }
                    if source.microphone { Image(avenSymbol: "microphone").foregroundStyle(.orange) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(source.tab.displayTitle).font(.system(size: 12, weight: .medium))
                        if let host = source.host {
                            Text(host).font(.system(size: 10)).foregroundStyle(.secondary).truncationMode(.middle)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(AvenButtonStyle(layout: .row))
            .help("\(source.devices) session · Switch to \(name)")
            .accessibilityLabel("\(source.devices) session. Switch to \(name)")
            Button("Stop") { store.stopCapture(source) }
                .buttonStyle(AvenButtonStyle())
                .fixedSize()
                .help("Stop using \(source.devices.lowercased()) in \(name)")
                .accessibilityLabel("Stop using \(source.devices.lowercased()) in \(name)")
        }
        .font(.system(size: 12, weight: .medium))
        .padding(6)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct TabMediaControls: View {
    let tab: AvenTab
    @ObservedObject var store: AvenStore
    let hovered: Bool
    @FocusState private var focusedControl: Control?
    @State private var accessibilityExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Control: Hashable {
        case title, pictureInPicture, dismiss, source, previous, playback, next, mute
    }
    private var media: TabMediaPresentation { store.mediaPresentation(for: tab) }
    private var expanded: Bool { hovered || focusedControl != nil || accessibilityExpanded }
    private var page: AVPage? { store.pages[tab.id] }
    private var canFloat: Bool { store.canFloatMedia(tab.id) }
    private var pipTitle: String { page?.pictureInPicture == true ? "Exit Picture in Picture" : "Picture in Picture" }

    var body: some View {
        VStack(spacing: 4) {
            if expanded {
                HStack(spacing: 2) {
                    Button {
                        store.selectTab(tab.id)
                    } label: {
                        Text(tab.displayTitle)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(AvenButtonStyle(layout: .row))
                    .focused($focusedControl, equals: .title)
                    .help(tab.displayTitle)
                    .accessibilityLabel("Switch to \(tab.displayTitle)")
                    Button {
                        store.toggleMediaPictureInPicture(tab.id)
                    } label: {
                        Image(avenSymbol: page?.pictureInPicture == true ? "pip.exit" : "pip.enter")
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .focused($focusedControl, equals: .pictureInPicture)
                    .disabled(!canFloat).opacity(canFloat ? 1 : 0.35)
                    .help(canFloat ? pipTitle : "Picture in Picture is unavailable for this media")
                    .accessibilityLabel(pipTitle)
                    Button {
                        store.dismissMediaControls(tab.id)
                    } label: {
                        Image(avenSymbol: "xmark")
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .focused($focusedControl, equals: .dismiss)
                    .help(
                        media.playing && media.allows(.togglePlayback)
                            ? "Pause and dismiss controls" : "Dismiss controls"
                    )
                    .accessibilityLabel("Dismiss media controls for \(tab.displayTitle)")
                }
                .transition(.opacity)
            }
            HStack(spacing: 0) {
                Button {
                    store.selectTab(tab.id)
                } label: {
                    TabFavicon(tab: tab, store: store)
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                .focused($focusedControl, equals: .source)
                .help("Switch to \(tab.displayTitle)")
                .accessibilityLabel("Switch to \(tab.displayTitle)")
                Spacer(minLength: 0)
                control(symbol: "backward.end.fill", label: "Previous Track", action: .previous, focus: .previous)
                Spacer(minLength: 0)
                control(
                    symbol: media.playing ? "pause.fill" : "play.fill",
                    label: media.playing ? "Pause" : "Play", action: .togglePlayback, focus: .playback)
                Spacer(minLength: 0)
                control(symbol: "forward.end.fill", label: "Next Track", action: .next, focus: .next)
                Spacer(minLength: 0)
                Button {
                    store.toggleMute(tab.id)
                } label: {
                    Image(avenSymbol: media.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                .focused($focusedControl, equals: .mute)
                .help(media.muted ? "Unmute Tab" : "Mute Tab")
                .accessibilityLabel(media.muted ? "Unmute Tab" : "Mute Tab")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(8)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: expanded)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Media: \(tab.displayTitle)")
        .accessibilityAction(named: Text(accessibilityExpanded ? "Hide Media Details" : "Show Media Details")) {
            accessibilityExpanded.toggle()
        }
    }

    private func control(symbol: String, label: String, action: TabMediaCommand, focus: Control) -> some View {
        let enabled = media.allows(action)
        return Button {
            store.performMediaCommand(action, tabID: tab.id)
        } label: {
            Image(avenSymbol: symbol)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(28)))
        .focused($focusedControl, equals: focus)
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
        .help(label)
        .accessibilityLabel(label)
    }
}
