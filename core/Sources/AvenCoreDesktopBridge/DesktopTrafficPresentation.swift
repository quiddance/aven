import AvenCore
import Foundation

/// One inactive Links sheet. Keep the same owner across draft edits and
/// retire it when the sheet closes. Only the host may commit a save request.
final class DesktopTrafficPresentation {
    typealias Navigation = DesktopSettingsNavigation

    /// Supply the authoritative workspace before redaction. Rotate revision
    /// on source or access changes, including unlocks between observations.
    struct Mac {
        let scope: Navigation.Scope
        let source: UUID
        let revision: UInt64
        let workspace: Workspace
        let locked: Set<UUID>
    }

    enum Effect: Equatable {
        case edited
        case save(BrowserPreferences)
        case cancel
    }

    private struct Source {
        let workspace: Workspace
        let locked: Set<UUID>
        let style: String
        let revision: UInt64
        let access: UInt64?
    }

    private struct Row: Encodable, Equatable {
        let enabled: Bool
        let match, pattern: String
        let space: Int

        init(_ rule: TrafficRule, space: Int) {
            enabled = rule.enabled
            match = rule.match.rawValue
            pattern = rule.pattern
            self.space = space
        }
    }

    private struct Frame: Encodable, Equatable {
        let version = 1
        let window, session: UUID
        var revision: UInt64
        let style: String
        var spaces: [String] = []
        var rules: [Row] = []
        var fallback = 0
        var canAdd = false
        var canSave = false
        let unavailable: String?

        static let limit = 1 << 20

        // Reserve both fixed fallback choices as well as each destination.
        var pickerBudget: DesktopSettingsPickerBudget {
            DesktopSettingsPickerBudget(labels: spaces, overhead: 160)
        }

        func canStageAddition(selected: UUID, index: Int?, budget: DesktopSettingsPickerBudget) -> Bool {
            guard let index, revision < .max, budget.fits(ruleCount: rules.count + 1) else { return false }
            var next = self
            next.revision += 1
            next.rules.append(Row(TrafficRule(pattern: "", spaceID: selected), space: index))
            next.canSave = false
            next.canAdd = false
            return next.fits
        }

        var fits: Bool {
            guard let bytes = try? JSONEncoder().encode(self) else { return false }
            return bytes.count <= Self.limit
        }
    }

    private struct Presentation: DesktopSettingsEvidence {
        let scope: Navigation.Scope
        var frame: Frame
        let sourceRevision: UInt64
        let access: UInt64?
        let selected: UUID
        let spaces: [UUID]
        let locked: Set<UUID>
        let rules: [UUID]
    }

    private let delivery = DesktopSettingsDelivery<Presentation>()
    var session: UUID { delivery.session }
    var revision: UInt64 { delivery.revision }
    private let navigation: Navigation
    private weak var owner: DesktopWorkspace?
    private let macSource: UUID?
    private var sheet: Navigation.Scope?
    private var draft: TrafficRulesDraft?
    private var retired = false
    private var rejectedRows: Set<Int> = []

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
        draft = nil
        rejectedRows.removeAll()
        retired = true
    }

    // Denial may coincide with a lock, including between consuming an edit
    // and presenting its successor. Drop the session before reading any data.
    private func checkAdmission(_ admitted: Bool) -> Bool {
        if !admitted, sheet != nil { retire() }
        return admitted && !retired
    }

    func present(from scope: Navigation.Scope, current: Navigation.Host, admitted: Bool, mac: Mac? = nil) -> Data? {
        guard checkAdmission(admitted) else { return nil }
        guard
            let data = delivery.present({
                guard let source = refreshDraft(scope, current, admitted, mac) else { return nil }
                return read(scope, source)
            }), data.count <= Frame.limit
        else {
            delivery.retire()
            return nil
        }
        rejectedRows.removeAll()
        return data
    }

    func isCurrent(current: Navigation.Host, admitted: Bool, mac: Mac? = nil) -> Bool {
        currentSource(revision, current, admitted, mac) != nil
    }

    /// URL input belongs to the editor. Preview against the currently displayed
    /// draft without retaining the URL or consuming an edit.
    func preview(
        _ text: String, revision: UInt64, current: Navigation.Host, admitted: Bool, mac: Mac? = nil
    ) -> String? {
        guard let latest = currentSource(revision, current, admitted, mac),
            rejectedRows.isEmpty, text.utf8.count <= 16_384, var copy = draft
        else { return nil }
        copy.testURL = text
        return copy.preview(in: latest.workspace)
    }

    /// Keep the editor and its revision alive. A rejected value belongs to
    /// the field only, so it must be corrected before using the draft.
    func editPattern(
        _ text: String, row: Int, revision: UInt64, current: Navigation.Host, admitted: Bool, mac: Mac? = nil
    ) -> (canSave: Bool, canAdd: Bool)? {
        guard checkAdmission(admitted), let sheet, let latest = refreshDraft(sheet, current, admitted, mac),
            revision == self.revision, var next = draft, next.unavailable == nil
        else { return nil }
        let updated = delivery.updateCurrent({ read($0, latest) }) { presentation in
            // Collapse out-of-range indices to one marker until the next frame.
            rejectedRows.insert(next.rules.indices.contains(row) ? row : -1)
            guard next.rules.indices.contains(row), Self.valid(text), revision < .max else { return false }
            next.rules[row].pattern = text
            var frame = presentation.frame
            frame.rules[row] = Row(next.rules[row], space: frame.rules[row].space)
            frame.canSave = next.isValid(in: latest.workspace)
            frame.canAdd = frame.canStageAddition(
                selected: presentation.selected, index: presentation.spaces.firstIndex(of: presentation.selected),
                budget: frame.pickerBudget)
            // A successor revision has at least as many digits as the current
            // one. Reserve the longer disabled Add flag for the next frame.
            var successor = frame
            successor.revision += 1
            successor.canAdd = false
            guard frame.canAdd || successor.fits else { return false }
            presentation.frame = frame
            return true
        }
        guard let updated else { return nil }
        draft = next
        rejectedRows.remove(row)
        return rejectedRows.isEmpty ? (updated.frame.canSave, updated.frame.canAdd) : (false, false)
    }

    private func currentSource(
        _ revision: UInt64, _ current: Navigation.Host, _ admitted: Bool, _ mac: Mac?
    ) -> Source? {
        guard checkAdmission(admitted), let sheet, let latest = refreshDraft(sheet, current, admitted, mac),
            revision == self.revision, delivery.isCurrent({ read($0, latest) })
        else { return nil }
        return latest
    }

    func resolve(_ data: Data, current: Navigation.Host, admitted: Bool, mac: Mac? = nil) -> Effect? {
        guard checkAdmission(admitted) else { return nil }
        let latest = sheet.flatMap { refreshDraft($0, current, admitted, mac) }
        // While a field needs correction, only Cancel may consume this frame.
        return delivery.resolve(
            data, accepts: { rejectedRows.isEmpty || $0.elementsEqual("cancel|1".utf8) },
            read: { scope in latest.flatMap { read(scope, $0) } }
        ) { presentation, bytes in
            guard let latest, let action = String(data: bytes, encoding: .ascii) else { return nil }
            return apply(action, presentation, latest)
        }
    }

    // The draft outlives a consumed frame. Observe withdrawals even when
    // delivery skips its read callback between an edit and the next frame.
    private func refreshDraft(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ mac: Mac?
    ) -> Source? {
        guard let latest = source(scope, host, admitted, mac) else { return nil }
        draft = draft?.refreshed(in: latest.workspace, locked: latest.locked)
        return latest
    }

    private func source(
        _ scope: Navigation.Scope, _ host: Navigation.Host, _ admitted: Bool, _ mac: Mac?
    ) -> Source? {
        guard !retired, sheet == nil || sheet == scope, navigation.accepts(scope, current: host, admitted: admitted),
            navigation.snapshot.pane == .section(.links)
        else { return nil }
        switch (host, mac) {
        case (.macOS(_, _, _, true), let mac?):
            guard mac.scope == scope, mac.source == macSource else { return nil }
            return Source(
                workspace: mac.workspace, locked: mac.locked, style: "mac", revision: mac.revision, access: nil)
        case (.windows, nil):
            guard let owner, !owner.visiting, let workspace = owner.rawCommandSnapshot(in: nil) else { return nil }
            let locked = owner.lockedTrafficSpaces(in: workspace)
            return Source(
                workspace: workspace, locked: locked, style: "windows", revision: owner.revision,
                access: owner.protectedAccessRevision)
        default: return nil
        }
    }

    private func read(_ scope: Navigation.Scope, _ source: Source) -> Presentation? {
        let workspace = source.workspace
        let current = draft ?? TrafficRulesDraft(workspace: workspace, locked: source.locked)
        draft = current
        sheet = scope
        var frame = Frame(
            window: scope.window, session: session, revision: revision, style: source.style,
            unavailable: current.unavailable)
        var spaces: [UUID] = []
        if current.unavailable == nil {
            // The shared initializer filters missing targets. Never offer to overwrite
            // saved assignments that could not be represented by this editor.
            let all = Set(workspace.spaces.map(\.id))
            guard all.count == workspace.spaces.count, all.contains(workspace.selectedSpaceID),
                workspace.preferences?.trafficRules.allSatisfy({ all.contains($0.spaceID) }) != false,
                workspace.preferences?.defaultLinkSpaceID.map(all.contains) != false,
                current.rules.count <= 4096, Set(current.rules.map(\.id)).count == current.rules.count
            else {
                retire()
                return nil
            }
            var positions: [UUID: Int] = [:]
            for space in workspace.spaces where !source.locked.contains(space.id) {
                guard spaces.count < 4094, Self.valid(space.name),
                    space.name.unicodeScalars.contains(where: { !$0.properties.isWhitespace })
                else { return nil }
                positions[space.id] = spaces.count
                spaces.append(space.id)
                frame.spaces.append(space.name)
            }
            let budget = frame.pickerBudget
            guard budget.fits(ruleCount: current.rules.count) else { return nil }
            for rule in current.rules {
                guard let index = positions[rule.spaceID], Self.valid(rule.pattern) else { return nil }
                frame.rules.append(Row(rule, space: index))
            }
            switch current.fallback {
            case "glance": break
            case "current": frame.fallback = 1
            default:
                guard let id = UUID(uuidString: current.fallback), let index = positions[id] else { return nil }
                frame.fallback = 2 + index
            }
            frame.canSave = current.isValid(in: workspace)
            frame.canAdd = frame.canStageAddition(
                selected: workspace.selectedSpaceID, index: positions[workspace.selectedSpaceID], budget: budget)
        }
        return Presentation(
            scope: scope, frame: frame, sourceRevision: source.revision, access: source.access,
            selected: workspace.selectedSpaceID, spaces: spaces, locked: source.locked, rules: current.rules.map(\.id))
    }

    private static func valid(_ text: String) -> Bool {
        text.utf8.count <= 4096 && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private func apply(_ action: String, _ presentation: Presentation, _ source: Source) -> Effect? {
        if action == "cancel|1" {
            retire()
            return .cancel
        }
        guard var next = draft, next.unavailable == nil else { return nil }
        if action == "save|1" {
            guard presentation.frame.canSave,
                let preferences = next.applying(in: source.workspace, locked: source.locked)
            else { return nil }
            return .save(preferences)
        }
        let parts = action.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2, revision < .max else { return nil }
        let indices = parts[1].split(separator: ":", omittingEmptySubsequences: false)
        let rowEdit = parts[0] == "match" || parts[0] == "space" || parts[0] == "enabled"
        guard indices.count == (rowEdit ? 2 : 1), let index = Int(indices[0]),
            index >= 0, String(index) == indices[0]
        else { return nil }
        var frame = presentation.frame
        frame.revision += 1
        frame.canAdd = false
        switch parts[0] {
        case "match", "space", "enabled":
            guard next.rules.indices.contains(index), let choice = Int(indices[1]),
                String(choice) == indices[1]
            else { return nil }
            var space = frame.rules[index].space
            if parts[0] == "enabled" {
                guard (0...1).contains(choice), next.rules[index].enabled != (choice == 1) else { return nil }
                next.rules[index].enabled = choice == 1
            } else if parts[0] == "match" {
                let matches = TrafficMatch.allCases
                guard matches.indices.contains(choice), next.rules[index].match != matches[choice] else { return nil }
                next.rules[index].match = matches[choice]
            } else {
                guard presentation.spaces.indices.contains(choice), space != choice else { return nil }
                next.rules[index].spaceID = presentation.spaces[choice]
                space = choice
            }
            frame.rules[index] = Row(next.rules[index], space: space)
            guard frame.fits else { return nil }
        case "add" where index == 1 && presentation.frame.canAdd:
            next.rules.append(TrafficRule(pattern: "", spaceID: presentation.selected))
        case "fallback" where index < presentation.spaces.count + 2 && index != presentation.frame.fallback:
            switch index {
            case 0: next.fallback = "glance"
            case 1: next.fallback = "current"
            default: next.fallback = presentation.spaces[index - 2].uuidString
            }
            frame.fallback = index
            guard frame.fits else { return nil }
        case "remove" where next.rules.indices.contains(index):
            next.rules.remove(at: index)
        case "up", "down":
            let offset = parts[0] == "up" ? -1 : 1
            guard next.rules.indices.contains(index), next.rules.indices.contains(index + offset) else { return nil }
            // Moving a row preserves the encoded length except at a revision digit boundary.
            if String(frame.revision).count != String(revision).count, !frame.fits { return nil }
            next.move(next.rules[index].id, by: offset)
        default: return nil
        }
        draft = next
        return .edited
    }
}
