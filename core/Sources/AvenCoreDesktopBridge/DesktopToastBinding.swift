import AvenCore
import Foundation

/// One synchronous binding per regular window. The host supplies only admitted
/// feedback for that window and rotates generation on ownership or input changes.
final class DesktopToastBinding {
    struct Selection: Equatable {
        var generation: UUID
        var space: UUID
        var toast: AvenToast
    }

    enum Target: Equatable {
        case activate(UUID)
        case dismiss
    }

    struct Timer: Equatable {
        fileprivate let toast: UUID
        private let identity = UUID()
        let delay = AvenToast.expiry

        fileprivate init(toast: UUID) { self.toast = toast }
    }

    private struct Stamp: Equatable {
        let selection: Selection
        let access, workspace, rows: UInt64
    }

    private struct Frame: Encodable {
        let version = 1
        let window: UUID
        let revision: UInt64
        let token: UUID
        let message, icon: String
        let actionable: Bool
    }

    private weak var owner: DesktopWorkspace?
    private let window: UUID
    private let read: () -> Selection?
    private var revision: UInt64 = 0
    private var current: (stamp: Stamp, token: UUID)?
    private var reading = false
    private var cancelled = false
    private(set) var pending: Timer?
    /// A stale callback leaves this intact. A failed live recheck retires the
    /// frame even if the returned target is nil, so the host must clear it.
    var displayedToken: UUID? { current?.token }

    init(owner: DesktopWorkspace, window: UUID, read: @escaping () -> Selection?) {
        self.owner = owner
        self.window = window
        self.read = read
    }

    func retire() {
        cancelled = true
        current = nil
        pending = nil
    }

    /// Reserve a distinct revision for the empty view. A subsequent toast
    /// must not reuse that revision, even after consumption or a failed send.
    func clear() -> UInt64? {
        retire()
        guard revision < .max else { return nil }
        revision += 1
        return revision
    }

    private func sample() -> Stamp? {
        reading = true
        defer { reading = false }
        guard let owner, !owner.visiting, let selection = read(), !cancelled, !owner.visiting else { return nil }
        let child = window == owner.primaryWindowID ? nil : window
        guard let revisions = owner.commandRevisions(in: child),
            child == nil || revisions.window?.owner === owner,
            let workspace = owner.commandSnapshot(in: child), workspace.selectedSpaceID == selection.space,
            let index = workspace.spaceIndex(selection.space), workspace.spaces[index].protection == nil,
            owner.spaceIsAccessible(selection.space)
        else { return nil }
        if let tab = selection.toast.tabID, !owner.canManageTab(tab, in: selection.space, workspace: workspace) {
            return nil
        }
        return Stamp(
            selection: selection, access: owner.protectedAccessRevision, workspace: owner.revision, rows: revisions.rows
        )
    }

    /// Each revision mounts a fresh panel. A hold belongs only to the panel
    /// that reported it, which may disappear without sending a final exit.
    func present(icon: String) -> Data? {
        guard !reading else { return nil }
        cancelled = false
        guard revision < .max, icon.unicodeScalars.count == 1, let glyph = icon.unicodeScalars.first,
            (0xE000...0xF8FF).contains(glyph.value), let stamp = sample()
        else { retire(); return nil }
        let toast = stamp.selection.toast
        let frame = Frame(
            window: window, revision: revision + 1, token: UUID(), message: toast.message, icon: icon,
            actionable: toast.tabID != nil)
        guard toast.message.utf8.count <= 1 << 20,
            !toast.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !toast.message.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
            let bytes = try? JSONEncoder().encode(frame), bytes.count <= 1 << 20
        else { retire(); return nil }
        revision = frame.revision
        current = (stamp, frame.token)
        pending = Timer(toast: toast.id)
        return bytes
    }

    func hold(token: UUID, hovered: Bool, focused: Bool) {
        guard !reading, let current, current.token == token else { return }
        guard sample() == current.stamp else { retire(); return }
        if hovered || focused {
            pending = nil
        } else if pending == nil {
            pending = Timer(toast: current.stamp.selection.toast.id)
        }
    }

    func expire(_ timer: Timer) -> Target? {
        guard !reading, let current, timer == pending, current.stamp.selection.toast.matches(timer.toast) else {
            return nil
        }
        return consume(.dismiss, stamp: current.stamp)
    }

    func resolve(_ bytes: Data) -> Target? {
        guard !reading, let current else { return nil }
        let prefix = "1|\(window.uuidString)|\(revision)|\(current.token.uuidString)|"
        guard bytes.count <= prefix.utf8.count + 8, bytes.starts(with: prefix.utf8) else { return nil }
        let action = bytes.dropFirst(prefix.utf8.count)
        if action.elementsEqual("dismiss".utf8) { return consume(.dismiss, stamp: current.stamp) }
        if action.elementsEqual("activate".utf8), let tab = current.stamp.selection.toast.tabID {
            return consume(.activate(tab), stamp: current.stamp)
        }
        // Presence reports belong to this frame but leave its buttons live.
        switch String(decoding: action, as: UTF8.self) {
        case "hold|0|0": hold(token: current.token, hovered: false, focused: false)
        case "hold|0|1": hold(token: current.token, hovered: false, focused: true)
        case "hold|1|0": hold(token: current.token, hovered: true, focused: false)
        case "hold|1|1": hold(token: current.token, hovered: true, focused: true)
        default: break
        }
        return nil
    }

    private func consume(_ target: Target, stamp: Stamp) -> Target? {
        defer { retire() }
        return sample() == stamp ? target : nil
    }
}
