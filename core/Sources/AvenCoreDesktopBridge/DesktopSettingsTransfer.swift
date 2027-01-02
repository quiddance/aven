import AvenCore
import Foundation

/// Stable v1 section identities, independent of labels, availability and row positions. Zero is detail Back.
private extension SettingsSection {
    var transferID: UInt8 {
        switch self {
        case .general: 1
        case .account: 2
        case .privacy: 3
        case .profiles: 4
        case .autofill: 5
        case .links: 6
        case .liveFolders: 7
        case .essentials: 8
        case .shortcuts: 9
        case .icon: 10
        case .advanced: 11
        }
    }
}

/// One synchronous transfer per Settings presentation. The navigation owner retains all pane state.
final class DesktopSettingsTransfer {
    typealias Navigation = DesktopSettingsNavigation

    private struct Payload: Encodable {
        struct Row: Encodable {
            let id: UInt8
            let title: String
            let group: String?
        }

        let version = 1
        let window: UUID
        let session: UUID
        let revision: UInt64
        let enabled: Bool
        let rows: [Row]
        let selected: UInt8
        let back: String?
    }

    let session = UUID()
    let window: UUID
    private(set) var revision: UInt64 = 0
    private let navigation: Navigation
    private var active: Navigation.Scope?

    init(_ navigation: Navigation) {
        self.navigation = navigation
        window = navigation.snapshot.scope.window
    }

    /// Deliver the new revision even on failure. Retire any rejected delivery before accepting further input.
    func refresh(current: Navigation.Host, admitted: Bool) -> Data? {
        guard beginRevision(), navigation.refresh(window: window, host: current) else { return nil }
        return project(admitted: admitted)
    }

    /// Only for a committed navigation result in the same context. Context replacement always uses refresh.
    func presentCurrent(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool) -> Data? {
        guard beginRevision(), navigation.accepts(scope, current: current, admitted: admitted) else { return nil }
        return project(admitted: admitted)
    }

    private func beginRevision() -> Bool {
        retire()
        guard revision < UInt64.max else { return false }
        revision += 1
        return true
    }

    private func project(admitted: Bool) -> Data? {
        let snapshot = navigation.snapshot
        guard
            snapshot.rows.allSatisfy({
                !$0.title.contains("\0") && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            })
        else { return nil }
        let payload = Payload(
            window: window, session: session, revision: revision, enabled: admitted,
            rows: snapshot.rows.map { .init(id: $0.section.transferID, title: $0.title, group: $0.group?.rawValue) },
            selected: snapshot.selected.transferID, back: snapshot.detailBackLabel)
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        if admitted { active = snapshot.scope }
        return data
    }

    func retire() {
        active = nil
    }

    func perform(_ bytes: Data, current: Navigation.Host, admitted: Bool) -> Bool {
        guard let active, bytes.count <= 100 else { return false }
        let snapshot = navigation.snapshot
        guard snapshot.scope == active else { return false }
        let prefix = "1|\(window.uuidString)|\(session.uuidString)|\(revision)|"
        func matches(_ id: UInt8) -> Bool {
            bytes.elementsEqual((prefix + String(id)).utf8)
        }
        let action: Navigation.Action
        if matches(0), snapshot.detailBackLabel != nil {
            action = .backToGeneral
        } else if let row = snapshot.rows.first(where: { matches($0.section.transferID) }) {
            action = .select(row.section)
        } else {
            return false
        }
        retire()
        return navigation.perform(action, from: active, current: current, admitted: admitted)
    }
}
