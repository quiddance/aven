import AvenCore
import Foundation

/// Synchronous, non-persistent delivery. The UI decodes the bounded saved bytes
/// and uses a globe if unsupported. Live page images need a separate adapter.
struct DesktopSidebarIcon: CustomReflectable {
    enum Role: String, Encodable { case pin, regular }

    let metadata: Data
    let image: Data
    var customMirror: Mirror { Mirror(self, children: [:]) }

    private struct Frame: Encodable {
        let version = 1
        let window, space, presentation, tab: UUID
        let revision: UInt64
        let style: String
        let role: Role?
        let label, help: String?
        let kind, icon: String
    }

    init?(
        page: AvenTab, source: DesktopDynamicPreview.Source, presentation: UUID, revision: UInt64,
        previewAvailable: Bool, role: Role? = nil
    ) {
        let label, help: String?
        if role != nil {
            label = nil
            help = nil
        } else {
            let title =
                page.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Untitled Tab" : page.displayTitle
            let name = (page.isSharedEssential ? "Shared Essential " : "Essential ") + title
            guard name.utf8.count <= 4096,
                !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
            label = name
            let tooltip: String
            switch source.host {
            case .mac: tooltip = page.isSharedEssential ? title + " · Shared across Spaces" : title
            case .windows: tooltip = previewAvailable ? "" : (page.isSharedEssential ? name : title)
            }
            guard tooltip.utf8.count <= 4096 else { return nil }
            help = tooltip
        }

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
            role: role, label: label, help: help, kind: kind, icon: icon)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 32768 else { return nil }
        metadata = data
        image = bytes
    }
}

/// Bounded to one presentation. Even a withdrawal keeps its revision, so a
/// delayed completion cannot revive an older image. No image data is retained.
struct DesktopRowIconBudget {
    private var slots: [UUID: (revision: UInt64, bytes: Int)] = [:]

    func revision(_ tab: UUID) -> UInt64 { slots[tab]?.revision ?? 0 }

    func hasRoom(for tab: UUID) -> Bool { slots[tab] != nil || slots.count < 256 }

    mutating func issue(_ tab: UUID, revision: UInt64) -> Bool {
        guard revision > (slots[tab]?.revision ?? 0), hasRoom(for: tab) else { return false }
        slots[tab] = (revision, 0)
        return true
    }

    mutating func reserve(_ tab: UUID, revision: UInt64, bytes: Int) -> Bool {
        guard slots[tab]?.revision == revision, (0...desktopFaviconByteLimit).contains(bytes) else { return false }
        // A Mac completion replaces the original reservation with the prepared PNG size.
        let others = slots.reduce(0) { $0 + ($1.key == tab ? 0 : $1.value.bytes) }
        guard bytes <= (8 << 20) - others else { return false }
        slots[tab] = (revision, bytes)
        return true
    }
}
