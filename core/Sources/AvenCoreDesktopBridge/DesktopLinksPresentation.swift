import AvenCore
import Foundation

/// One inactive Links pane. Supply fresh admission and observations on every dispatch.
final class DesktopLinksPresentation {
    typealias Navigation = DesktopSettingsNavigation

    struct MacSnapshot {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let preferences: BrowserPreferences
    }

    struct Capabilities: OptionSet, Sendable {
        let rawValue: UInt16
        static let openGlance = Self(rawValue: 1 << 0)
        static let global = Self(rawValue: 1 << 1)
        static let modifier = Self(rawValue: 1 << 2)
        static let external = Self(rawValue: 1 << 3)
        static let archive = Self(rawValue: 1 << 4)
        static let hover = Self(rawValue: 1 << 5)
        static let shift = Self(rawValue: 1 << 6)
        static let pinned = Self(rawValue: 1 << 7)
        static let websites = Self(rawValue: 1 << 8)
        static let traffic = Self(rawValue: 1 << 9)
        /// Keep existing preference hosts opted out of routing until they supply each entry point.
        static let all: Self = [.openGlance, .global, .modifier, .external, .archive, .hover, .shift, .pinned]
    }

    enum Availability {
        case macOS(MacSnapshot, capabilities: Capabilities, shortcut: String?)
        case windows(capabilities: Capabilities, shortcut: String?, canEnableGlobal: Bool)
    }

    enum Effect: Equatable {
        case openGlance
        case global(Bool)
        case modifier(Bool)
        /// Use the existing external-links setter, which also clears defaultLinkSpaceID.
        case external(Bool)
        case archive(Int)
        case hover(QuickViewHoverModifier)
        case shift(Bool)
        case pinned(Bool)
        case websites
        case traffic
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        let revision: UInt64
        let style: String
        let openGlance: Bool?
        let shortcut: String?
        let global, globalDisabled, modifier, external: Bool?
        let archive: Int?
        let hover: QuickViewHoverModifier?
        let shift, pinned, websites, traffic: Bool?

        func effect(for change: Data) -> Effect? {
            guard let suffix = String(data: change, encoding: .ascii),
                let separator = suffix.firstIndex(of: "|")
            else { return nil }
            let value = suffix[suffix.index(after: separator)...]
            func toggle(_ old: Bool?, _ make: (Bool) -> Effect) -> Effect? {
                guard let old, value == (old ? "0" : "1") else { return nil }
                return make(!old)
            }
            switch suffix[..<separator] {
            case "openGlance": return openGlance == true && value == "1" ? .openGlance : nil
            case "global": return globalDisabled == true ? nil : toggle(global, Effect.global)
            case "modifier": return toggle(modifier, Effect.modifier)
            case "external": return toggle(external, Effect.external)
            case "shift": return toggle(shift, Effect.shift)
            case "pinned": return toggle(pinned, Effect.pinned)
            case "routing":
                switch value {
                case "websites" where websites == true: return .websites
                case "traffic" where traffic == true: return .traffic
                default: return nil
                }
            case "archive":
                guard let archive, let hours = Int(value), String(hours) == value, hours != archive,
                    BrowserPreferences.isValidGlanceArchiveHours(hours)
                else { return nil }
                return .archive(hours)
            case "hover":
                guard let hover, let next = QuickViewHoverModifier(rawValue: String(value)), next != hover
                else { return nil }
                return .hover(next)
            default: return nil
            }
        }
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Navigation.Scope
        let frame: Frame
        let access: UInt64?
        let sourceRevision: UInt64
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?

    init(navigation: Navigation, owner: DesktopWorkspace) {
        self.navigation = navigation
        self.owner = owner
        macSource = nil
    }

    init(navigation: Navigation, macSource: UUID) {
        self.navigation = navigation
        self.macSource = macSource
    }

    func retire() {
        delivery.retire()
    }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, availability: Availability)
        -> Data?
    {
        delivery.present { read(scope, current, admitted, availability) }
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, availability: Availability) -> Bool {
        delivery.isCurrent { read($0, current, admitted, availability) }
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, availability: Availability) -> Effect? {
        delivery.resolve(data, read: { read($0, current, admitted, availability) }) {
            $0.frame.effect(for: $1)
        }
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ availability: Availability
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.links)
        else { return nil }
        let style: String
        let sourceRevision: UInt64
        let preferences: BrowserPreferences
        let capabilities: Capabilities
        let shortcut: String?
        let canEnableGlobal: Bool
        switch (host, availability) {
        case (.macOS, .macOS(let mac, let supported, let label)):
            guard mac.source == macSource, mac.scope == scope else { return nil }
            style = "mac"
            canEnableGlobal = true
            sourceRevision = mac.revision
            preferences = mac.preferences
            capabilities = supported
            shortcut = label
        case (.windows, .windows(let supported, let label, let enable)):
            guard let owner, !owner.visiting, let workspace = owner.snapshot else { return nil }
            style = "windows"
            canEnableGlobal = enable
            sourceRevision = owner.revision
            preferences = workspace.preferences ?? BrowserPreferences()
            capabilities = supported
            shortcut = label
        default: return nil
        }
        guard !capabilities.isEmpty, capabilities.isSubset(of: [.all, .websites, .traffic]) else { return nil }
        if let shortcut {
            guard capabilities.contains(.global), shortcut.utf8.count <= 128,
                shortcut.unicodeScalars.contains(where: { !$0.properties.isWhitespace }),
                !shortcut.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return nil }
        }
        if capabilities.contains(.archive),
            !BrowserPreferences.isValidGlanceArchiveHours(preferences.glanceArchiveHours)
        {
            return nil
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: style,
            openGlance: capabilities.contains(.openGlance) ? true : nil, shortcut: shortcut,
            global: capabilities.contains(.global) ? preferences.glanceGlobalShortcut : nil,
            globalDisabled: capabilities.contains(.global) && !canEnableGlobal && !preferences.glanceGlobalShortcut
                ? true : nil,
            modifier: capabilities.contains(.modifier) ? preferences.glanceModifierClick : nil,
            external: capabilities.contains(.external) ? preferences.externalLinksInGlance : nil,
            archive: capabilities.contains(.archive) ? preferences.glanceArchiveHours : nil,
            hover: capabilities.contains(.hover) ? preferences.quickViewHoverModifier : nil,
            shift: capabilities.contains(.shift) ? preferences.quickViewShiftClick : nil,
            pinned: capabilities.contains(.pinned) ? preferences.quickViewPinnedLinks : nil,
            websites: capabilities.contains(.websites) ? true : nil,
            traffic: capabilities.contains(.traffic) ? true : nil)
        return Presentation(
            scope: scope, frame: frame, access: owner?.protectedAccessRevision, sourceRevision: sourceRevision)
    }
}
