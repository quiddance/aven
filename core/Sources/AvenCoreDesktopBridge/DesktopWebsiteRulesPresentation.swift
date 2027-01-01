import AvenCore
import Foundation

/// Inactive Website Profiles sheet. The host admits only its current Links
/// sheet and remains responsible for comparing the expected assignment on save.
final class DesktopWebsiteRulesPresentation {
    typealias Navigation = DesktopSettingsNavigation

    /// Supply a fresh presentation workspace and rotate revision on store or access changes.
    struct Mac {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let workspace: Workspace
    }

    enum Effect: Equatable {
        case add(host: String, expected: UUID?, requested: UUID)
        case assign(host: String, expected: UUID, requested: UUID?)
        case done
    }

    private struct Rule: Encodable, Equatable {
        let host: String
        let selected: Int
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        var revision: UInt64
        let style: String
        let profiles: [String]
        var draftProfile: Int
        var rules: [Rule]

        static let byteLimit = 1 << 20

        static func fits(ruleCount: Int, pickerBytes: Int) -> Bool {
            ruleCount <= 4096 && pickerBytes > 0 && pickerBytes <= byteLimit && ruleCount + 1 <= (8 << 20) / pickerBytes
        }
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Navigation.Scope
        let frame: Frame
        let sourceRevision: UInt64
        let access: UInt64?
        let space, profile: UUID
        let ids: [UUID]
        let pickerBytes: Int

        // Only one assignment changes. Reuse the already validated labels and
        // sorted rows instead of parsing every host again on each keystroke.
        func canPresentAddition(_ workspace: Workspace, host: String, profile: Int) -> Bool {
            var candidate = workspace
            guard frame.revision < .max,
                candidate.setWebsiteProfile(ids[profile], for: host, isPrivate: false),
                let assignments = candidate.websiteProfiles, assignments[host] == ids[profile],
                Frame.fits(ruleCount: assignments.count, pickerBytes: pickerBytes)
            else { return false }
            var next = frame
            next.revision += 1
            next.draftProfile = profile
            let index = next.rules.firstIndex { $0.host >= host } ?? next.rules.endIndex
            if index < next.rules.count, next.rules[index].host == host {
                next.rules[index] = Rule(host: next.rules[index].host, selected: profile)
            } else {
                next.rules.insert(Rule(host: host, selected: profile), at: index)
            }
            guard let data = try? JSONEncoder().encode(next) else { return false }
            return data.count <= Frame.byteLimit
        }

        func effect(_ bytes: Data) -> Effect? {
            guard let action = String(data: bytes, encoding: .ascii) else { return nil }
            if action == "done|1" { return .done }
            let parts = action.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let indices = parts[1].split(separator: ":", omittingEmptySubsequences: false)
            guard let first = indices.first, let row = Int(first), String(row) == first,
                frame.rules.indices.contains(row)
            else { return nil }
            let rule = frame.rules[row]
            let expected = ids[rule.selected]
            if parts[0] == "remove", indices.count == 1 {
                return .assign(host: rule.host, expected: expected, requested: nil)
            }
            guard parts[0] == "profile", indices.count == 2,
                let index = Int(indices[1]), String(index) == indices[1],
                ids.indices.contains(index), index != rule.selected
            else { return nil }
            return .assign(host: rule.host, expected: expected, requested: ids[index])
        }
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?
    private var draftProfile: UUID?
    private var token: UInt64 = 0
    private var pending: (host: String, requested: UUID)?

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
        pending = nil
        draftProfile = nil
    }

    func present(
        from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, mac: Mac? = nil,
        draftProfile: UUID? = nil
    ) -> Data? {
        pending = nil
        self.draftProfile = draftProfile
        guard let data = delivery.present({ read(scope, current, admitted, mac) }), data.count <= Frame.byteLimit else {
            retire()
            return nil
        }
        return data
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, mac: Mac? = nil) -> Bool {
        delivery.isCurrent { read($0, current, admitted, mac) }
    }

    /// A stale editor cannot replace the current draft. Every current edit,
    /// including invalid input, withdraws the previous Add action.
    func validate(
        _ text: String, profile: Int, revision: UInt64, current: Navigation.Host, admitted: Bool, mac: Mac? = nil
    ) -> UInt64? {
        guard revision == self.revision else { return nil }
        pending = nil
        guard text.utf8.count <= 16_384, !text.utf8.contains(0), token < .max,
            let host = WebsiteProfile.host(from: text), Self.validLabel(host),
            WebsiteProfile.host(from: host) == host
        else { return nil }
        var observed: Presentation?
        guard
            delivery.isCurrent({
                observed = read($0, current, admitted, mac)
                return observed
            }), let observed, observed.ids.indices.contains(profile),
            let workspace = mac?.workspace ?? owner?.snapshot,
            workspace.canAddWebsiteRule(text, profile: observed.ids[profile]),
            observed.canPresentAddition(workspace, host: host, profile: profile)
        else { return nil }
        token += 1
        pending = (host, observed.ids[profile])
        return token
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, mac: Mac? = nil) -> Effect? {
        let draft = pending
        return delivery.resolve(
            data,
            read: {
                pending = nil
                return read($0, current, admitted, mac)
            }
        ) { presentation, bytes in
            guard let draft, bytes.elementsEqual("add|\(token)".utf8) else { return presentation.effect(bytes) }
            guard let workspace = mac?.workspace ?? owner?.snapshot,
                workspace.canAddWebsiteRule(draft.host, profile: draft.requested)
            else { return nil }
            return .add(
                host: draft.host, expected: workspace.websiteProfiles?[draft.host], requested: draft.requested)
        }
    }

    private static func validLabel(_ value: String) -> Bool {
        value.utf8.count <= 4096 && value.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
            && !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
    }

    private func read(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ mac: Mac?
    ) -> Presentation? {
        guard navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.links)
        else { return nil }
        let workspace: Workspace
        let style: String
        let sourceRevision: UInt64
        switch (host, mac) {
        case (.macOS(_, _, _, true), let mac?):
            guard mac.scope == scope, mac.source == macSource else { return nil }
            workspace = mac.workspace
            style = "mac"
            sourceRevision = mac.revision
        case (.windows, nil):
            guard let owner, !owner.visiting, let snapshot = owner.snapshot,
                owner.spaceIsAccessible(snapshot.selectedSpaceID)
            else { return nil }
            workspace = snapshot
            style = "windows"
            sourceRevision = owner.revision
        default: return nil
        }

        guard let space = workspace.spaces.first(where: { $0.id == workspace.selectedSpaceID }),
            space.protection == nil
        else { return nil }
        let profiles = workspace.profilesAvailable(toSpace: space.id)
        let assignments = workspace.websiteProfiles ?? [:]
        guard profiles.count <= 4096 else { return nil }
        var positions: [UUID: Int] = [:]
        // Each row's picker materializes its own copy of the complete option list.
        var pickerBytes = 0
        for (index, profile) in profiles.enumerated() {
            guard positions.updateValue(index, forKey: profile.id) == nil,
                owner?.profileIsAccessible(profile.id) != false, Self.validLabel(profile.name)
            else { return nil }
            pickerBytes += profile.name.utf8.count + 64
        }
        guard let active = positions[space.profileID],
            Frame.fits(ruleCount: assignments.count, pickerBytes: pickerBytes)
        else { return nil }
        var rules: [Rule] = []
        for (host, id) in assignments.sorted(by: { $0.key < $1.key }) {
            guard let index = positions[id], Self.validLabel(host), WebsiteProfile.host(from: host) == host,
                WebsiteProfile.allowsAssignment(for: host)
            else { return nil }
            rules.append(Rule(host: host, selected: index))
        }
        let frame = Frame(
            window: scope.window, session: session, revision: revision, style: style,
            profiles: profiles.map(\.name), draftProfile: draftProfile.flatMap { positions[$0] } ?? active, rules: rules
        )
        return Presentation(
            scope: scope, frame: frame, sourceRevision: sourceRevision, access: owner?.protectedAccessRevision,
            space: space.id, profile: space.profileID, ids: profiles.map(\.id), pickerBytes: pickerBytes)
    }
}
