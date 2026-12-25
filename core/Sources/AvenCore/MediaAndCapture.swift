import Foundation

public enum DownloadState: Int, Codable, Sendable, CaseIterable {
    case running, complete, cancelled, interrupted

    package var title: String {
        switch self {
        case .running: return "In Progress"
        case .complete: return "Completed"
        case .cancelled: return "Cancelled"
        case .interrupted: return "Interrupted"
        }
    }
}

public enum DownloadKind: String, CaseIterable, Codable, Sendable {
    case all, image, video, audio, document, archive, other

    package static func visible(mediaOnly: Bool) -> [Self] {
        mediaOnly ? [.all, .image, .video, .audio] : allCases
    }
}

public struct DownloadFilter: Equatable, Sendable {
    public var mediaOnly = false
    public var query = ""
    public var kind: DownloadKind = .all
    public var profile: UUID?
    public var state: DownloadState?
    public init() {}

    package mutating func configure(mediaOnly: Bool) {
        self.mediaOnly = mediaOnly
        if !DownloadKind.visible(mediaOnly: mediaOnly).contains(kind) { kind = .all }
    }

    package func resetting(mediaOnly: Bool) -> Self {
        var result = Self()
        result.query = query
        result.mediaOnly = mediaOnly
        return result
    }
}

package struct DownloadPresentation {
    package enum Preview {
        case file(URL), blocked, progress(paused: Bool), missing, incomplete
    }

    package enum RowControl {
        case playback(action: String, resumes: Bool), reveal, none
    }

    package enum ContextAction: String {
        case open, preview, reveal, resume, pause, cancel, copyLink, remove

        package var title: String {
            switch self {
            case .open: "Open"
            case .preview: "Preview"
            case .reveal: "Show in Finder"
            case .resume: "Resume"
            case .pause: "Pause"
            case .cancel: "Cancel Download"
            case .copyLink: "Copy Download Link"
            case .remove: "Remove from List"
            }
        }
    }

    private let state: DownloadState
    private let blocked: Bool
    private let paused: Bool
    private let canResume: Bool

    package init(state: DownloadState, blocked: Bool, paused: Bool, canResume: Bool) {
        self.state = state
        self.blocked = blocked
        self.paused = paused
        self.canResume = canResume
    }

    package var canOpen: Bool { state == .complete && !blocked }

    package func contextActions(isScreenshot: Bool, supportsPreview: Bool = false) -> [ContextAction] {
        var actions: [ContextAction] = []
        if canOpen {
            actions = supportsPreview ? [.open, .preview, .reveal] : [.open, .reveal]
        }
        if state == .running {
            actions += [paused ? .resume : .pause, .cancel]
        } else if canResume {
            actions.append(.resume)
        }
        if !isScreenshot { actions.append(.copyLink) }
        actions.append(.remove)
        return actions
    }

    package func preview(verifiedURL: URL?) -> Preview {
        if let verifiedURL { return .file(verifiedURL) }
        if blocked { return .blocked }
        if state == .running { return .progress(paused: paused) }
        return state == .complete ? .missing : .incomplete
    }

    package var rowControl: RowControl {
        if state == .running || canResume {
            let resumes = paused || state == .interrupted
            return .playback(action: resumes ? "resume" : "pause", resumes: resumes)
        }
        return canOpen ? .reveal : .none
    }

    package func detail(received: Int64, total: Int64, type: String, host: String) -> String {
        if blocked { return "Blocked by Chromium’s download protection" }
        switch state {
        case .cancelled, .interrupted: return state.title
        case .running:
            let received = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
            let total = total > 0 ? " of " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : ""
            return (paused ? "Paused · " : "") + received + total
        case .complete:
            return type + (host.isEmpty ? "" : " from " + host)
        }
    }

    package static func shouldLoadMore(_ id: String, tail: some Collection<String>) -> Bool {
        tail.suffix(12).contains(id)
    }

    package static func day(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

extension LibrarySection {
    package var sharesPage: Bool { self == .downloads || self == .media }

    package static func visible(isPrivate: Bool, folios: Bool = true) -> [Self] {
        allCases.filter { item in
            if item == .folios { return folios && !isPrivate }
            return !isPrivate || item != .spaces
        }
    }
}

/// A dismissal belongs to the current live page. A queued playing update
/// before the pause is acknowledged must not restore its strip.
package enum MediaDismissal: Int32 {
    case visible = 0
    case waitingForPause = 1
    case paused = 2

    package func updated(available: Bool, playing: Bool, dismiss: Bool = false) -> Self {
        guard available else { return .visible }
        if dismiss { return playing ? .waitingForPause : .paused }
        switch self {
        case .visible: return .visible
        case .waitingForPause: return playing ? .waitingForPause : .paused
        case .paused: return playing ? .visible : .paused
        }
    }
}

package enum TabMediaCommand {
    case previous, togglePlayback, next
}

package struct TabMediaPresentation {
    package let available: Bool
    package let muted: Bool
    package let playing: Bool
    private let previous: Bool
    private let next: Bool
    private let toggle: Bool

    package init(available: Bool, muted: Bool, playing: Bool, previous: Bool, next: Bool, toggle: Bool) {
        self.available = available
        self.muted = muted
        self.playing = playing
        self.previous = previous
        self.next = next
        self.toggle = toggle
    }

    package func allows(_ command: TabMediaCommand) -> Bool {
        guard available else { return false }
        switch command {
        case .previous: return previous
        case .togglePlayback: return toggle
        case .next: return next
        }
    }
}

extension Workspace {
    package func mediaTabs(hasMedia: (UUID) -> Bool) -> [AvenTab] {
        spaces.flatMap(\.tabs).filter { hasMedia($0.id) }
    }
}

package struct CaptureRequest<PageID: Equatable>: Equatable {
    package struct Source: Equatable {
        package let tab: UUID
        package let page: PageID
        package let profile: UUID
        package let url: URL?

        package init?(
            tab: UUID, page: PageID, profile: UUID, url: URL?, developerMode: Bool, library: Bool, reader: Bool
        ) {
            guard developerMode, !library, !reader else { return nil }
            self.tab = tab
            self.page = page
            self.profile = profile
            self.url = url
        }
    }

    package let source: Source
    private let generation = UUID()

    package init(_ source: Source) {
        self.source = source
    }

    package func matches(_ current: Source?) -> Bool {
        source == current
    }
}

package struct TranslationRequest: Equatable {
    private let generation = UUID()
    private let tab: UUID
    private let source: URL
    package let language: String

    package init(article: ReaderArticle, language: String) {
        tab = article.tabID
        source = article.sourceURL
        self.language = language
    }

    package func matches(_ current: TranslationRequest?, article: ReaderArticle) -> Bool {
        current == self && tab == article.tabID && source == article.sourceURL
    }

    package static func applying(_ replacements: [(String?, String)], to original: [String]) -> [String] {
        var results = original
        for (identifier, text) in replacements {
            if let identifier, let index = Int(identifier), results.indices.contains(index) { results[index] = text }
        }
        return results
    }
}
