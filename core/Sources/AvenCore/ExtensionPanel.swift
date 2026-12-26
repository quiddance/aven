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

    package typealias Decision = ExtensionPanelDecision

    package func toggle(
        _ id: String, current: Self?, openTarget: Self?, openID: String?
    ) -> Decision {
        Decision.resolve(id, current: current == self, ownsPanel: openTarget == self, openID: openID)
    }
}

package enum ExtensionPanelDecision: Int32 {
    case discard, present, dismiss

    package static func resolve(
        _ id: String, current: Bool, ownsPanel: Bool, openID: String?
    ) -> Self {
        guard current, !id.isEmpty else { return .discard }
        return ownsPanel && openID == id ? .dismiss : .present
    }
}
