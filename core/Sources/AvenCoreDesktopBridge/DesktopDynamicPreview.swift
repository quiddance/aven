import AvenCore
import Foundation

/// One ordinary (non-player) Essential on the current regular sidebar.
/// Proposals are synchronous. Neither rendering nor resolving starts a read or navigates.
final class DesktopDynamicPreview: DesktopSidebarPreview, CustomReflectable {
    enum Host: String { case mac, windows }
    struct Source {
        var state: DesktopSidebarState
        var admitted: Bool
        let host: Host
    }

    enum Effect: Equatable {
        case refresh(UUID)
        case customize(UUID)
        case service(UUID)
        case open(tab: UUID, profile: UUID, item: EssentialPreviewItem)
    }

    private struct Scope: Equatable {
        let host: Host
        let profile: UUID
        let context: UInt64
        let source: EssentialSource
    }

    private struct Entry: Encodable {
        let title, detail, start: String
        let join: Bool
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let style, service, heading, state, message, age: String
        let refreshing, stale: Bool
        let entries: [Entry]
    }

    private weak var binding: DesktopSidebarBinding?
    let presentation: UUID
    private let tab: UUID
    let session = UUID()
    private(set) var revision: UInt64 = 0
    private var scope: Scope?
    private var displayed: EssentialPreviewState?
    var customMirror: Mirror { Mirror(self, children: [:]) }

    init(binding: DesktopSidebarBinding, presentation: UUID, tab: UUID) {
        self.binding = binding
        self.presentation = presentation
        self.tab = tab
    }

    func retire() {
        binding = nil
        scope = nil
        displayed = nil
    }

    private func read(_ input: Source) -> EssentialPreviewState? {
        let state = input.state
        let result: EssentialPreviewState? = binding?.previewContent(self, state: state) { owner in
            let child = state.windowID == owner.primaryWindowID ? nil : state.windowID
            guard input.admitted, !owner.visiting,
                let context = owner.commandRevisions(in: child)?.context,
                let rows = owner.sidebarSnapshot(in: state.windowID, state: state),
                rows.rows.contains(where: { row in
                    if case .tab(let item, .essentials) = row.content { return item.id == tab }
                    return false
                }),
                let workspace = owner.commandSnapshot(in: child),
                let space = workspace.spaces.first(where: { $0.id == state.spaceID }),
                space.protection == nil, owner.spaceIsAccessible(space.id),
                workspace.canUseProfile(space.profileID, inSpace: space.id), owner.profileIsAccessible(space.profileID),
                let page = space.tabs.first(where: { $0.id == tab }),
                let source = (space.dynamicEssentials ?? .init()).source(for: page, playerMatchesProfile: false)
            else { return nil }
            let current = Scope(host: input.host, profile: space.profileID, context: context, source: source)
            guard scope == nil || scope == current,
                let preview = owner.integrations.reads.cachedPreview(
                    tab: tab, profile: space.profileID, source: source),
                preview.items.count <= source.settings.limit,
                preview.items.allSatisfy({ source.acceptsItem($0.url) })
            else { return nil }
            scope = current
            return preview
        }
        if result == nil { retire() }
        return result
    }

    /// Preformatted by the owner for this delivery. No host callbacks during publication.
    func present(_ input: Source, age: String = "", starts: [Date: String] = [:]) -> Data? {
        guard revision < .max, let preview = read(input), let scope else { retire(); return nil }
        let service = scope.source.service
        func startLabel(_ item: EssentialPreviewItem) -> String {
            guard scope.host == .mac, let start = item.startsAt, start.isFinite,
                [.meet, .calendar, .teams, .outlookCalendar, .konturTalk].contains(service)
            else { return "" }
            return starts[Date(timeIntervalSince1970: start / 1000)] ?? ""
        }
        let entries = preview.items.map { item in
            Entry(
                title: item.title, detail: item.detail, start: startLabel(item),
                join: scope.host == .mac
                    && ([.meet, .teams, .konturTalk].contains(service) || EssentialService.detect(item.url) == .meet))
        }
        let state: String
        var message = preview.message ?? ""
        if !entries.isEmpty {
            state = "ready"
        } else if preview.refreshing {
            state = "loading"
            if message.isEmpty {
                message = scope.host == .mac ? "Reading your signed-in page…" : "Checking for updates…"
            }
        } else if preview.checked == nil && preview.message != nil {
            state = "error"
        } else {
            state = "empty"
            if message.isEmpty {
                message = scope.host == .mac ? "Hover to load this preview." : "Checking for updates…"
            }
        }
        let frame = Frame(
            session: session, revision: revision + 1, style: scope.host.rawValue,
            service: service.name, heading: scope.source.previewHeading, state: state, message: message,
            age: preview.checked == nil ? "" : age, refreshing: preview.refreshing, stale: preview.stale,
            entries: entries)
        let strings = [frame.age, message] + entries.flatMap { [$0.title, $0.detail, $0.start] }
        guard !preview.stale || !entries.isEmpty,
            strings.allSatisfy({ text in
                (text.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    && text.utf8.count <= 4096
                    && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
            }), let data = try? JSONEncoder().encode(frame), data.count <= 128 * 1024
        else {
            retire()
            return nil
        }
        revision = frame.revision
        displayed = preview
        return data
    }

    private func currentPreview(_ input: Source) -> EssentialPreviewState? {
        guard revision > 0, let preview = read(input), let displayed else { return nil }
        guard preview == displayed else { self.displayed = nil; return nil }
        return preview
    }

    /// A Windows timer can refresh only the age label of this exact delivery.
    func ageTick(session: UUID, revision: UInt64, current input: Source) -> Date? {
        guard self.session == session, self.revision == revision, input.host == .windows else { return nil }
        return currentPreview(input)?.checked
    }

    func resolve(_ bytes: Data, current input: Source) -> Effect? {
        guard let preview = currentPreview(input), let scope else { return nil }
        let prefix = "1|\(session)|\(revision)|"
        func matches(_ action: String) -> Bool { bytes.elementsEqual((prefix + action).utf8) }
        if matches("refresh"), !preview.refreshing {
            self.displayed = nil
            return .refresh(tab)
        }
        let effect: Effect
        if matches("service") {
            effect = .service(tab)
        } else if matches("customize") {
            effect = .customize(tab)
        } else if let index = preview.items.indices.first(where: { matches("open|\($0)") }) {
            effect = .open(tab: tab, profile: scope.profile, item: preview.items[index])
        } else {
            return nil
        }
        retire()
        return effect
    }
}
