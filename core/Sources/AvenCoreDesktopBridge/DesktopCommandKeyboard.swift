import Foundation

/// The editor supplies facts, never the row or action to execute.
struct DesktopCommandKeyboard {
    enum Key { case enter, tab }

    let window: UUID
    let space: UUID
    let rootRevision: UInt64
    let session: UUID
    let revision: UInt64
    let generation: UInt64
    let key: Key
    let shift: Bool
    let control: Bool
    let alt: Bool
    let command: Bool

    /// Current logical lookup draft, excluding completion or preview text.
    struct Editor {
        let generation: UInt64
        let draft: String
        let focused: Bool
        let composing: Bool
        let completionPending: Bool
    }

    func accepts(_ editor: Editor) -> Bool {
        guard editor.focused, !editor.composing, editor.generation == generation else { return false }
        switch key {
        case .enter:
            // Option/Alt alone belongs to the separate split workflow.
            return !alt || shift || control || command
        case .tab:
            return !shift && !control && !alt && !command && !editor.completionPending
        }
    }
}
