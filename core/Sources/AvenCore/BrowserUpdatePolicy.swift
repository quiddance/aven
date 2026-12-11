import Foundation

public struct BrowserUpdateOffer: Equatable, Sendable {
    public let version: String
    public let notes: String
    public let downloadSize: Int64

    package init(version: String, notes: String, downloadSize: Int64) {
        self.version = version
        self.notes = notes
        self.downloadSize = downloadSize
    }
}

public struct BrowserReleaseNotes: Codable, Equatable, Sendable {
    public let version: String
    public let markdown: String

    public init(version: String, markdown: String) {
        self.version = version
        self.markdown = markdown
    }
}

package struct BrowserUpdateError: LocalizedError {
    package let errorDescription: String?
    package init(_ message: String) { errorDescription = message }
}

package struct UpdaterEvent: Decodable {
    private let type: String
    private let version: String?
    private let notes: String?
    private let size: Int64?
    private let expiresAt: Double?
    private let message: String?

    package static func read(_ data: Data) throws -> Self {
        let event = try JSONDecoder().decode(Self.self, from: data)
        if event.type == "error" { throw BrowserUpdateError(event.message ?? "Update failed.") }
        return event
    }

    package func offer() throws -> BrowserUpdateOffer? {
        if type == "current" { return nil }
        guard type == "available", let version, let size else {
            throw BrowserUpdateError("The updater did not return a release.")
        }
        return BrowserUpdateOffer(version: version, notes: notes ?? "", downloadSize: size)
    }

    package func stage(_ offer: BrowserUpdateOffer) throws -> StagedBrowserRelease {
        guard type == "ready", version == offer.version else {
            throw BrowserUpdateError("The updater did not prepare the selected release.")
        }
        return StagedBrowserRelease(
            notes: BrowserReleaseNotes(version: offer.version, markdown: notes ?? offer.notes),
            expiresAt: expiresAt.map { Date(timeIntervalSince1970: $0) })
    }
}

private struct UpdaterFailure: Codable {
    let message: String
}

package struct StagedBrowserRelease {
    package let notes: BrowserReleaseNotes
    package let expiresAt: Date?

    package func isAvailable(approvalPending: Bool, helperRunning: Bool, now: Date) -> Bool {
        approvalPending && helperRunning && (expiresAt.map { $0 > now } ?? true)
    }
}

package enum BrowserUpdateReceipt {
    package static let releaseLimit = 128 << 10
    package static let failureLimit = 32_768

    package static func encodeRelease(_ release: BrowserReleaseNotes) throws -> Data {
        try JSONEncoder().encode(release)
    }

    package static func installedRelease(_ data: Data, version: String?) -> BrowserReleaseNotes? {
        guard data.count <= releaseLimit, let release = try? JSONDecoder().decode(BrowserReleaseNotes.self, from: data),
            release.version == version
        else { return nil }
        return release
    }

    package static func encodeFailure(_ message: String) throws -> Data {
        try JSONEncoder().encode(UpdaterFailure(message: message))
    }

    package static func failure(_ data: Data) -> String? {
        guard data.count <= failureLimit else { return nil }
        return (try? JSONDecoder().decode(UpdaterFailure.self, from: data))?.message
    }
}

package struct BrowserUpdatePolling {
    package static let preferenceKey = "AvenAutomaticallyUpdates"
    package static let interval: Duration = .seconds(4 * 3600)
    private var started = false

    package init() {}

    package mutating func start() -> Bool {
        guard !started else { return false }
        started = true
        return true
    }

    package func shouldPoll(automatic: Bool, helperAvailable: Bool) -> Bool {
        started && automatic && helperAvailable
    }
}
