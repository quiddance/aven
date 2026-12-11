import Foundation
import IOKit
import IOKit.pwr_mgt

@MainActor
final class SleepAcknowledgement {
    private var worker: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var completed = false
    private let acknowledge: (Bool) -> Void

    init(
        timeout: Duration = .seconds(25), wait: @escaping @MainActor () async -> Void,
        acknowledge: @escaping (Bool) -> Void
    ) {
        self.acknowledge = acknowledge
        worker = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await wait()
            if !Task.isCancelled { self?.finish(expired: false) }
        }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(expired: true)
        }
    }

    func finish(expired: Bool) {
        guard !completed else { return }
        completed = true
        timer?.cancel()
        worker?.cancel()
        acknowledge(expired)
    }

    deinit { worker?.cancel(); timer?.cancel() }
}

@MainActor
final class ProtectedSleepObserver {
    private var connection: io_connect_t = 0
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var requests = [Int: SleepAcknowledgement]()
    private let willSleep: () -> Void
    private let waitForSealing: @MainActor () async -> Void
    private let didWake: () -> Void
    private let expired: () -> Void

    init?(
        willSleep: @escaping () -> Void, waitForSealing: @escaping @MainActor () async -> Void,
        didWake: @escaping () -> Void, expired: @escaping () -> Void
    ) {
        self.willSleep = willSleep
        self.waitForSealing = waitForSealing
        self.didWake = didWake
        self.expired = expired
        connection = IORegisterForSystemPower(
            Unmanaged.passUnretained(self).toOpaque(), &port,
            { context, _, message, argument in
                guard let context else { return }
                MainActor.assumeIsolated {
                    Unmanaged<ProtectedSleepObserver>.fromOpaque(context).takeUnretainedValue()
                        .receive(message, token: Int(bitPattern: argument))
                }
            }, &notifier)
        guard connection != 0, let port else { return nil }
        IONotificationPortSetDispatchQueue(port, .main)
    }

    private func receive(_ message: UInt32, token: Int) {
        // IOMessage.h's compound macros are not imported by Swift.
        switch message {
        case 0xE0000270:  // kIOMessageCanSystemSleep
            IOAllowPowerChange(connection, token)
        case 0xE0000280:  // kIOMessageSystemWillSleep
            willSleep()
            guard requests[token] == nil else { return }
            // macOS allows 30 seconds; leave time for acknowledgement delivery.
            requests[token] = SleepAcknowledgement(wait: waitForSealing) { [weak self] timedOut in
                guard let self, requests.removeValue(forKey: token) != nil else { return }
                IOAllowPowerChange(connection, token)
                if timedOut { expired() }
            }
        case 0xE0000300:  // kIOMessageSystemHasPoweredOn
            didWake()
        default:
            break
        }
    }

    func stop() {
        for request in Array(requests.values) { request.finish(expired: false) }
        if notifier != 0 { IODeregisterForSystemPower(&notifier); notifier = 0 }
        if let port { IONotificationPortDestroy(port); self.port = nil }
        if connection != 0 { IOServiceClose(connection); connection = 0 }
    }

    deinit {
        for token in requests.keys { IOAllowPowerChange(connection, token) }
        if notifier != 0 { IODeregisterForSystemPower(&notifier) }
        if let port { IONotificationPortDestroy(port) }
        if connection != 0 { IOServiceClose(connection) }
    }
}
