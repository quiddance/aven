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
    private var media: TabMediaPresentation { store.mediaPresentation(for: tab) }
    private var muted: Bool { media.muted }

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
                if media.audio {
                    control(
                        symbol: "backward.end.fill", label: "Previous Track",
                        action: .previous)
                    control(
                        symbol: media.playing ? "pause.fill" : "play.fill",
                        label: media.playing ? "Pause" : "Play",
                        action: .togglePlayback)
                    control(
                        symbol: "forward.end.fill", label: "Next Track",
                        action: .next)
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

    private func control(symbol: String, label: String, action: TabMediaCommand) -> some View {
        let enabled = media.allows(action)
        return Button {
            store.performMediaCommand(action, tabID: tab.id)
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
