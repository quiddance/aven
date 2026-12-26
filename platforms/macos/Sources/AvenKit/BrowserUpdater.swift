import AvenCore
import Darwin
import Foundation

public typealias BrowserUpdateOffer = AvenCore.BrowserUpdateOffer
public typealias BrowserReleaseNotes = AvenCore.BrowserReleaseNotes

/// A prepared update owns the helper's approval pipe. Keep it alive until shutdown or cancellation.
@MainActor
public final class PreparedBrowserUpdate {
    private let process: Process
    private var approval: FileHandle?
    private let staged: StagedBrowserRelease
    public var release: BrowserReleaseNotes { staged.notes }

    fileprivate init(process: Process, approval: FileHandle, staged: StagedBrowserRelease) {
        self.process = process
        self.approval = approval
        self.staged = staged
    }

    public var isAvailable: Bool {
        staged.isAvailable(approvalPending: approval != nil, helperRunning: process.isRunning, now: Date())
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
        let directory = supportDirectory.appendingPathComponent(BrowserDistribution.name(bundle) + "/Updates")
        failureFile = directory.appendingPathComponent("LastFailure.json")
        receiptFile = directory.appendingPathComponent("PendingRelease.json")
        installedVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    public func check() async throws -> BrowserUpdateOffer? {
        let request = try launch("check")
        defer { try? request.approval.close() }
        return try await request.response().offer()
    }

    public func prepare(_ offer: BrowserUpdateOffer) async throws -> PreparedBrowserUpdate {
        let request = try launch(
            "prepare",
            arguments: [
                "--version", offer.version, "--pid", String(ProcessInfo.processInfo.processIdentifier),
                "--result", failureFile.path,
            ])
        do {
            let staged = try await request.response().stage(offer)
            return PreparedBrowserUpdate(
                process: request.process, approval: request.approval, staged: staged)
        } catch {
            try? request.approval.close()
            throw error
        }
    }

    public func recordReleaseForShutdown(_ update: PreparedBrowserUpdate) throws {
        guard update.isAvailable else { throw BrowserUpdateError("The prepared update is no longer available.") }
        try FileManager.default.createDirectory(
            at: receiptFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try BrowserUpdateReceipt.encodeRelease(update.release).write(to: receiptFile, options: .atomic)
    }

    public func discardRecordedRelease() {
        try? FileManager.default.removeItem(at: receiptFile)
    }

    public func recordShutdownFailure(_ message: String) throws {
        let data = try BrowserUpdateReceipt.encodeFailure(message)
        try data.write(to: failureFile, options: .atomic)
    }

    public func takeInstalledRelease() -> BrowserReleaseNotes? {
        guard let data = takeReceipt(at: receiptFile, limit: BrowserUpdateReceipt.releaseLimit) else { return nil }
        return BrowserUpdateReceipt.installedRelease(data, version: installedVersion)
    }

    public func takePreviousFailure() -> String? {
        guard let data = takeReceipt(at: failureFile, limit: BrowserUpdateReceipt.failureLimit) else { return nil }
        return BrowserUpdateReceipt.failure(data)
    }

    private func takeReceipt(at url: URL, limit: Int) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer {
            try? file.close()
            try? FileManager.default.removeItem(at: url)
        }
        return try? file.read(upToCount: limit)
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

private struct UpdaterRequest {
    let process: Process
    let approval: FileHandle
    let output: FileHandle

    func response() async throws -> UpdaterEvent {
        try await withTaskCancellationHandler {
            for try await line in output.bytes.lines {
                try Task.checkCancellation()
                return try UpdaterEvent.read(Data(line.utf8))
            }
            try Task.checkCancellation()
            throw BrowserUpdateError("The updater exited before returning a result.")
        } onCancel: {
            try? approval.close()
        }
    }
}
