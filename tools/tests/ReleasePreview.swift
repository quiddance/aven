import Foundation

@main
enum ReleasePreview {
    static func main() throws {
        let notes = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
        let layout = ReleaseNotesLayout(markdown: notes)
        guard !layout.title.isEmpty, layout.intro?.isEmpty == false, !layout.sections.isEmpty,
            layout.sections.allSatisfy({ $0.title?.isEmpty == false && !$0.blocks.isEmpty })
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        print("Verified \(layout.sections.count) release cards.")
    }
}
