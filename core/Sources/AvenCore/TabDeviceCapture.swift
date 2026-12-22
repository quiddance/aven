import Foundation

/// A live source. Device use is independent of playback, permissions and call state.
package struct TabDeviceCapture<PageID: Equatable>: Identifiable {
    package var id: UUID { tab.id }
    package let tab: AvenTab
    package let camera: Bool
    package let microphone: Bool
    private let page: PageID
    private let documentURL: URL?

    package init?(
        tab: AvenTab, page: PageID, documentURL: @autoclosure () -> URL?, camera: Bool, microphone: Bool
    ) {
        guard camera || microphone else { return nil }
        self.tab = tab
        self.page = page
        self.documentURL = documentURL()
        self.camera = camera
        self.microphone = microphone
    }

    package var host: String? { documentURL?.host }
    package var devices: String {
        if camera && microphone { return "Camera and microphone" }
        return camera ? "Camera" : "Microphone"
    }

    /// Recheck the tab, page object, URL and device set. Stop applies to the current streams on that tab.
    package func matches(_ other: Self) -> Bool {
        id == other.id && page == other.page && documentURL == other.documentURL
            && camera == other.camera && microphone == other.microphone
    }
}

extension Workspace {
    package func deviceCaptures<PageID>(
        windowTabs: [UUID]?, isLocked: (UUID) -> Bool, capture: (AvenTab) -> TabDeviceCapture<PageID>?
    ) -> [TabDeviceCapture<PageID>] {
        let members = windowTabs.map(Set.init)
        return spaces.flatMap { space -> [TabDeviceCapture<PageID>] in
            guard !isLocked(space.id) else { return [] }
            return space.tabs.compactMap { tab in
                guard members?.contains(tab.id) != false else { return nil }
                return capture(tab)
            }
        }
    }
}
