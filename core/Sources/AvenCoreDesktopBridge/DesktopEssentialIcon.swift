import AvenCore
import Foundation

/// Synchronous, non-persistent delivery. The UI decodes the bounded saved bytes
/// and uses a globe if unsupported. Live page images need a separate adapter.
struct DesktopEssentialIcon: CustomReflectable {
    let metadata: Data
    let image: Data
    var customMirror: Mirror { Mirror(self, children: [:]) }

    private struct Frame: Encodable {
        let version = 1
        let window, space, presentation, tab: UUID
        let revision: UInt64
        let style, label, help, kind, icon: String
    }

    init?(
        page: AvenTab, source: DesktopDynamicPreview.Source, presentation: UUID, revision: UInt64,
        previewAvailable: Bool
    ) {
        let title =
            page.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled Tab" : page.displayTitle
        let label = (page.isSharedEssential ? "Shared Essential " : "Essential ") + title
        guard label.utf8.count <= 4096,
            !label.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return nil }
        let help: String
        switch source.host {
        case .mac: help = page.isSharedEssential ? title + " · Shared across Spaces" : title
        case .windows: help = previewAvailable ? "" : (page.isSharedEssential ? label : title)
        }
        guard help.utf8.count <= 4096 else { return nil }

        let kind: String
        var icon = ""
        var bytes = Data()
        if page.folioID != nil {
            kind = "folio"
        } else if let custom = page.icon {
            guard custom.utf8.count <= 16384, !custom.isEmpty, desktopTabIconValid(custom),
                !custom.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
            kind = SpaceSymbols.presets.contains(where: { $0.symbol == custom }) ? "preset" : "emoji"
            icon = custom
        } else if let stored = page.desktopStoredFavicon {
            kind = "favicon"
            bytes = stored
        } else {
            kind = "globe"
        }
        let frame = Frame(
            window: source.state.windowID, space: source.state.spaceID,
            presentation: presentation, tab: page.id, revision: revision, style: source.host.rawValue,
            label: label, help: help, kind: kind, icon: icon)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 32768 else { return nil }
        metadata = data
        image = bytes
    }
}
