import AvenCore
import Combine
import CryptoKit
import Foundation
import MetricKit

/// Owned by the regular browser, outside workspace backups and profile synchronization.
@MainActor
package final class BrowserDiagnostics: ObservableObject {
    typealias Send = (URL, Data) async -> Bool
    private let monitorCrashes: Bool
    private var subscriber: DiagnosticCrashes?
    package let environment: DiagnosticsEnvironment
    private let reporter: DiagnosticReporter
    package var enabled: Bool { reporter.enabled }
    package var warning: String? { reporter.warning }
    package var logPaused: Bool { reporter.logPaused }
    package var needsRevocation: Bool { reporter.needsRevocation }
    package var awaitingChoice: Bool { reporter.awaitingChoice }
    @Published package private(set) var entries: [DiagnosticReporter.Entry] = []

    static func channel(
        identifier: String?, development: Bool?, disabled: String?, arguments: [String]
    ) -> DiagnosticsEnvironment? {
        guard disabled != "1", !arguments.contains(where: { $0.hasPrefix("--aven-smoke") }),
            let development
        else { return nil }
        switch identifier {
        case "dev.aven.browser.rehearsal": return .dev
        case "dev.aven.browser": return development ? .dev : .production
        default: return nil
        }
    }

    static func installed() -> BrowserDiagnostics? {
        guard
            let environment = channel(
                identifier: Bundle.main.bundleIdentifier,
                development: Bundle.main.object(forInfoDictionaryKey: "AvenDevelopmentBuild") as? Bool,
                disabled: ProcessInfo.processInfo.environment["AVEN_DISABLE_DIAGNOSTICS"],
                arguments: CommandLine.arguments),
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            DiagnosticReport(platform: .macOS, osVersion: DiagnosticOS.current, version: version, code: .install)
                != nil,
            let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        return BrowserDiagnostics(
            root: root.appendingPathComponent("Aven Diagnostics"), environment: environment,
            version: version, executable: Bundle.main.executableURL, monitorCrashes: true,
            send: DiagnosticTransport.send)
    }

    init(
        root: URL, environment: DiagnosticsEnvironment, version: String, osVersion: String = DiagnosticOS.current,
        executable: URL? = nil, monitorCrashes: Bool = false,
        now: @escaping () -> Date = Date.init,
        capture: @escaping () -> DiagnosticReport.Stack? = {
            DiagnosticImage.current?.stack(addresses: Thread.callStackReturnAddresses)
        }, send: @escaping Send
    ) {
        self.environment = environment
        // A replacement normally gets a new file number, even for a reinstall of the same release.
        // A rename or another launch of that copy does not. No paths, timestamps or device IDs.
        let fileNumber = executable.flatMap {
            try? FileManager.default.attributesOfItem(atPath: $0.path)[.systemFileNumber] as? NSNumber
        }
        let key = version + "/" + (fileNumber?.stringValue ?? "")
        let installation = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
        self.monitorCrashes = monitorCrashes
        reporter = DiagnosticReporter(
            directory: root.appendingPathComponent(environment.rawValue, isDirectory: true),
            platform: .macOS, version: version, osVersion: osVersion, installation: installation, now: now,
            capture: capture,
            schedule: { delay, flush in
                let task = Task { @MainActor in
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard !Task.isCancelled else { return }
                    flush()
                }
                return { task.cancel() }
            },
            deliver: { body, complete in
                let task = Task { @MainActor in
                    guard !Task.isCancelled, let url = URL(string: environment.endpoint) else { return }
                    let accepted = await send(url, body)
                    if !Task.isCancelled { complete(accepted) }
                }
                return { task.cancel() }
            })
        reporter.onChange = { [weak self] in
            guard let self else { return }
            updateSubscription()
            entries = reporter.entries
        }
        entries = reporter.entries
        updateSubscription()
    }

    private func updateSubscription() {
        if !enabled, let subscriber {
            MXMetricManager.shared.remove(subscriber)
            self.subscriber = nil
        }
        if monitorCrashes, let consent = reporter.consent, subscriber == nil {
            let watcher = DiagnosticCrashes { [weak self] start, version, osVersion, code, stack in
                guard let self, self.reporter.consent == consent else { return }
                self.crash(start: start, version: version, osVersion: osVersion, code: code, stack: stack)
            }
            subscriber = watcher
            MXMetricManager.shared.add(watcher)
        }
    }

    package func completeSetup(sharing: Bool) { reporter.completeSetup(sharing: sharing) }
    package func setEnabled(_ enabled: Bool) { reporter.setEnabled(enabled) }
    package func clearLog() { reporter.clearLog() }
    package func record(_ code: DiagnosticReport.Code) { reporter.record(code) }
    func flushBurst(_ code: DiagnosticReport.Code) { reporter.flushBurst(code) }

    func crash(
        start: Date, version: String, osVersion: String, code: DiagnosticReport.Code,
        stack: () -> DiagnosticReport.Stack? = { nil }
    ) {
        reporter.crash(start: start, version: version, osVersion: osVersion, code: code, stack: stack)
    }
}
