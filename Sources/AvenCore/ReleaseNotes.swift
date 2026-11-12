import Foundation

package struct ReleaseNotesLayout {
    package enum Block: Equatable {
        case paragraph(String)
        case heading(String)
        case bullets([String])
        case callout(String)
        case code(String)
    }

    package struct Section: Equatable {
        package let title: String?
        package var blocks: [Block]

        package init(title: String?, blocks: [Block]) {
            self.title = title
            self.blocks = blocks
        }
    }

    package let title: String
    package let intro: String?
    package let sections: [Section]

    package init(markdown: String) {
        let source = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        let lines = source.map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var title = "What’s New in Aven"
        var intro: String?
        var sections = [Section]()
        var section = Section(title: nil, blocks: [])
        var index = lines.startIndex
        func takeLines(while matches: (String) -> Bool) -> [String] {
            let start = index
            while index < lines.endIndex && matches(lines[index]) { index += 1 }
            return Array(lines[start..<index])
        }
        func startsBlock(_ line: String) -> Bool {
            ["# ", "## ", "### ", "- ", "* ", "> ", "```"].contains(where: line.hasPrefix)
        }
        while index < lines.endIndex {
            let line = lines[index]
            index += 1
            if line.isEmpty { continue }
            if line.hasPrefix("# "), intro == nil, sections.isEmpty, section.blocks.isEmpty {
                title = String(line.dropFirst(2))
            } else if line.hasPrefix("## ") {
                if section.title != nil || !section.blocks.isEmpty { sections.append(section) }
                section = Section(title: String(line.dropFirst(3)), blocks: [])
            } else if line.hasPrefix("### ") || line.hasPrefix("# ") {
                section.blocks.append(.heading(String(line.drop(while: { $0 == "#" || $0 == " " }))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let items = [line] + takeLines { $0.hasPrefix("- ") || $0.hasPrefix("* ") }
                section.blocks.append(.bullets(items.map { String($0.dropFirst(2)) }))
            } else if line.hasPrefix("> ") {
                let quote = [line] + takeLines { $0.hasPrefix("> ") }
                section.blocks.append(.callout(quote.map { String($0.dropFirst(2)) }.joined(separator: "\n")))
            } else if line.hasPrefix("```") {
                let start = index
                while index < lines.endIndex && !lines[index].hasPrefix("```") { index += 1 }
                section.blocks.append(.code(source[start..<index].joined(separator: "\n")))
                if index < lines.endIndex { index += 1 }
            } else {
                let paragraph = ([line] + takeLines { !$0.isEmpty && !startsBlock($0) }).joined(separator: " ")
                if intro == nil && section.title == nil && section.blocks.isEmpty && sections.isEmpty {
                    intro = paragraph
                } else {
                    section.blocks.append(.paragraph(paragraph))
                }
            }
        }
        if section.title != nil || !section.blocks.isEmpty { sections.append(section) }
        self.title = title
        self.intro = intro
        self.sections = sections
    }
}
