import AvenCore
import Foundation

/// A single list mount. Keep frames ephemeral and on the owning loop.
final class DesktopTabSwitcherTransfer {
    struct Row: Encodable, Equatable {
        let title: String
        let space: String

        static func == (lhs: Row, rhs: Row) -> Bool {
            lhs.title.utf8.elementsEqual(rhs.title.utf8) && lhs.space.utf8.elementsEqual(rhs.space.utf8)
        }
    }

    private struct Frame: Encodable {
        let version = 1
        let window: UUID
        let session: UUID
        let revision: UInt64
        let layout = "list"
        let selected: Int
        let rows: [Row]
    }

    let session = UUID()
    var window: UUID { hold.windowID }
    private let hold: DesktopTabSwitcher
    private var revision: UInt64 = 0
    private var displayed: (DesktopTabSwitcher.Choices, [Row])?

    init(hold: DesktopTabSwitcher) {
        self.hold = hold
        hold.listMount = self
    }

    func frame(revision: UInt64) -> Data? {
        displayed = nil
        guard hold.listMount === self, revision > self.revision, let current = hold.choices,
            let rows = hold.list(current), hold.listMount === self, let choices = hold.choices
        else { return nil }
        self.revision = revision
        let frame = Frame(
            window: window, session: session, revision: revision, selected: choices.index, rows: rows)
        guard let data = try? JSONEncoder().encode(frame), data.count <= 1_048_576 else { return nil }
        displayed = (choices, rows)
        return data
    }

    func resolve(_ event: Data, admitted: Bool) -> UUID? {
        guard hold.listMount === self, let (choices, rows) = displayed else { return nil }
        let prefix = "1|\(window.uuidString)|\(session.uuidString)|\(revision)|"
        guard event.starts(with: prefix.utf8) else { return nil }
        displayed = nil
        guard event.count <= 128,
            let index = rows.indices.first(where: { event.elementsEqual("\(prefix)pick|\($0)".utf8) })
        else { return nil }
        let result = hold.finish(choices, selecting: choices.ids[index], admitted: admitted, matching: rows)
        return hold.listMount === self ? result : nil
    }

    static func rows(_ choices: DesktopTabSwitcher.Choices, in workspace: Workspace) -> [Row]? {
        var result: [Row] = []
        for id in choices.ids {
            guard let location = workspace.tabLocation(id) else { return nil }
            let space = workspace.spaces[location.space]
            let tab = space.tabs[location.tab]
            let host = tab.url.host ?? ""
            let title = tab.displayTitle
            let fallback =
                title.isEmpty || title == tab.url.absoluteString || title.contains("://")
                || (!host.isEmpty && title.localizedCaseInsensitiveContains(host + "/"))
            let row = Row(title: fallback ? host : title, space: space.name)
            guard valid(row.title), valid(row.space) else { return nil }
            result.append(row)
        }
        return result
    }

    private static func valid(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !value.contains("://") && !value.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}
