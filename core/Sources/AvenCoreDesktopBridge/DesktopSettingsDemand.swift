import Foundation

/// Optional transient search for one Mac Settings window. Never shares the pane's local filter.
final class DesktopSettingsDemand {
    typealias Navigation = DesktopSettingsNavigation
    typealias Search = DesktopSettingsSearch

    enum Invocation {
        case menu, shortcut
    }

    enum Focus {
        case settings, transientSearch, localEditor, composing, recordingShortcut, modal, outsideSettings
    }

    struct Context {
        let scope: Navigation.Scope
        let host: Navigation.Host
        let features: Set<Search.Feature>
        let focus: Focus
        let admitted: Bool
    }

    private let navigation: Navigation
    private var transfer: DesktopSettingsSearchTransfer?
    private var issued: (scope: Navigation.Scope, features: Set<Search.Feature>)?
    private var origin: Navigation.Origin?
    private var reveal: (heading: Search.Heading, transfer: DesktopSettingsSearchTransfer)?
    private var afterDeparture: Set<Search.Feature>?
    private var retired = false

    init(_ navigation: Navigation) {
        self.navigation = navigation
    }

    var session: UUID? { transfer?.session }
    var revision: UInt64? { transfer?.revision }

    private func accepts(_ context: Context) -> Bool {
        guard !retired, case .macOS(_, _, true, _) = context.host,
            navigation.accepts(context.scope, current: context.host, admitted: context.admitted)
        else { return false }
        switch navigation.snapshot.pane {
        case .lockedProfile, .missingBrowserSource: return false
        case .section, .siteTransparency: return true
        }
    }

    /// Privacy owns the exceptions editor locally. It disappears when its pane unmounts.
    private func reconcileDeparture(in context: Context) {
        guard let afterDeparture, issued?.scope == context.scope, context.scope == navigation.snapshot.scope,
            afterDeparture == context.features
        else { return }
        issued = (context.scope, afterDeparture)
        self.afterDeparture = nil
    }

    /// Invoke synchronously after native command resolution, never from a global browser binding.
    func open(_ invocation: Invocation, in context: Context) -> Data? {
        guard transfer == nil, context.focus == .settings, accepts(context) else { return nil }
        reconcileDeparture(in: context)
        afterDeparture = nil
        if issued?.scope != context.scope || issued?.features != context.features { origin = nil }
        reveal = nil
        let transfer = DesktopSettingsSearchTransfer(demand: navigation, origin: origin)
        self.transfer = transfer
        issued = (context.scope, context.features)
        return refresh("", in: context)
    }

    private func current(_ context: Context) -> Bool {
        // A callback with an obsolete scope must not invalidate a newer opening.
        if issued?.scope == navigation.snapshot.scope, context.scope != issued?.scope { return false }
        guard context.focus == .settings || context.focus == .transientSearch,
            issued?.scope == context.scope, issued?.features == context.features, accepts(context)
        else {
            invalidate()
            return false
        }
        return true
    }

    private func refresh(_ query: String, in context: Context) -> Data? {
        guard
            let data = transfer?.refresh(
                query, from: context.scope, current: context.host, features: context.features,
                admitted: context.admitted)
        else {
            invalidate()
            return nil
        }
        return data
    }

    func edit(_ query: String, session: UUID, revision: UInt64, in context: Context) -> Data? {
        guard session == self.session, revision == self.revision, current(context) else { return nil }
        return refresh(query, in: context)
    }

    @discardableResult
    func dismiss(session: UUID, revision: UInt64) -> Bool {
        guard self.session == session, self.revision == revision else { return false }
        transfer?.retire()
        transfer = nil
        return true
    }

    func perform(_ bytes: Data, in context: Context) -> [Search.Effect]? {
        guard let transfer, transfer.owns(bytes), current(context) else { return nil }
        let pane = navigation.snapshot.pane
        let start = navigation.demandOrigin
        guard
            let effects = transfer.perform(
                bytes, current: context.host, features: context.features, admitted: context.admitted)
        else { return nil }
        self.transfer = nil
        let destination = navigation.snapshot
        origin = transfer.returned || destination.pane == pane ? nil : start
        issued = (destination.scope, context.features)
        if pane == .section(.privacy), destination.pane != pane, !transfer.returned {
            afterDeparture = Search.closingExceptions(in: context.features)
        }
        if case .revealAfterLayout(let heading) = effects.last { reveal = (heading, transfer) }
        return effects
    }

    func canReveal(_ heading: Search.Heading, in context: Context) -> Bool {
        guard let reveal, reveal.heading == heading else { return false }
        reconcileDeparture(in: context)
        guard current(context) else { return false }
        let target =
            context.features.contains(.macSiteProtection) ? heading.afterClosingExceptions() ?? heading : heading
        return reveal.transfer.canReveal(
            target, current: context.host, features: context.features, admitted: context.admitted)
    }

    /// Include the mounted pane's laid-out static headings, even below the fold.
    /// Exclude hidden controls. Use the matching index synchronously before layout changes.
    func completeLayout(
        _ heading: Search.Heading, pane: Navigation.Pane, laidOutStaticTitles: [String],
        in context: Context, deliver: (Int) -> Void
    ) -> Bool {
        // An obsolete callback must not consume a different pending destination.
        guard reveal?.heading == heading else { return false }
        let eligible = canReveal(heading, in: context)
        reveal = nil
        guard eligible, context.focus == .settings, pane == .section(heading.section) else { return false }
        var matches = laidOutStaticTitles.indices.lazy.filter {
            laidOutStaticTitles[$0].utf8.elementsEqual(heading.title.utf8)
        }.makeIterator()
        guard let index = matches.next(), matches.next() == nil else { return false }
        deliver(index)
        return true
    }

    /// Use on admission loss, failed delivery, profile replacement or removal of the feature.
    func invalidate() {
        transfer?.retire()
        transfer = nil
        issued = nil
        afterDeparture = nil
        origin = nil
        reveal = nil
    }

    func retire() {
        invalidate()
        retired = true
    }
}
