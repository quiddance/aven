import Foundation

/// A toolbar request belongs to one live page. Window owners keep separate
/// instances, including when they share a workspace and profile.
package struct ExtensionPanelTarget<Page: Equatable>: Equatable {
    package let space: UUID
    package let profile: UUID
    package let tab: UUID
    package let page: Page

    package init(space: UUID, profile: UUID, tab: UUID, page: Page) {
        self.space = space
        self.profile = profile
        self.tab = tab
        self.page = page
    }

    package enum Decision {
        case present, dismiss, discard
    }

    package func toggle(
        _ id: String, current: Self?, openTarget: Self?, openID: String?
    ) -> Decision {
        guard current == self, !id.isEmpty else { return .discard }
        return openTarget == self && openID == id ? .dismiss : .present
    }
}
