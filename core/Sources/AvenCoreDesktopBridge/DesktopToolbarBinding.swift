import AvenCore
import Foundation

/// One synchronous selection for both address and navigation. No browser actions are executed here.
final class DesktopToolbarBinding {
    struct Selection: Equatable {
        /// Rotate on target replacement, including transitions away and back within a single refresh.
        var generation: UUID
        var nativePage: UUID?
        var address: DesktopAddressBinding.Selection
        var navigation: DesktopPageNavigation.Page?

        fileprivate var consistent: Bool {
            guard let page = address.page else { return navigation == nil && nativePage == nil }
            guard let id = navigation?.identity else { return false }
            return id.page == nativePage && id.window == address.window && id.epoch == address.epoch
                && id.tab == page.tab
                && id.profile == page.profile && id.document == page.document
        }

    }

    private struct Lifetime: Equatable {
        let generation: UUID
        let page, document, tab, profile: UUID?

        init(_ selection: Selection, selected: UUID?) {
            generation = selection.generation
            page = selection.nativePage
            document = selection.address.page?.document
            tab = selected
            profile = selection.address.page?.profile
        }
    }

    enum Target: Equatable {
        case address(BrowserCommandIntent)
        case navigation(DesktopPageNavigation.Target)
    }

    private struct Frame: Encodable {
        let version = 1
        let window: UUID
        let revision, page: UInt64
        let address: DesktopAddressBinding.Presentation
        let navigation: DesktopPageNavigation.Presentation?

        enum CodingKeys: CodingKey { case version, window, revision, page, address, navigation }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(version, forKey: .version)
            try values.encode(window, forKey: .window)
            try values.encode(revision, forKey: .revision)
            try values.encode(page, forKey: .page)
            try values.encode(address, forKey: .address)
            try values.encode(navigation, forKey: .navigation)
        }
    }

    private final class Sample {
        var value: Selection?
    }

    private let sample = Sample()
    private let read: () -> Selection?
    private let address: DesktopAddressBinding
    private let navigation: DesktopPageNavigation
    private var revision: UInt64 = 0
    private var page: UInt64 = 0
    private var busy = false
    private var previous: Lifetime?
    // A successful toolbar action consumes its tokens, not the displayed page used by Find.
    private var displayed: Selection?

    var displayedPage: UInt64? { displayed?.nativePage == nil ? nil : page }

    func matchesDisplayedPage() -> Bool {
        guard !busy, let displayed, displayed.nativePage != nil else { return false }
        busy = true
        defer { busy = false }
        return read() == displayed && !cancelled
    }

    private var cancelled = false

    init(owner: DesktopWorkspace, window: UUID, read: @escaping () -> Selection?) {
        self.read = read
        address = DesktopAddressBinding(owner: owner, window: window) { [sample] in sample.value?.address }
        navigation = owner.toolbarNavigation(window: window) { [sample] in sample.value?.navigation }
    }

    init(privateWindow: DesktopPrivateWindow, read: @escaping () -> Selection?) {
        self.read = read
        address = DesktopAddressBinding(privateWindow: privateWindow) { [sample] in sample.value?.address }
        navigation = DesktopPageNavigation(privateWindowsOwner: privateWindow.generation) { [sample] in
            sample.value?.navigation
        }
    }

    func retire() {
        displayed = nil
        previous = nil
        cancelled = true
        clearBindings()
    }

    private func clearBindings() {
        sample.value = nil
        address.retire()
        navigation.retire()
    }

    private func check(_ selection: Selection) -> Bool {
        guard read() == selection, sample.value == selection, address.isCurrent() else { return false }
        return selection.navigation == nil || navigation.isCurrent()
    }

    func present(retainingSelection: Bool = false, send: (Data) -> Bool) -> Bool {
        guard !busy else { return false }
        busy = true
        var accepted = false
        defer {
            if !accepted { retire() }
            busy = false
        }
        clearBindings()
        cancelled = false
        guard revision < .max else { return false }
        revision += 1
        guard let selection = read(), !cancelled, selection.consistent, !retainingSelection || selection == displayed
        else { return false }
        sample.value = selection
        guard let label = address.present() else { return false }
        let buttons = selection.navigation == nil ? nil : navigation.present()
        guard (selection.navigation == nil) == (buttons == nil), label.token != buttons?.token else { return false }
        let lifetime = Lifetime(selection, selected: address.presentedTab)
        if previous != lifetime { page += 1 }
        displayed = selection
        let frame = Frame(window: label.window, revision: revision, page: page, address: label, navigation: buttons)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 1 << 20, send(bytes), check(selection)
        else { return false }
        previous = lifetime
        accepted = true
        return true
    }

    /// A selected Folio has an address binding but no native web page. Validate the
    /// actual published selection for actions that can accompany either kind of tab.
    func matchesDisplayedSelection() -> Bool {
        guard !busy, let displayed else { return false }
        busy = true
        defer { busy = false }
        return check(displayed)
    }

    func matchesEmptySelection() -> Bool {
        displayed?.nativePage == nil && address.presentedTab == nil && matchesDisplayedSelection()
    }

    func resolve(_ bytes: Data) -> Target? {
        guard !busy, let current = sample.value else { return nil }
        busy = true
        defer { busy = false }
        guard check(current) else { retire(); return nil }
        let result = address.resolve(bytes).map(Target.address) ?? navigation.resolve(bytes).map(Target.navigation)
        if result != nil { clearBindings() }
        return result
    }
}
