import Foundation

/// Regular tab metadata from an explicitly chosen Chromium snapshot. See docs/BROWSER_IMPORT.md.
/// Only the selected page of a surviving tab is decoded. Nothing from the input buffer escapes.
package enum ChromiumSessionImport {
    package static func timestamp(_ name: String) -> Int64? {
        let prefix = "Session_"
        guard name.hasPrefix(prefix) else { return nil }
        let digits = name.utf8.dropFirst(prefix.utf8.count)
        guard (1...19).contains(digits.count), digits.first != 48, digits.allSatisfy({ (48...57).contains($0) })
        else { return nil }
        return Int64(String(decoding: digits, as: UTF8.self))
    }

    package static func read(_ data: Data) throws -> BrowserOrganizationImport {
        guard data.count <= BookmarkImport.maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
        return try data.withUnsafeBytes { bytes in
            var session = Snapshot()
            var stream = Cursor(bytes: bytes)
            guard try stream.int() == 0x5353_4E53, try stream.int() == 3 else {
                throw WorkspaceMigrationError.unreadableFile
            }
            var commands = 0, marked = false
            while stream.remaining > 0 {
                commands += 1
                guard commands <= 200_000 else { throw WorkspaceMigrationError.oversizedFile }
                let size: UInt16 = try stream.number()
                var command = try stream.take(Int(size))
                let kind: UInt8 = try command.number()
                if kind == 255 {
                    guard !marked, command.remaining == 0 else { throw WorkspaceMigrationError.unreadableFile }
                    marked = true
                } else {
                    try session.record(kind, &command)
                }
            }
            guard marked else { throw WorkspaceMigrationError.unreadableFile }
            return try session.layout()
        }
    }

    private struct Cursor {
        let bytes: UnsafeRawBufferPointer
        var offset = 0
        var remaining: Int { bytes.count - offset }

        mutating func number<T: FixedWidthInteger>() throws -> T {
            let size = MemoryLayout<T>.size
            guard remaining >= size else { throw WorkspaceMigrationError.unreadableFile }
            defer { offset += size }
            return T(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: T.self))
        }

        mutating func int() throws -> Int {
            let value: Int32 = try number()
            return Int(value)
        }

        mutating func id() throws -> Int {
            let value = try int()
            guard value > 0 else { throw WorkspaceMigrationError.unreadableFile }
            return value
        }

        mutating func take(_ count: Int) throws -> Cursor {
            guard (0...remaining).contains(count) else { throw WorkspaceMigrationError.unreadableFile }
            defer { offset += count }
            return Cursor(bytes: UnsafeRawBufferPointer(rebasing: bytes[offset..<(offset + count)]))
        }

        mutating func pickle() throws {
            let count = try int()
            guard count == remaining else { throw WorkspaceMigrationError.unreadableFile }
        }

        mutating func text(wide: Bool) throws -> String? {
            let length = try int()
            guard length >= 0, length <= remaining else { throw WorkspaceMigrationError.unreadableFile }
            let size = length * (wide ? 2 : 1)
            let field = try take(size)
            _ = try take((4 - size % 4) % 4)
            guard length <= 8192 else { return nil }
            return String(bytes: field.bytes, encoding: wide ? .utf16LittleEndian : .utf8)
        }

        mutating func label() throws -> String? {
            guard let text = try text(wide: true),
                !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : String(trimmed.prefix(256))
        }

        mutating func group() throws -> Group {
            Group(high: try number(), low: try number())
        }
    }

    private struct Group: Hashable {
        let high: UInt64
        let low: UInt64
    }

    private final class Tab {
        let sequence: Int
        var window: Int?
        var position: Int?
        var selected: Int?
        var group: Group?
        var pinned = false
        var closed = false
        var pages = [Int: Cursor]()

        init(sequence: Int) { self.sequence = sequence }

        func page() throws -> AvenTab? {
            guard let selected, var page = pages[selected],
                let address = try page.text(wide: false), CollectionDocument.allowed(address),
                let url = URL(string: address)
            else { return nil }
            return AvenTab(url: url, title: try page.label() ?? url.host ?? address, pinned: pinned)
        }

        func prune(from start: Int, count: Int) {
            let end = start + count
            if let index = selected, index >= start {
                // No guessing a replacement page if the selected entry vanished.
                selected = index < end ? nil : index - count
            }
            var kept = [Int: Cursor]()
            for (index, page) in pages {
                if index < start { kept[index] = page }
                if index >= end { kept[index - count] = page }
            }
            pages = kept
        }
    }

    private struct Snapshot {
        var tabs = [Int: Tab]()
        var windows = [Int]()
        var regular = Set<Int>()
        var closed = Set<Int>()
        var labels = [Group: Cursor]()
        var pruneBudget = 500_000

        mutating func tab(_ id: Int) throws -> Tab {
            if let tab = tabs[id] { return tab }
            guard tabs.count < 20_000 else { throw WorkspaceMigrationError.oversizedFile }
            let tab = Tab(sequence: tabs.count)
            tabs[id] = tab
            return tab
        }

        mutating func record(_ kind: UInt8, _ data: inout Cursor) throws {
            let malformed = WorkspaceMigrationError.unreadableFile
            switch kind {
            case 0:  // Window membership
                guard data.remaining == 8 else { throw malformed }
                let window = try data.id()
                try tab(data.id()).window = window
            case 2, 7:  // Position in window or selected navigation index
                guard data.remaining == 8 else { throw malformed }
                let tab = try tab(data.id()), value = try data.int()
                if kind == 2 {
                    tab.position = value >= 0 ? value : nil
                } else {
                    tab.selected = value >= 0 ? value : nil
                }
            case 6:  // Save offsets only. Later commands can change the current page or close the tab.
                try data.pickle()
                let tab = try tab(data.id()), index = try data.int()
                guard index >= 0 else { throw malformed }
                tab.pages[index] = data
            case 9:
                guard data.remaining == 8 else { throw malformed }
                let window = try data.id(), type = try data.int()
                if !windows.contains(window) {
                    guard windows.count < 256 else { throw WorkspaceMigrationError.oversizedFile }
                    windows.append(window)
                }
                if type == 0 { regular.insert(window) } else { regular.remove(window) }
            case 12:
                guard data.remaining == 8 else { throw malformed }
                let tab = try tab(data.id())
                let pinned: UInt8 = try data.number()
                guard pinned <= 1 else { throw malformed }
                tab.pinned = pinned == 1
            case 16, 17:
                guard data.remaining == 16 else { throw malformed }
                let id = try data.id()
                if kind == 16 { try tab(id).closed = true } else { closed.insert(id) }
            case 24:
                guard data.remaining == 12 else { throw malformed }
                let tab = try tab(data.id()), start = try data.int(), count = try data.int()
                guard start >= 0, count > 0 else { throw malformed }
                pruneBudget -= tab.pages.count
                guard pruneBudget >= 0 else { throw WorkspaceMigrationError.oversizedFile }
                tab.prune(from: start, count: count)
            case 25:
                guard data.remaining == 32 else { throw malformed }
                let tab = try tab(data.id())
                _ = try data.take(4)
                let group = try data.group()
                let assigned: UInt8 = try data.number()
                guard assigned <= 1 else { throw malformed }
                tab.group = assigned == 1 ? group : nil
            case 27:
                try data.pickle()
                let group = try data.group()
                labels[group] = data
            case 8, 10, 13...15, 18...23, 28...37:
                break  // Known unrelated fields are opaque.
            default:
                throw malformed
            }
        }

        func layout() throws -> BrowserOrganizationImport {
            var result = [BrowserOrganizationImport.Space](), skipped = 0
            let byWindow = Dictionary(grouping: tabs.values.filter { !$0.closed }, by: \.window)
            var number = 0
            for window in windows where regular.contains(window) && !closed.contains(window) {
                let ordered = (byWindow[window] ?? []).sorted {
                    ($0.position ?? Int.max, $0.sequence) < ($1.position ?? Int.max, $1.sequence)
                }
                var run = 0, last: Group?
                for tab in ordered {
                    guard tab.position != nil, let page = try tab.page() else { skipped += 1; continue }
                    // Spaces are contiguous runs so a group cannot move past ordinary tabs.
                    if run == 0 || tab.group != last {
                        guard result.count < 256 else { throw WorkspaceMigrationError.oversizedFile }
                        if run == 0 { number += 1 }
                        run += 1
                        var name = "Window \(number)"
                        if let group = tab.group {
                            var metadata = labels[group]
                            let label = try metadata?.label() ?? "Group \(run)"
                            name += " · \(label)"
                        } else if run > 1 {
                            name += " · Tabs \(run)"
                        }
                        result.append(.init(space: AvenSpace(name: name, profileID: UUID()), profile: "regular"))
                        last = tab.group
                    }
                    result[result.count - 1].space.tabs.append(page)
                }
            }
            guard !result.isEmpty else { throw WorkspaceMigrationError.invalidBookmarks }
            return .init(spaces: result, skipped: skipped)
        }
    }
}
