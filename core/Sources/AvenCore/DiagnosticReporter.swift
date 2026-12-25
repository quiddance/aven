import Foundation

// Classify at the catch site. Never inspect the error's context, coding keys, path or description.
extension DiagnosticReport.Code {
    package static func loadFailure(_ error: Error) -> Self {
        switch error {
        case is DecodingError: .workspaceDecode
        case is WorkspaceError: .workspaceLoadInvalid
        default: .workspaceRead
        }
    }

    package static func saveFailure(_ error: Error) -> Self {
        switch error {
        case is EncodingError: .workspaceEncode
        case is WorkspaceError: .workspaceSaveInvalid
        default: .workspaceWrite
        }
    }
}

/// Adapters deliver completions on the same serial owner. Only fresh, logged
/// bodies can reach the adapter. An absent transport permits local recording only.
package final class DiagnosticReporter {
    package typealias Cancel = () -> Void
    package typealias Deliver = (Data, @escaping (Bool) -> Void) -> Cancel
    package typealias Schedule = (TimeInterval, @escaping () -> Void) -> Cancel

    package struct Entry: Codable, Identifiable {
        package enum Status: String, Codable {
            case local = "Saved locally"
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
        let cancel: Cancel
        var failures = 1
    }

    private var bursts = [DiagnosticReport.Code: Burst]()
    private let capture: () -> DiagnosticReport.Stack?
    private let directory: URL
    private let version: String
    private let osVersion: String
    private let platform: DiagnosticReport.Platform
    private let schedule: Schedule?
    private let deliver: Deliver?
    package var onChange: (() -> Void)?
    private var running = [UUID: Cancel]()
    private var lastAttempt = [DiagnosticReport.Signature: Date]()
    private var lastHotSample = [DiagnosticReport.Code: Date]()
    private static let dailyLimitPerKind = 8
    private let now: () -> Date
    private var consentFile: URL { directory.appendingPathComponent("enabled") }
    private var logFile: URL { directory.appendingPathComponent("reports.json") }
    private var journal = Journal()
    package private(set) var consent: Date?
    private let installation: String
    private var installations = Set<String>()
    private var configured = false
    package var enabled: Bool { consent != nil }
    private var choiceWarning: String?
    private var logWarning: String?
    package private(set) var logPaused = false
    package var warning: String? { choiceWarning ?? logWarning }
    package private(set) var needsRevocation = false
    package var awaitingChoice: Bool { !configured && !needsRevocation }
    package var entries: [Entry] { journal.entries }

    package init(
        directory: URL, platform: DiagnosticReport.Platform, version: String, osVersion: String,
        installation: String, now: @escaping () -> Date = Date.init,
        capture: @escaping () -> DiagnosticReport.Stack? = { nil },
        schedule: Schedule? = nil, deliver: Deliver?
    ) {
        self.directory = directory
        self.platform = platform
        self.version = version
        self.osVersion = osVersion
        self.installation = installation
        self.now = now
        self.capture = capture
        self.schedule = schedule
        self.deliver = deliver
        restore()
    }

    private func checkStorage(_ file: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: directory.path),
            try manager.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType != .typeDirectory
        {
            throw CocoaError(.fileReadUnknown)
        }
        if manager.fileExists(atPath: file.path) {
            let attributes = try manager.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                let size = attributes[.size] as? NSNumber, size.uint64Value <= 1_048_576
            else { throw CocoaError(.fileReadUnknown) }
        }
    }

    private func restore() {
        // A bad journal is not evidence of a bad grant. Read the authoritative
        // choice and its installation markers before looking at the log.
        var permission: DiagnosticPreferences?
        do {
            try checkStorage(consentFile)
            if FileManager.default.fileExists(atPath: consentFile.path) {
                let data = try Data(contentsOf: consentFile)
                let saved = try JSONDecoder().decode(DiagnosticPreferences.self, from: data)
                consent = try saved.consentDate(localOnly: deliver == nil, allowLegacy: platform == .macOS)
                installations = saved.installations ?? []
                configured = true
                permission = saved
            }
        } catch {
            // A retired choice must not discard a healthy, independent journal.
            retireInvalidChoice()
        }

        let hasLog = FileManager.default.fileExists(atPath: logFile.path)
        if hasLog {
            do {
                try checkStorage(logFile)
                let data = try Data(contentsOf: logFile)
                do {
                    try restoreLog(data)
                } catch {
                    // Never replay or display untrusted bytes. Replace only a
                    // bounded, readable regular journal, never a link or folder.
                    guard save(Journal()) else { throw error }
                    logWarning = "The diagnostics log was damaged and has been reset."
                }
            } catch {
                pauseForUnreadableLog()
                return
            }
        }

        guard let permission else {
            if configured { return }  // The invalid choice was already retired.
            // A journal without a preference represents a previous opt-out.
            configured = hasLog
            if platform == .windows {
                // Windows Settings may be the first explicit choice, many
                // launches later. Record only the local marker in the meantime.
                persist(false, count: nil)
                configured = hasLog || needsRevocation
            }
            return
        }
        guard !installations.contains(installation) else { return }
        // Keep legacy first-version suppression. Never count a replacement
        // on a launch that had to repair the journal.
        let legacyCopy =
            permission.installations == nil
            && (permission.firstVersion == version || journal.reportedReleases?.contains(version) == true)
        persist(enabled, count: enabled && !legacyCopy && logWarning == nil ? .releaseInstall : nil)
    }

    private func pauseForUnreadableLog() {
        if !installations.contains(installation) && (configured || platform == .windows) {
            persist(enabled, count: nil)
        }
        logPaused = true
        configured = true
        if enabled {
            // Keep the saved grant intact. Expose an explicit way to revoke it
            // even though the switch is paused in this process.
            consent = nil
            needsRevocation = true
        }
        logWarning = "Diagnostics are paused. Couldn’t open the log. Check its location before restarting."
    }

    private func restoreLog(_ data: Data) throws {
        var saved = try JSONDecoder().decode(Journal.self, from: data)
        if platform == .windows {
            try validateWindowsLog(saved)
        }
        saved.entries = Array(saved.entries.prefix(100))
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

    // No legacy Windows format exists. Refuse foreign fields or free-form text
    // before the log can be displayed, even when the outer JSON is readable.
    private func validateWindowsLog(_ saved: Journal) throws {
        guard saved.entries.count <= 100, Set(saved.entries.map(\.id)).count == saved.entries.count else {
            throw CocoaError(.coderReadCorrupt)
        }
        for entry in saved.entries {
            let data = Data(entry.json.utf8)
            let fields = try JSONDecoder().decode(DiagnosticReport.Signature.self, from: data)
            guard (entry.status == .local) == (deliver == nil),
                let expected = DiagnosticReport(
                    platform: .windows, osVersion: fields.osVersion, version: fields.version, code: fields.code),
                try expected.body() == data
            else { throw CocoaError(.coderReadCorrupt) }
        }
    }

    private func retireInvalidChoice() {
        configured = true
        setEnabled(false)
        if !needsRevocation { choiceWarning = "Diagnostics are off. Review your choice in Privacy." }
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
        guard !sharing || (!needsRevocation && !logPaused) else { return }
        defer { onChange?() }
        let granted = sharing ? (consent ?? now()) : nil
        // No report is sent for copies seen before the user opts in.
        let seen = installations.union([installation])
        let saved = DiagnosticPreferences(granted: granted, installations: seen, localOnly: deliver == nil)
        configured = true
        do {
            try checkStorage(consentFile)
            #if os(macOS)
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                var location = directory
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try location.setResourceValues(values)
            #else
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #endif
            try JSONEncoder().encode(saved).write(to: consentFile, options: .atomic)
        } catch {
            // Never enable sharing without a saved grant. Stop immediately even if revocation cannot persist.
            consent = nil
            stopReporting()
            needsRevocation = true
            choiceWarning = "Reporting is paused. Couldn’t save your choice. Retry turning it off before quitting."
            return
        }
        installations = seen
        consent = granted
        needsRevocation = false
        choiceWarning = nil
        if sharing {
            if let count { submit(count, version: version, osVersion: osVersion) }
        } else {
            stopReporting()
        }
    }

    private func stopReporting() {
        cancelBursts()
        lastHotSample.removeAll()
        var updated = journal
        var changed = false
        let outstanding = running
        running.removeAll()
        for (id, cancel) in outstanding {
            cancel()
            if let index = updated.entries.firstIndex(where: { $0.id == id }) {
                updated.entries[index].status = .unknown
                changed = true
            }
        }
        if changed { saveStatus(updated) }
    }

    package func crash(
        start: Date, version: String, osVersion: String, code: DiagnosticReport.Code,
        stack: () -> DiagnosticReport.Stack? = { nil }
    ) {
        guard let consent, start >= consent, code.isCrash, hasCapacity(for: code),
            DiagnosticReport(platform: platform, osVersion: osVersion, version: version, code: code) != nil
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
            guard let schedule else { return }
            let cancel = schedule(5) { [weak self] in self?.flushBurst(code) }
            bursts[code] = Burst(stack: stack, cancel: cancel)
        } else {
            submit(code, version: version, osVersion: osVersion, stack: stack)
        }
    }

    package func flushBurst(_ code: DiagnosticReport.Code) {
        guard let burst = bursts.removeValue(forKey: code) else { return }
        burst.cancel()
        guard enabled else { return }
        submit(
            code, version: version, osVersion: osVersion, stack: burst.stack,
            repeatBand: .init(failures: burst.failures))
    }

    private func cancelBursts() {
        for burst in bursts.values { burst.cancel() }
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
        guard running.count < 8,
            let report = DiagnosticReport(
                platform: platform, osVersion: osVersion, version: version, code: code, stack: stack,
                repeatBand: repeatBand),
            let body = try? report.body()
        else { return }
        let id = UUID()
        var next = journal
        next.entries.insert(
            Entry(
                id: id, date: date, json: String(decoding: body, as: UTF8.self),
                status: deliver == nil ? .local : .pending), at: 0)
        next.entries = Array(next.entries.prefix(100))
        // Never send an unlogged body, replay a stored body or retry an ambiguous install.
        guard save(next), let deliver, enabled, journal.entries.contains(where: { $0.id == id }) else { return }
        running[id] = {}
        let cancel = deliver(body) { [weak self] accepted in
            guard let self, running.removeValue(forKey: id) != nil,
                let index = journal.entries.firstIndex(where: { $0.id == id })
            else { return }
            var updated = journal
            updated.entries[index].status = accepted ? .accepted : .unknown
            saveStatus(updated)
        }
        if running[id] != nil { running[id] = cancel }
    }

    private func saveStatus(_ updated: Journal) {
        if !save(updated) {
            // A finished or cancelled attempt must not stay visibly in flight.
            journal = updated
            onChange?()
        }
    }

    package func clearLog() {
        cancelBursts()
        var next = journal
        next.entries.removeAll()
        save(next)
    }

    @discardableResult
    private func save(_ next: Journal) -> Bool {
        guard !logPaused else { return false }
        defer { onChange?() }
        do {
            try checkStorage(logFile)
            try JSONEncoder().encode(next).write(to: logFile, options: .atomic)
            journal = next
            logWarning = nil
            return true
        } catch {
            logWarning = "Couldn’t save the diagnostics log. New reports require a writable log."
            return false
        }
    }
}
