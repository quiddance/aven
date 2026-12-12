import AvenBridge
import Foundation

extension AvenStore {
    @discardableResult
    public func pasteMediaText(_ text: String) async -> Bool {
        guard librarySection == .media, !text.isEmpty, text.utf8.count <= 262_144,
            let tab = selectedTab, let page = selectedPage, !page.loading
        else { return false }
        let url = page.committedURL
        page.focus()
        try? await Task.sleep(for: .milliseconds(30))
        guard !Task.isCancelled, librarySection == .media, selectedTab?.id == tab.id,
            selectedPage === page, page.committedURL == url, !isSpaceLocked(space.id), !page.accessLocked
        else { return false }
        guard page.insertMediaText(text) else {
            showToast("Click an input on the page, then double-click the text again.", symbol: "text.cursor")
            return false
        }
        return true
    }
}
