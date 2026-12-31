import Foundation

/// One Windows Settings opening or explicitly requested transient Mac search.
/// The native editor owns composition, highlighting and popup lifetime.
final class DesktopSettingsSearchTransfer {
    typealias Navigation = DesktopSettingsNavigation
    typealias Search = DesktopSettingsSearch

    private struct Payload: Encodable {
        let version = 1
        let window: UUID
        let session: UUID
        let revision: UInt64
        let back: Bool
        let rows: [String]
        let empty: String?
    }

    private struct Binding {
        let scope: Navigation.Scope
        let features: Set<Search.Feature>
        let results: Search.Results?
    }

    let session = UUID()
    private(set) var revision: UInt64 = 0
    private let navigation: Navigation
    private let search: Search
    private var active: Binding?
    private var pending: Search.Heading?
    private let demand: Bool
    private let origin: Navigation.Origin?
    private(set) var returned = false

    private var canGoBack: Bool { demand ? origin != nil : navigation.backTarget != nil }

    init(_ navigation: Navigation) {
        demand = false
        origin = nil
        self.navigation = navigation
        search = Search(navigation)
    }

    init(demand navigation: Navigation, origin: Navigation.Origin?) {
        demand = true
        self.origin = origin
        self.navigation = navigation
        search = Search(navigation)
    }

    /// Share the sidebar's current scope. Never refresh navigation on each keystroke.
    func refresh(
        _ text: String, from scope: Navigation.Scope, current: Navigation.Host, features: Set<Search.Feature>,
        admitted: Bool
    ) -> Data? {
        // Windows clears the editor before revealing the selected destination.
        let committed = text.isEmpty ? pending : nil
        retire()
        guard revision < UInt64.max else { return nil }
        revision += 1
        switch (demand, current) {
        case (false, .windows), (true, .macOS(_, _, true, _)): break
        default: return nil
        }
        guard navigation.accepts(scope, current: current, admitted: admitted) else { return nil }
        let results = search.suggest(text, from: scope, current: current, features: features, admitted: admitted)
        let payload = Payload(
            window: scope.window, session: session, revision: revision, back: canGoBack,
            rows: results?.rows.map(\.label) ?? [], empty: results?.emptyLabel)
        guard let data = try? JSONEncoder().encode(payload) else {
            retire()
            return nil
        }
        active = Binding(scope: scope, features: features, results: results)
        if let committed, canReveal(committed, current: current, features: features, admitted: admitted) {
            pending = committed
        }
        return data
    }

    /// Call on delivery failure, popup dismissal without an edit, or teardown.
    func retire() {
        active = nil
        pending = nil
        search.retire()
    }

    private func binding(current: Navigation.Host, features: Set<Search.Feature>, admitted: Bool) -> Binding? {
        guard let active else { return nil }
        guard active.features == features, navigation.accepts(active.scope, current: current, admitted: admitted) else {
            retire()
            return nil
        }
        return active
    }

    /// Native Escape. Do not clear a newer edit when the old popup reports dismissal.
    func dismiss(
        revision source: UInt64, listOpen: Bool, focused: Bool, hasText: Bool,
        current: Navigation.Host, features: Set<Search.Feature>, admitted: Bool
    ) -> [Search.Effect]? {
        guard source == revision else { return nil }
        pending = nil
        guard let active = binding(current: current, features: features, admitted: admitted) else { return nil }
        let effects = search.perform(
            .dismiss(listOpen: listOpen, focused: focused, hasText: hasText),
            from: active.scope, current: current, features: features, admitted: admitted)
        if effects != nil { retire() }
        return effects
    }

    private func prefix(for scope: Navigation.Scope) -> String {
        "1|\(scope.window.uuidString)|\(session.uuidString)|\(revision)|"
    }

    func owns(_ bytes: Data) -> Bool {
        guard let active else { return false }
        return bytes.starts(with: prefix(for: active.scope).utf8)
    }

    func perform(
        _ bytes: Data, current: Navigation.Host, features: Set<Search.Feature>, admitted: Bool
    ) -> [Search.Effect]? {
        guard let active = binding(current: current, features: features, admitted: admitted) else { return nil }
        let prefix = prefix(for: active.scope)
        func matches(_ suffix: String) -> Bool {
            bytes.elementsEqual((prefix + suffix).utf8)
        }
        let action: Search.Action
        if matches("back"), canGoBack {
            if let origin {
                defer { retire() }
                guard navigation.restore(origin, from: active.scope, current: current, admitted: admitted)
                else { return nil }
                returned = true
                return [.clearSearch, .focusSection(navigation.snapshot.selected), .scrollToTop]
            }
            action = .back
        } else if let results = active.results, !results.rows.isEmpty {
            if matches("enter") {
                action = .submit(results, index: nil)
            } else if let index = results.rows.indices.first(where: { matches("pick:\($0)") }) {
                action = .submit(results, index: index)
            } else {
                return nil
            }
        } else {
            return nil
        }
        let effects = search.perform(
            action, from: active.scope, current: current, features: features, admitted: admitted)
        retire()
        if !demand, case .revealAfterLayout(let heading) = effects?.last {
            pending = heading
        }
        return effects
    }

    /// Windows only. Consume the exact committed request before qualification or reentrant delivery.
    func completeLayout(
        _ heading: Search.Heading, pane: Navigation.Pane, laidOutStaticTitles: [String],
        current: Navigation.Host, features: Set<Search.Feature>, admitted: Bool, deliver: (Int) -> Void
    ) -> Bool {
        guard pending == heading else { return false }
        pending = nil
        guard canReveal(heading, current: current, features: features, admitted: admitted),
            let index = heading.layoutIndex(in: pane, titles: laidOutStaticTitles)
        else { return false }
        deliver(index)
        return true
    }

    func canReveal(_ heading: Search.Heading, current: Navigation.Host, features: Set<Search.Feature>, admitted: Bool)
        -> Bool
    {
        search.canReveal(heading, current: current, features: features, admitted: admitted)
    }
}
