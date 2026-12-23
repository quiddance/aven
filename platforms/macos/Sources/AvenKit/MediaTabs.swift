import AvenBridge
import AvenCore
import Foundation

extension AvenStore {
    public var mediaTabs: [AvenTab] {
        workspace.mediaTabs { id in
            guard let page = pages[id], !page.accessLocked, tab(id) != nil else { return false }
            return !page.meeting && page.mediaKind != .none
                && engineOwner.dismissedMedia[id]?.page != ObjectIdentifier(page)
        }
    }

    package func mediaPresentation(for tab: AvenTab) -> TabMediaPresentation {
        let page = pages[tab.id]
        return TabMediaPresentation(
            available: page.map { !$0.meeting && $0.mediaKind != .none && !$0.accessLocked } == true
                && self.tab(tab.id) != nil,
            muted: page?.audioMuted ?? (tab.muted == true),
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

    package func canFloatMedia(_ id: UUID) -> Bool {
        guard tab(id) != nil, let page = pages[id], !page.accessLocked else { return false }
        return page.pictureInPicture || (page.meeting ? page.canFloatMeeting : page.mediaKind == .video)
    }

    package func toggleMediaPictureInPicture(_ id: UUID) {
        guard canFloatMedia(id), let page = pages[id] else { return }
        page.perform(page.pictureInPicture ? .exitPictureInPicture : .pictureInPicture)
    }

    package func dismissMediaControls(_ id: UUID) {
        guard let tab = tab(id), let page = pages[id], mediaPresentation(for: tab).available else { return }
        let owner = engineOwner
        owner.objectWillChange.send()
        owner.dismissedMedia[id] = (
            ObjectIdentifier(page),
            MediaDismissal.visible.updated(available: true, playing: page.mediaPlaying, dismiss: true)
        )
        regularWindows?.notifyPageChange(id, page: page)
        if page.mediaPlaying && page.canTogglePlayback { page.perform(.togglePlayback) }
    }

    func updateMediaDismissal(_ id: UUID, page: AVPage) {
        let owner = engineOwner
        guard let dismissal = owner.dismissedMedia[id] else { return }
        let state = dismissal.state.updated(
            available: dismissal.page == ObjectIdentifier(page) && page.mediaKind != .none, playing: page.mediaPlaying)
        if state == .visible {
            owner.dismissedMedia.removeValue(forKey: id)
        } else {
            owner.dismissedMedia[id]?.state = state
        }
    }
}
