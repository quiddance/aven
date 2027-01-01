import Foundation

/// One opening per session. Keep the authorization evidence private until
/// dismissal, revocation or the first reply addressed to this confirmation.
final class DesktopRemovalConfirmation<Evidence> {
    enum Reply { case cancel, confirm }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let style, name: String
    }

    let session = UUID()
    private(set) var active: Evidence?
    private var opened = false

    func retire() {
        opened = true
        active = nil
    }

    func present(_ read: () -> (Evidence, String, String)?) -> Data? {
        guard !opened, let (evidence, style, name) = read(),
            let data = try? JSONEncoder().encode(Frame(session: session, style: style, name: name))
        else {
            retire()
            return nil
        }
        opened = true
        active = evidence
        return data
    }

    func resolve(_ bytes: Data) -> Reply? {
        let prefix = "1|\(session.uuidString)|"
        guard active != nil, bytes.starts(with: prefix.utf8) else { return nil }
        retire()
        if bytes.elementsEqual((prefix + "cancel").utf8) { return .cancel }
        if bytes.elementsEqual((prefix + "confirm").utf8) { return .confirm }
        return nil
    }
}
