import AppKit
import AvenCore

extension AvenStore {
    public func spaceSharingText(_ id: UUID) -> String? {
        guard !isPrivate, !isSpaceLocked(id),
            let space = workspace.spaces.first(where: { $0.id == id }), space.protection == nil
        else { return nil }
        let links = space.selectionOrder(includingHidden: true).compactMap { id -> String? in
            guard let tab = space.tabs.first(where: { $0.id == id }) else { return nil }
            let url = tab.pinnedURL ?? tab.url
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else {
                return nil
            }
            return "\(tab.displayTitle)\n\(NavigationInput.withoutCredentials(url).absoluteString)"
        }
        guard !links.isEmpty else { return nil }
        return ([space.name] + links).joined(separator: "\n\n")
    }

    public func copySpaceLinks(_ id: UUID) {
        guard let text = spaceSharingText(id) else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            showToast("Space links copied", symbol: "link")
        }
    }
}
