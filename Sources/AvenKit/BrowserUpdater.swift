import Darwin
import Foundation

public struct BrowserUpdateOffer: Equatable, Sendable {
    public let version: String
    public let notes: String
    public let downloadSize: Int64
}

public struct BrowserReleaseNotes: Codable, Equatable, Sendable {
    public let version: String
    public let markdown: String

    public init(version: String, markdown: String) {
        self.version = version
        self.markdown = markdown
    }
}

/// A prepared update owns the helper's approval pipe. Keep it alive until shutdown or cancellation.
@MainActor
public final class PreparedBrowserUpdate {
    private let process: Process
    private var approval: FileHandle?
    private let expiresAt: Date?
    public let release: BrowserReleaseNotes

    fileprivate init(process: Process, approval: FileHandle, release: BrowserReleaseNotes, expiresAt: Date?) {
        self.process = process
        self.approval = approval
        self.release = release
        self.expiresAt = expiresAt
    }

    public var isAvailable: Bool {
        approval != nil && process.isRunning && (expiresAt.map { $0 > Date() } ?? true)
    }

    /// Call during approved application shutdown, after any unsaved-page checks.
    public func commitForShutdown() throws {
        guard let approval, isAvailable else {
            throw BrowserUpdateError("The prepared update is no longer available.")
        }
        defer { cancel() }
        try approval.write(contentsOf: Data("install\n".utf8))
    }

    public func cancel() {
        try? approval?.close()
        approval = nil
    }

    deinit { try? approval?.close() }
}

@MainActor
public final class BrowserUpdater {
    private let root: URL
    private let helper: URL
    private let failureFile: URL
    private let receiptFile: URL
    private let installedVersion: String?

    /// Only distribution builds with a bundled feed configuration and helper can update.
    public convenience init?(bundle: Bundle = .main) {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        self.init(bundle: bundle, supportDirectory: support)
    }

    init?(bundle: Bundle, supportDirectory: URL) {
        root = bundle.bundleURL.resolvingSymlinksInPath()
        helper = root.appendingPathComponent("Contents/Helpers/aven-updater")
        guard FileManager.default.isExecutableFile(atPath: helper.path),
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent("Contents/Resources/AvenUpdate.json").path)
        else { return nil }
        let directory = supportDirectory.appendingPathComponent("Aven/Updates")
        failureFile = directory.appendingPathComponent("LastFailure.json")
        receiptFile = directory.appendingPathComponent("PendingRelease.json")
        installedVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    public func check() async throws -> BrowserUpdateOffer? {
        let request = try launch("check")
        defer { try? request.approval.close() }
        let event = try await request.response()
        if event.type == "current" { return nil }
        guard event.type == "available", let version = event.version, let size = event.size else {
            throw BrowserUpdateError("The updater did not return a release.")
        }
        return BrowserUpdateOffer(version: version, notes: event.notes ?? "", downloadSize: size)
    }

    public func prepare(_ offer: BrowserUpdateOffer) async throws -> PreparedBrowserUpdate {
        let request = try launch(
            "prepare",
            arguments: [
                "--version", offer.version, "--pid", String(ProcessInfo.processInfo.processIdentifier),
                "--result", failureFile.path,
            ])
        do {
            let event = try await request.response()
            guard event.type == "ready", event.version == offer.version else {
                throw BrowserUpdateError("The updater did not prepare the selected release.")
            }
            return PreparedBrowserUpdate(
                process: request.process, approval: request.approval,
                release: BrowserReleaseNotes(version: offer.version, markdown: event.notes ?? offer.notes),
                expiresAt: event.expiresAt.map { Date(timeIntervalSince1970: $0) })
        } catch {
            try? request.approval.close()
            throw error
        }
    }

    public func recordReleaseForShutdown(_ update: PreparedBrowserUpdate) throws {
        guard update.isAvailable else { throw BrowserUpdateError("The prepared update is no longer available.") }
        try FileManager.default.createDirectory(
            at: receiptFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(update.release).write(to: receiptFile, options: .atomic)
    }

    public func discardRecordedRelease() {
        try? FileManager.default.removeItem(at: receiptFile)
    }

    public func recordShutdownFailure(_ message: String) throws {
        let data = try JSONEncoder().encode(UpdaterFailure(message: message))
        try data.write(to: failureFile, options: .atomic)
    }

    public func takeInstalledRelease() -> BrowserReleaseNotes? {
        guard let file = try? FileHandle(forReadingFrom: receiptFile) else { return nil }
        defer {
            try? file.close()
            try? FileManager.default.removeItem(at: receiptFile)
        }
        guard let data = try? file.read(upToCount: 128 << 10),
            let release = try? JSONDecoder().decode(BrowserReleaseNotes.self, from: data),
            release.version == installedVersion
        else { return nil }
        return release
    }

    public func takePreviousFailure() -> String? {
        guard let file = try? FileHandle(forReadingFrom: failureFile) else { return nil }
        defer {
            try? file.close()
            try? FileManager.default.removeItem(at: failureFile)
        }
        guard let data = try? file.read(upToCount: 32_768) else { return nil }
        return (try? JSONDecoder().decode(UpdaterFailure.self, from: data))?.message
    }

    private func launch(_ command: String, arguments: [String] = []) throws -> UpdaterRequest {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = helper
        process.arguments = [command, "--root", root.path] + arguments
        process.standardInput = input
        process.standardOutput = output
        let approval = input.fileHandleForWriting
        guard fcntl(approval.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw BrowserUpdateError("Could not open the update approval pipe.")
        }
        try process.run()
        return UpdaterRequest(process: process, approval: approval, output: output.fileHandleForReading)
    }
}

private struct BrowserUpdateError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct UpdaterEvent: Decodable {
    let type: String
    let version: String?
    let notes: String?
    let size: Int64?
    let expiresAt: Double?
    let message: String?
}

private struct UpdaterFailure: Codable {
    let message: String
}

private struct UpdaterRequest {
    let process: Process
    let approval: FileHandle
    let output: FileHandle

    func response() async throws -> UpdaterEvent {
        try await withTaskCancellationHandler {
            for try await line in output.bytes.lines {
                try Task.checkCancellation()
                let event = try JSONDecoder().decode(UpdaterEvent.self, from: Data(line.utf8))
                if event.type == "error" { throw BrowserUpdateError(event.message ?? "Update failed.") }
                return event
            }
            try Task.checkCancellation()
            throw BrowserUpdateError("The updater exited before returning a result.")
        } onCancel: {
            try? approval.close()
        }
    }
}
