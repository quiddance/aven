import AvenBridge
import AvenCore
import Foundation

extension AvenStore {
    public var mediaTabs: [AvenTab] {
        workspace.mediaTabs { id in pages[id].map { $0.mediaKind != .none } ?? false }
    }

    package func mediaPresentation(for tab: AvenTab) -> TabMediaPresentation {
        let page = pages[tab.id]
        return TabMediaPresentation(
            audio: page?.mediaKind == .audio, muted: page?.audioMuted ?? (tab.muted == true),
            playing: page?.mediaPlaying == true, previous: page?.canGoToPreviousTrack == true,
            next: page?.canGoToNextTrack == true, toggle: page?.canTogglePlayback == true)
    }

    package func performMediaCommand(_ command: TabMediaCommand, tabID: UUID) {
        guard let tab = tab(tabID), mediaPresentation(for: tab).allows(command), let page = pages[tabID] else { return }
        switch command {
        case .previous: page.perform(.previousTrack)
        case .togglePlayback: page.perform(.togglePlayback)
        case .next: page.perform(.nextTrack)
        }
    }
}
