import AvenBridge
import AvenKit
import SwiftUI

struct SidebarMediaControls: View {
    @ObservedObject var store: AvenStore

    var body: some View {
        VStack(spacing: 4) {
            ForEach(store.mediaTabs) { tab in
                TabMediaControls(tab: tab, store: store)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Media Controls")
    }
}

private struct TabMediaControls: View {
    let tab: AvenTab
    @ObservedObject var store: AvenStore
    private var page: AVPage? { store.pages[tab.id] }
    private var muted: Bool { page?.audioMuted ?? (tab.muted == true) }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                store.selectTab(tab.id)
            } label: {
                HStack(spacing: 8) {
                    TabFavicon(tab: tab, store: store)
                    Text(tab.displayTitle)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(AvenButtonStyle(layout: .row))
            .help("Switch to \(tab.displayTitle)")
            .accessibilityLabel("Switch to \(tab.displayTitle)")

            HStack(spacing: 0) {
                if page?.mediaKind == .audio {
                    control(
                        symbol: "backward.end.fill", label: "Previous Track",
                        enabled: page?.canGoToPreviousTrack == true, action: .previousTrack)
                    control(
                        symbol: page?.mediaPlaying == true ? "pause.fill" : "play.fill",
                        label: page?.mediaPlaying == true ? "Pause" : "Play",
                        enabled: page?.canTogglePlayback == true, action: .togglePlayback)
                    control(
                        symbol: "forward.end.fill", label: "Next Track",
                        enabled: page?.canGoToNextTrack == true, action: .nextTrack)
                }
                Button {
                    store.toggleMute(tab.id)
                } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .buttonStyle(AvenButtonStyle(layout: .icon(26)))
                .help(muted ? "Unmute Tab" : "Mute Tab")
                .accessibilityLabel(muted ? "Unmute Tab" : "Mute Tab")
            }
            .font(.system(size: 11, weight: .medium))
        }
        .padding(8)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Media: \(tab.displayTitle)")
    }

    private func control(symbol: String, label: String, enabled: Bool, action: AVPageAction) -> some View {
        Button {
            page?.perform(action)
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(26)))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(label)
        .accessibilityLabel(label)
    }
}
