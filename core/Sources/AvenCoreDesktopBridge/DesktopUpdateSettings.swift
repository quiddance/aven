import Foundation

/// Live host facts only. Omit the group if any required callback is missing.
enum DesktopUpdateSettings: Equatable {
    case macOS(automatic: Bool)
    case windows(
        readable: Bool, automatic: Bool, canAutomatic: Bool, updateReady: Bool,
        canCheck: Bool, canRestart: Bool, status: String)

    enum Request: Equatable {
        case automatic(Bool), check, restart
    }

    struct Payload: Encodable {
        enum Action: String, Encodable {
            case none, check, restart
        }

        let version = 1
        let window, session: UUID
        let revision: UInt64
        let automatic, canAutomatic: Bool
        let action: Action
        let canPerform: Bool
        let status: String

        func request(_ suffix: Data) -> Request? {
            if canAutomatic, suffix.elementsEqual((automatic ? "automatic|0" : "automatic|1").utf8) {
                return .automatic(!automatic)
            }
            guard canPerform, suffix.elementsEqual("updates|\(action.rawValue)".utf8) else { return nil }
            switch action {
            case .check: return .check
            case .restart: return .restart
            case .none: return nil
            }
        }
    }

    // String equality normalizes Unicode. Keep exact source bytes across dispatch.
    static func unchanged(_ original: Self?, _ current: Self?) -> Bool {
        if case .windows(_, _, _, _, _, _, let previous) = original,
            case .windows(_, _, _, _, _, _, let next) = current
        {
            guard previous.utf8.elementsEqual(next.utf8) else { return false }
        }
        return original == current
    }

    func payload(for host: DesktopSettingsNavigation.Host, window: UUID, session: UUID, revision: UInt64) -> Payload? {
        switch (self, host) {
        case (.macOS(let automatic), .macOS):
            return Payload(
                window: window, session: session, revision: revision, automatic: automatic,
                canAutomatic: true, action: .none, canPerform: false, status: "")
        case (
            .windows(let readable, let automatic, let canAutomatic, let ready, let check, let restart, let status),
            .windows
        ):
            guard status.utf8.count <= 4096, !status.utf8.contains(0) else { return nil }
            let fallback = readable && check ? "Check for a new version of Aven." : "Waiting for update status…"
            let staged = readable && ready
            return Payload(
                window: window, session: session, revision: revision, automatic: readable && automatic,
                canAutomatic: readable && canAutomatic, action: staged ? .restart : .check,
                canPerform: readable && (staged ? restart : check),
                status: readable && !status.isEmpty ? status : fallback)
        default: return nil
        }
    }
}
