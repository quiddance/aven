import AvenCore
import Foundation

/// Preview only. The original menu's grant binds this form to one ordinary tab.
final class DesktopTabIcon: CustomReflectable {
    typealias Source = DesktopTabMenu.Source

    enum Effect: Equatable, CustomReflectable, CustomStringConvertible {
        case save(space: UUID, tab: UUID, icon: String?)
        case cancel

        var customMirror: Mirror { Mirror(self, children: [:]) }
        var description: String { "DesktopTabIcon.Effect(redacted)" }
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let style: String
        let failed: Bool
        let icons: DesktopIconChoice
    }

    private let actions = DesktopEditorActions<Effect>()
    private var target: DesktopTabMenu.EditTarget?
    private var choice: DesktopIconChoice?
    private let windows: Bool
    var retired: Bool { actions.retired }
    var session: UUID { actions.session }
    var revision: UInt64 { actions.revision }
    var customMirror: Mirror { Mirror(self, children: [:]) }

    init(_ target: DesktopTabMenu.EditTarget) {
        self.target = target
        windows = target.style == "windows"
        // Mac binds the entire saved value to the emoji field, even a named symbol.
        let preset = windows ? SpaceSymbols.presets.firstIndex { $0.symbol == target.icon } : nil
        choice = DesktopIconChoice(selected: preset ?? -1, emoji: preset == nil ? target.icon ?? "" : "")
    }

    func normalizeEmoji(_ raw: String) -> String {
        DesktopIconChoice.normalize(raw, windows: windows)
    }

    func retire() {
        actions.retire()
        target = nil
        choice = nil
    }

    private func read(_ current: Source) -> Workspace? {
        guard let workspace = target?.workspace(current) else { retire(); return nil }
        return workspace
    }

    func isCurrent(_ current: Source) -> Bool { read(current) != nil && actions.active }

    private func accepts(_ text: String) -> Bool {
        text.utf8.count <= 16384 && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private func frame(failed: Bool) -> Data? {
        guard let target, let choice, revision < .max else { return nil }
        let frame = Frame(session: session, revision: revision + 1, style: target.style, failed: failed, icons: choice)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 65536 else { return nil }
        return bytes
    }

    func present(_ current: Source, failedSave: Data? = nil) -> Data? {
        guard read(current) != nil, revision == 0 || (windows && failedSave != nil) else { return nil }
        if let icon = target?.icon, !accepts(icon) || !SpaceSymbols.accepts(icon) {
            retire()
            return nil
        }
        let bytes = actions.present(failedSave: failedSave, encode: frame)
        if actions.retired { retire() }
        return bytes
    }

    func validate(revision: UInt64, preset: Int, emoji: String, current: Source) -> UInt64? {
        guard var copy = read(current), let target, actions.beginEdit(revision) else { return nil }
        let unchanged = choice?.emoji?.utf8.elementsEqual(emoji.utf8) == true
        choice = nil
        guard accepts(emoji) else { return nil }
        let value: String
        if windows {
            if preset == -1 {
                value = emoji
            } else {
                guard emoji.isEmpty, preset == -2 || SpaceSymbols.presets.indices.contains(preset) else { return nil }
                value = preset == -2 ? "" : SpaceSymbols.presets[preset].symbol
            }
            guard desktopTabIconValid(value) else { return nil }
        } else {
            guard preset == -1, !BrowserEditorInput.name(emoji).isEmpty,
                emoji.count == 1 || (unchanged && target.icon?.utf8.elementsEqual(emoji.utf8) == true)
            else { return nil }
            value = emoji
        }
        let icon = value.isEmpty ? nil : value
        guard copy.setTabIcon(target.tab, icon: icon) else { return nil }
        choice = DesktopIconChoice(selected: preset, emoji: emoji)
        guard !windows || frame(failed: true) != nil else { return nil }
        return actions.issue(.save(space: target.space, tab: target.tab, icon: icon))
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard var copy = read(current), let target, actions.active else { return nil }
        if !windows && bytes.elementsEqual((actions.prefix + "website").utf8) {
            retire()
            guard copy.setTabIcon(target.tab, icon: nil) else { return nil }
            return .save(space: target.space, tab: target.tab, icon: nil)
        }
        guard let effect = actions.resolve(bytes, cancel: .cancel) else { return nil }
        if !windows || actions.retired { retire() }
        return effect
    }
}
