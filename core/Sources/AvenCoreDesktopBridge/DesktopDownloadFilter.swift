import AvenCore
import Foundation

extension DesktopDownloadRows {
    /// One admitted repository result. The host supplies the exact filter and
    /// DownloadQueries revision that produced the items, never a pending draft.
    struct Filter {
        var value: DownloadFilter
        var revision: UUID
        /// Authorized destinations in menu order. These do not grant row access.
        var profiles: [UUID]
    }

    struct FilterProposal {
        let scope: Scope
        let revision: UUID
        let value: DownloadFilter
    }

    struct FilterGrant: Equatable {
        struct Display: Encodable {
            let profiles: [String]
            let profile, status, kind: Int
        }

        enum Empty: String, Encodable { case downloads, matches }

        /// Both hosts use search text alone, including whitespace, even when
        /// a profile, status or type filter is active.
        var empty: Empty { source.value.query.isEmpty ? .downloads : .matches }

        let display: Display
        private let source: Filter

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.source.revision == rhs.source.revision && lhs.source.profiles == rhs.source.profiles
                && lhs.source.value == rhs.source.value
                && lhs.source.value.query.utf8.elementsEqual(rhs.source.value.query.utf8)
                && lhs.display.profiles.elementsEqual(rhs.display.profiles) { $0.utf8.elementsEqual($1.utf8) }
        }

        init?(_ filter: Filter, in selection: Selection) {
            let value = filter.value
            let scope = selection.scope
            guard scope.profiles == .selected, !value.mediaOnly,
                value.profile == nil || value.profile == scope.profile,
                filter.profiles.count <= 128, Set(filter.profiles).count == filter.profiles.count,
                let kind = DownloadKind.visible(mediaOnly: false).firstIndex(of: value.kind),
                selection.items.allSatisfy({
                    $0.record.profile == scope.profile && !$0.record.isScreenshot
                        && (value.state == nil || value.state == $0.record.state)
                        && (value.kind == .all || value.kind == $0.kind)
                })
            else { return nil }
            let available = selection.workspace.profilesAvailable(toSpace: scope.space)
            guard Set(available.map(\.id)).count == available.count else { return nil }
            var labels: [String] = []
            for id in filter.profiles {
                guard let name = available.first(where: { $0.id == id })?.name,
                    DesktopDownloadRows.validLabel(name)
                else { return nil }
                labels.append(name)
            }
            let profile = value.profile.flatMap { filter.profiles.firstIndex(of: $0) }
            guard value.profile == nil || profile != nil else { return nil }
            source = filter
            display = Display(
                profiles: labels, profile: profile.map { $0 + 1 } ?? 0,
                status: value.state.map { $0.rawValue + 1 } ?? 0, kind: kind)
        }

        func proposal(_ action: Data.SubSequence, host: Host, scope: Scope) -> FilterProposal? {
            var value = source.value
            if action.elementsEqual("reset".utf8) {
                value = value.resetting(mediaOnly: false)
            } else {
                func index(_ name: String, _ count: Int) -> Int? {
                    (0..<count).first { action.elementsEqual("\(name).\($0)".utf8) }
                }
                if let choice = index("profile", source.profiles.count + 1) {
                    guard host == .mac || !source.profiles.isEmpty else { return nil }
                    value.profile = choice == 0 ? nil : source.profiles[choice - 1]
                } else if let choice = index("status", DownloadState.allCases.count + 1) {
                    value.state = choice == 0 ? nil : DownloadState.allCases[choice - 1]
                } else {
                    let kinds = DownloadKind.visible(mediaOnly: false)
                    guard let choice = index("kind", kinds.count) else { return nil }
                    value.kind = kinds[choice]
                }
                guard host == .windows || value != source.value else { return nil }
            }
            return FilterProposal(scope: scope, revision: source.revision, value: value)
        }
    }
}
