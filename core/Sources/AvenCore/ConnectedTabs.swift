import Foundation

extension AvenSpace {
    package mutating func insertConnectedTab(_ child: AvenTab, after source: Int) {
        let origin = tabs[source]
        let split = split(containing: origin.id)
        let anchor = split.flatMap { group in tabs.firstIndex { $0.id == group.anchor } } ?? source
        let row = tabs[anchor]
        var tab = child
        // A profile change can replace every tab ID without changing the visible run.
        // Standalone pins have no regular row and must keep their saved state intact.
        if row.pinned && split == nil {
            tab.connectionID = row.id
        } else {
            let connection = row.connectionID ?? UUID()
            if row.connectionID == nil { tabs[anchor].connectionID = connection }
            tab.connectionID = connection
        }

        let insertion: Int
        if let split {
            // A non-anchor pane has no row. Skip adjacent hidden panes without moving the strip.
            insertion = tabs.indices[(anchor + 1)...].first { !split.tabIDs.contains(tabs[$0].id) } ?? tabs.endIndex
        } else if row.pinned {
            // Keep ordinary children out of pins. Essentials retain their auxiliary-page placement.
            if row.isEssential {
                insertion = tabs.endIndex
            } else {
                insertion =
                    tabs.firstIndex { item in
                        if let group = self.split(containing: item.id) { return group.anchor == item.id }
                        return !item.pinned
                    } ?? tabs.endIndex
            }
        } else {
            insertion = anchor + 1
        }
        tabs.insert(tab, at: insertion)
    }
}

extension SidebarRows {
    package struct Connection: Equatable {
        package let index: Int
        package let count: Int
    }

    // Compute runs in projected order. A hidden pane, a pin or a row in another
    // window cannot stretch the background across unrelated visible rows.
    static func connections(in rows: [AvenTab]) -> [UUID: Connection] {
        var result: [UUID: Connection] = [:]
        var start = 0
        while start < rows.count {
            guard let key = rows[start].connectionID else {
                start += 1
                continue
            }
            var end = start + 1
            while end < rows.count, rows[end].connectionID == key { end += 1 }
            if end - start > 1 {
                for index in start..<end {
                    result[rows[index].id] = Connection(index: index - start, count: end - start)
                }
            }
            start = end
        }
        return result
    }
}
