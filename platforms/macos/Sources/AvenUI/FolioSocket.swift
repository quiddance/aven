#if AVEN_FOLIO_SHARING
    import AvenCore
    import Foundation

    /// One ephemeral upload socket per live lease. A failed sample is never replayed.
    @MainActor
    final class FolioSocket {
        private let url: URL
        private let hello: String
        private let session: URLSession
        private var socket: URLSessionWebSocketTask?
        private var handshake: Task<Void, Error>?
        private var nextAttempt = ContinuousClock.now
        private var stopped = false

        init(url: URL, hello: String, session: URLSession) {
            self.url = url
            self.hello = hello
            self.session = session
        }

        private var update: ((FolioOnline?) -> Void)?
        private var retry: Task<Void, Never>?

        func start(_ update: @escaping (FolioOnline?) -> Void) {
            guard !stopped else { return }
            self.update = update
            connect()
        }

        private func connect() {
            guard let task = try? open() else { return }
            Task { [weak self, handshake] in
                do {
                    try await handshake?.value
                } catch {
                    if self?.socket === task { self?.disconnect() }
                }
            }
        }

        func stop() {
            stopped = true
            retry?.cancel()
            disconnect()
        }

        private func disconnect() {
            handshake?.cancel()
            handshake = nil
            socket?.cancel(with: .goingAway, reason: nil)
            socket = nil
            nextAttempt = .now.advanced(by: .milliseconds(500))
            update?(nil)
            if update != nil && !stopped {
                retry?.cancel()
                retry = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { self?.connect() }
                }
            }
        }

        private func open() throws -> URLSessionWebSocketTask {
            guard !stopped else { throw ShareFailure.unavailable }
            if let socket { return socket }
            guard ContinuousClock.now >= nextAttempt else { throw ShareFailure.unavailable }
            let task =
                update == nil
                ? session.webSocketTask(with: URLRequest(url: url, timeoutInterval: 5))
                : session.webSocketTask(with: url, protocols: [FolioOnline.channel])
            task.maximumMessageSize = 128
            socket = task
            task.resume()
            handshake = Task { [weak self, hello] in
                let deadline = Task {
                    try await Task.sleep(for: .seconds(5))
                    task.cancel()
                }
                defer { deadline.cancel() }
                try await task.send(.string(hello))
                guard case .string("ready") = try await task.receive() else { throw ShareFailure.unavailable }
                Task { [weak self] in
                    while case .string(let text) = try? await task.receive(),
                        let summary = FolioOnline.parse(text), self?.socket === task,
                        let update = self?.update
                    {
                        update(summary.count == 0 ? nil : summary)
                    }
                    if self?.socket === task { self?.disconnect() }
                }
            }
            return task
        }

        func send(_ frame: Data, expires: ContinuousClock.Instant, accessible: () -> Bool) async throws {
            guard ContinuousClock.now < expires else { return }
            let task = try open()
            do {
                try await handshake?.value
                try Task.checkCancellation()
                guard socket === task, accessible() else { throw ShareFailure.unavailable }
                // A slow handshake must not give stale samples a new timestamp.
                guard ContinuousClock.now < expires else { return }
                let deadline = Task {
                    try await Task.sleep(until: expires, clock: .continuous)
                    task.cancel()
                }
                defer { deadline.cancel() }
                try await task.send(.data(frame))
            } catch {
                if socket === task { disconnect() }
                throw error
            }
        }
    }
#endif
