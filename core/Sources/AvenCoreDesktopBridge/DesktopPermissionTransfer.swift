import Foundation

/// One inactive transfer per window. Keep revision and lifetime with the originating callback.
final class DesktopPermissionTransfer {
    typealias Prompt = DesktopPermissionPrompt

    struct Labels: Equatable {
        var origin: String
        var embedding: String?
        var message, allow, block: String
        var once: String?

        var valid: Bool {
            func validText(_ text: String, multiline: Bool) -> Bool {
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && text.unicodeScalars.allSatisfy {
                        $0.properties.generalCategory != .control || (multiline && $0 == "\n")
                    }
            }
            return [origin, allow, block, once].compactMap { $0 }.allSatisfy { validText($0, multiline: false) }
                && [message, embedding].compactMap { $0 }.allSatisfy { validText($0, multiline: true) }
        }
    }

    struct Sample {
        var request: Prompt.Request
        var labels: Labels
    }

    struct Stamp: Equatable {
        let transfer: UUID
        let revision, lifetime: UInt64
    }

    struct Update {
        let stamp: Stamp
        let present: Bool
        /// Empty data clears the choices. The host owns opening and explicit dismissal.
        let bytes: Data
    }

    private struct Frame: Encodable {
        let version = 1
        let window, token: UUID
        let origin: String
        let embedding: String?
        let message, allow, block: String
        let once: String?
        let canDecide: Bool
    }

    private let identity = UUID()
    private let window: UUID
    private let read: () -> Sample?
    private var sample: Sample?
    private lazy var prompt = Prompt(window: window) { [weak self] in
        guard let self, let live = self.read(), !self.retired else { return nil }
        if let previous = self.sample, previous.request.scope == live.request.scope,
            previous.labels != live.labels
        {
            return nil
        }
        self.sample = live
        return live.request
    }
    private var active: (stamp: Stamp, token: UUID)?
    private var opening: Prompt.Scope?
    private var revision: UInt64 = 0
    private var lifetime: UInt64 = 0
    private var busy = false
    private var retired = false

    init(window: UUID, read: @escaping () -> Sample?) {
        self.window = window
        self.read = read
    }

    func retire() {
        retired = true
        active = nil
        sample = nil
        opening = nil
        prompt.retire()
    }

    private func clear() -> Update {
        opening = nil
        sample = nil
        lifetime = max(1, lifetime)
        return Update(
            stamp: Stamp(transfer: identity, revision: revision, lifetime: lifetime), present: false, bytes: Data())
    }

    func refresh() -> Update? {
        guard !busy, !retired else { return nil }
        busy = true
        defer { busy = false }
        active = nil
        sample = nil
        guard revision < .max else {
            retire()
            return nil
        }
        revision += 1
        let presentation = prompt.refresh()
        guard !retired else { return nil }
        guard let presentation, let sample, sample.labels.valid,
            presentation.allowsOnce == (sample.labels.once != nil)
        else { return clear() }
        var bytes = Data()
        if presentation.present && sample.request.visible {
            if opening != sample.request.scope {
                guard lifetime < .max else {
                    retire()
                    return nil
                }
                opening = sample.request.scope
                lifetime += 1
            }
            let labels = sample.labels
            let frame = Frame(
                window: window, token: presentation.token, origin: labels.origin, embedding: labels.embedding,
                message: labels.message, allow: labels.allow, block: labels.block, once: labels.once,
                canDecide: presentation.canDecide)
            guard let data = try? JSONEncoder().encode(frame) else {
                retire()
                return nil
            }
            guard data.count <= 1_048_576 else { return clear() }
            bytes = data
        } else {
            lifetime = max(1, lifetime)
            opening = nil
        }
        let stamp = Stamp(transfer: identity, revision: revision, lifetime: lifetime)
        active = (stamp, presentation.token)
        return Update(stamp: stamp, present: presentation.present, bytes: bytes)
    }

    func open(_ stamp: Stamp) -> Bool {
        guard !busy, let current = active, current.stamp == stamp else { return false }
        active = nil
        busy = true
        defer { busy = false }
        return prompt.open(current.token)?.present == true
    }

    func dismiss(_ stamp: Stamp, close: () -> Void) -> Prompt.Target? {
        resolve(.dismiss, stamp: stamp, close: close)
    }

    func receive(_ bytes: Data, stamp: Stamp, close: () -> Void) -> Prompt.Target? {
        guard let current = active, current.stamp == stamp else { return nil }
        let prefix = "1|\(window.uuidString)|\(current.token.uuidString)|"
        let decision: Prompt.Decision
        switch bytes {
        case Data((prefix + "allow").utf8): decision = .allow
        case Data((prefix + "allow-once").utf8): decision = .allowOnce
        case Data((prefix + "block").utf8): decision = .block
        default: return nil
        }
        return resolve(decision, stamp: stamp, close: close)
    }

    private func resolve(_ decision: Prompt.Decision, stamp: Stamp, close: () -> Void) -> Prompt.Target? {
        guard !busy, opening != nil, let current = active, current.stamp == stamp else { return nil }
        active = nil
        busy = true
        defer { busy = false }
        return prompt.resolve(decision, token: current.token, close: close)
    }
}
