import AvenCore
import Combine
import CryptoKit
import Foundation
import MetricKit

// Classify at the catch site. Never inspect the error's context, coding keys, path or description.
extension DiagnosticReport.Code {
    static func loadFailure(_ error: Error) -> Self {
        switch error {
        case is DecodingError: .workspaceDecode
        case is WorkspaceError: .workspaceLoadInvalid
        default: .workspaceRead
        }
    }

    static func saveFailure(_ error: Error) -> Self {
        switch error {
        case is EncodingError: .workspaceEncode
        case is WorkspaceError: .workspaceSaveInvalid
        default: .workspaceWrite
        }
    }
}

/// Owned by the regular browser, outside workspace backups and profile synchronization.
@MainActor
package final class BrowserDiagnostics: ObservableObject {
    package struct Entry: Codable, Identifiable {
        package enum Status: String, Codable {
            case pending = "Sending"
            case accepted = "Accepted by relay"
            case unknown = "Unconfirmed"
        }

        package let id: UUID
        package let date: Date
        package let json: String
        package var status: Status
    }

    private struct Journal: Codable {
        // Read the old version-based markers only when migrating an existing installation.
        var installAttempted: Bool?
        var reportedReleases: Set<String>?
        var entries = [Entry]()
    }

    private struct Burst {
        let stack: DiagnosticReport.Stack?
        let task: Task<Void, Never>
        var failures = 1
    }

    private var bursts = [DiagnosticReport.Code: Burst]()
    private let capture: () -> DiagnosticReport.Stack?
    typealias Send = (URL, Data) async -> Bool
    private let directory: URL
    private let version: String
    private let osVersion: String
    private let send: Send
    private let monitorCrashes: Bool
    private var subscriber: DiagnosticCrashes?
    private var running = [UUID: Task<Void, Never>]()
    private var lastAttempt = [DiagnosticReport.Signature: Date]()
    private var lastHotSample = [DiagnosticReport.Code: Date]()
    private static let dailyLimitPerKind = 8
    private let now: () -> Date
    private var consentFile: URL { directory.appendingPathComponent("enabled") }
    private var logFile: URL { directory.appendingPathComponent("reports.json") }
    @Published private var journal = Journal()
    @Published private var consent: Date?
    private let installation: String
    private var installations = Set<String>()
    private var configured = false
    package var enabled: Bool { consent != nil }
    @Published package private(set) var warning: String?
    @Published package private(set) var needsRevocation = false
    package let environment: DiagnosticsEnvironment
    package var awaitingChoice: Bool { !configured && !needsRevocation }
    package var entries: [Entry] { journal.entries }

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
        self.directory = root.appendingPathComponent(environment.rawValue, isDirectory: true)
        self.version = version
        // A replacement normally gets a new file number, even for a reinstall of the same release.
        // A rename or another launch of that copy does not. No paths, timestamps or device IDs.
        let fileNumber = executable.flatMap {
            try? FileManager.default.attributesOfItem(atPath: $0.path)[.systemFileNumber] as? NSNumber
        }
        let key = version + "/" + (fileNumber?.stringValue ?? "")
        installation = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
        self.osVersion = osVersion
        self.monitorCrashes = monitorCrashes
        self.now = now
        self.capture = capture
        self.send = send
        do {
            if FileManager.default.fileExists(atPath: logFile.path) {
                var saved = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: logFile))
                for index in saved.entries.indices where saved.entries[index].status == .pending {
                    saved.entries[index].status = .unknown
                }
                if saved.installAttempted == true, saved.reportedReleases == nil {
                    // Preserve the first version if a legacy journal still has its original install entry.
                    struct LegacyReport: Decodable { let code: DiagnosticReport.Code; let version: String }
                    saved.reportedReleases = Set(
                        saved.entries.compactMap { entry in
                            guard
                                let report = try? JSONDecoder().decode(LegacyReport.self, from: Data(entry.json.utf8)),
                                report.code.isInstall
                            else { return nil }
                            return report.version
                        })
                }
                journal = saved
                // Reuse the inspector log. No additional history, user ID or counter is stored.
                let decoder = JSONDecoder()
                for entry in saved.entries {
                    guard
                        let signature = try? decoder.decode(
                            DiagnosticReport.Signature.self, from: Data(entry.json.utf8)),
                        !signature.code.isInstall
                    else { continue }
                    lastAttempt[signature] = max(entry.date, lastAttempt[signature] ?? .distantPast)
                }
            }
            if FileManager.default.fileExists(atPath: consentFile.path) {
                let data = try Data(contentsOf: consentFile)
                let permission = try JSONDecoder().decode(DiagnosticPreferences.self, from: data)
                configured = true
                consent = try permission.consentDate()
                installations = permission.installations ?? []
                if installations.contains(installation) {
                    start()
                } else if !enabled {
                    // Remember a declined copy locally so reopening it cannot backfill an update.
                    persist(false, count: nil)
                } else {
                    // Seed the current copy without recounting its legacy version. Every later
                    // replacement is an update, including a return to a previously seen version.
                    let legacyCopy =
                        permission.installations == nil
                        && (permission.firstVersion == version || journal.reportedReleases?.contains(version) == true)
                    persist(true, count: legacyCopy ? nil : .releaseInstall)
                }
            } else if FileManager.default.fileExists(atPath: logFile.path) {
                // The previous opt-out deleted the consent file, leaving the journal.
                configured = true
            }
        } catch {
            retireInvalidChoice()
        }
    }

    private func retireInvalidChoice() {
        configured = true
        setEnabled(false)
        if !needsRevocation { warning = "Sharing is off. Review diagnostics in Privacy." }
    }

    /// Only successful first-run setup can report a first install. Settings never backfill.
    package func completeSetup(sharing: Bool) {
        guard awaitingChoice else { return }
        persist(sharing, count: .install)
    }

    package func setEnabled(_ enabled: Bool) {
        persist(enabled, count: nil)
    }

    private func persist(_ sharing: Bool, count: DiagnosticReport.Code?) {
        guard !needsRevocation || !sharing else { return }
        let granted = sharing ? (consent ?? now()) : nil
        // No report is sent for copies seen before the user opts in.
        let seen = installations.union([installation])
        let saved = DiagnosticPreferences(granted: granted, installations: seen)
        configured = true
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var location = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try location.setResourceValues(values)
            if FileManager.default.fileExists(atPath: consentFile.path),
                try consentFile.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile != true
            {
                throw CocoaError(.fileWriteUnknown)
            }
            try JSONEncoder().encode(saved).write(to: consentFile, options: .atomic)
        } catch {
            // Never enable sharing without a saved grant. Stop immediately even if revocation cannot persist.
            consent = nil
            stopReporting()
            needsRevocation = true
            warning = "Reporting is paused. Couldn’t save your choice. Retry turning it off before quitting."
            return
        }
        installations = seen
        consent = granted
        needsRevocation = false
        warning = nil
        if sharing {
            start()
            if let count { submit(count, version: version, osVersion: osVersion) }
        } else {
            stopReporting()
        }
    }

    private func stopReporting() {
        cancelBursts()
        lastHotSample.removeAll()
        if let subscriber {
            MXMetricManager.shared.remove(subscriber)
            self.subscriber = nil
        }
        var updated = journal
        var changed = false
        for (id, task) in running {
            task.cancel()
            if let index = updated.entries.firstIndex(where: { $0.id == id }) {
                updated.entries[index].status = .unknown
                changed = true
            }
        }
        running.removeAll()
        if changed { save(updated) }
    }

    private func start() {
        if monitorCrashes, let consent, subscriber == nil {
            let watcher = DiagnosticCrashes { [weak self] start, version, osVersion, code, stack in
                guard let self, self.consent == consent else { return }
                self.crash(start: start, version: version, osVersion: osVersion, code: code, stack: stack)
            }
            subscriber = watcher
            MXMetricManager.shared.add(watcher)
        }
    }

    func crash(
        start: Date, version: String, osVersion: String, code: DiagnosticReport.Code,
        stack: () -> DiagnosticReport.Stack? = { nil }
    ) {
        guard let consent, start >= consent, code.isCrash, hasCapacity(for: code),
            DiagnosticReport(platform: .macOS, osVersion: osVersion, version: version, code: code) != nil
        else { return }
        submit(code, version: version, osVersion: osVersion, stack: stack())
    }

    /// Bound the number of distinct signatures without letting a stream of UI errors exhaust crash capacity.
    private func hasCapacity(for code: DiagnosticReport.Code) -> Bool {
        guard enabled, running.count < 8 else { return false }
        let cutoff = now().addingTimeInterval(-86400)
        lastAttempt = lastAttempt.filter { $0.value > cutoff }
        return lastAttempt.keys.lazy.filter { $0.code.isCrash == code.isCrash }.count < Self.dailyLimitPerKind
    }

    @inline(never)
    package func record(_ code: DiagnosticReport.Code) {
        guard enabled, !code.isInstall, !code.isCrash else { return }
        if let count = bursts[code]?.failures {
            if count < 100 { bursts[code]?.failures = count + 1 }
            return
        }
        if code.canRepeat, let previous = lastHotSample[code], now().timeIntervalSince(previous) < 60 { return }
        guard hasCapacity(for: code) else { return }
        let stack = capture()
        if code.canRepeat {
            lastHotSample[code] = now()
            guard lastAttempt[.init(code: code, stack: stack, version: version, osVersion: osVersion)] == nil else {
                return
            }
            // One timer and one stack for this fault. Repeats only saturate an in-memory counter.
            let task = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.flushBurst(code)
            }
            bursts[code] = Burst(stack: stack, task: task)
        } else {
            submit(code, version: version, osVersion: osVersion, stack: stack)
        }
    }

    func flushBurst(_ code: DiagnosticReport.Code) {
        guard let burst = bursts.removeValue(forKey: code) else { return }
        burst.task.cancel()
        guard enabled else { return }
        submit(
            code, version: version, osVersion: osVersion, stack: burst.stack,
            repeatBand: .init(failures: burst.failures))
    }

    private func cancelBursts() {
        for burst in bursts.values { burst.task.cancel() }
        bursts.removeAll()
    }

    private func submit(
        _ code: DiagnosticReport.Code, version: String, osVersion: String, stack: DiagnosticReport.Stack? = nil,
        repeatBand: DiagnosticReport.RepeatBand? = nil
    ) {
        guard enabled else { return }
        let date = now()
        if !code.isInstall {
            let signature = DiagnosticReport.Signature(code: code, stack: stack, version: version, osVersion: osVersion)
            // Recheck here because another fault can consume the budget while a burst is pending.
            guard hasCapacity(for: code), lastAttempt[signature] == nil else { return }
            lastAttempt[signature] = date
        }
        guard running.count < 8, let url = URL(string: environment.endpoint),
            let report = DiagnosticReport(
                platform: .macOS, osVersion: osVersion, version: version, code: code, stack: stack,
                repeatBand: repeatBand),
            let body = try? report.body()
        else { return }
        let id = UUID()
        var next = journal
        next.entries.insert(
            Entry(id: id, date: date, json: String(decoding: body, as: UTF8.self), status: .pending), at: 0)
        next.entries = Array(next.entries.prefix(100))
        // Never send an unlogged body, replay a stored body or retry an ambiguous install.
        guard save(next) else { return }
        let task = Task { [weak self, send] in
            guard !Task.isCancelled else { return }
            let accepted = await send(url, body)
            guard !Task.isCancelled, let self else { return }
            running[id] = nil
            guard let index = journal.entries.firstIndex(where: { $0.id == id }) else { return }
            var updated = journal
            updated.entries[index].status = accepted ? .accepted : .unknown
            save(updated)
        }
        running[id] = task
    }

    package func clearLog() {
        cancelBursts()
        var next = journal
        next.entries.removeAll()
        save(next)
    }

    @discardableResult
    private func save(_ next: Journal) -> Bool {
        do {
            try JSONEncoder().encode(next).write(to: logFile, options: .atomic)
            journal = next
            return true
        } catch {
            warning = "Couldn’t save the diagnostics log. New reports require a writable log."
            return false
        }
    }
}
