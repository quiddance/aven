import AppKit
import AvenCore

extension AvenStore {
    public func spaceSharingText(_ id: UUID) -> String? {
        guard !isPrivate, !isSpaceLocked(id) else { return nil }
        return workspace.spaces.first { $0.id == id }?.webLinksText
    }

    public func copySpaceLinks(_ id: UUID) {
        guard let text = spaceSharingText(id) else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            showToast("Space links copied", symbol: "link")
        }
    }
}
