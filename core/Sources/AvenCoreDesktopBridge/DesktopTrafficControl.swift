import AvenCore
import Foundation

private enum DesktopTrafficEdit: Int32 {
    case add, remove, up, down, enabled, match, pattern, space, fallback, testURL
}

extension DesktopWorkspace {
    fileprivate func lockedTrafficSpaces(in workspace: Workspace) -> Set<UUID> {
        Set(workspace.spaces.filter { !protectedAccess.isAccessible($0) }.map(\.id))
    }
}

private final class DesktopTrafficControl {
    weak var owner: DesktopWorkspace?
    let child: UUID?
    var draft: TrafficRulesDraft
    var visiting = false

    init?(owner: DesktopWorkspace, child: UUID?) {
        guard !owner.visiting, let workspace = owner.rawCommandSnapshot(in: child) else { return nil }
        self.owner = owner
        self.child = child
        draft = TrafficRulesDraft(workspace: workspace, locked: owner.lockedTrafficSpaces(in: workspace))
    }

    func refresh(_ owner: DesktopWorkspace) -> Bool {
        guard let workspace = owner.rawCommandSnapshot(in: child) else { return false }
        draft = draft.refreshed(in: workspace, locked: owner.lockedTrafficSpaces(in: workspace))
        return true
    }

    func edit(_ action: DesktopTrafficEdit, id: String, value: String) -> Bool {
        guard !visiting, let owner, !owner.visiting, let workspace = owner.commandSnapshot(in: child)
        else {
            return false
        }
        guard refresh(owner), draft.unavailable == nil else { return false }
        switch action {
        case .add:
            guard owner.spaceIsAccessible(workspace.selectedSpaceID) else { return false }
            draft.rules.append(TrafficRule(pattern: "", spaceID: workspace.selectedSpaceID))
        case .fallback:
            guard
                value == "glance" || value == "current"
                    || workspace.spaces.contains(where: {
                        $0.id.uuidString == value && owner.protectedAccess.isAccessible($0)
                    })
            else { return false }
            draft.fallback = value
        case .testURL:
            draft.testURL = value
        default:
            guard let target = UUID(uuidString: id), let index = draft.rules.firstIndex(where: { $0.id == target })
            else { return false }
            switch action {
            case .remove: draft.rules.remove(at: index)
            case .up: draft.move(target, by: -1)
            case .down: draft.move(target, by: 1)
            case .enabled:
                guard value == "0" || value == "1" else { return false }
                draft.rules[index].enabled = value == "1"
            case .match:
                guard let ordinal = Int(value), TrafficMatch.allCases.indices.contains(ordinal) else { return false }
                draft.rules[index].match = TrafficMatch.allCases[ordinal]
            case .pattern: draft.rules[index].pattern = value
            case .space:
                guard let space = UUID(uuidString: value), owner.spaceIsAccessible(space) else { return false }
                draft.rules[index].spaceID = space
            default: return false
            }
        }
        return true
    }
}

public typealias DesktopTrafficStateVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, Int32
    ) -> Void
public typealias DesktopTrafficSpaceVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void
public typealias DesktopTrafficRuleVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void

private func trafficChild(_ child: OpaquePointer?, owner: DesktopWorkspace) -> UUID? {
    child.map(DesktopRegularWindow.fromHandle).flatMap { $0.owner === owner ? $0.id : nil }
}

@c(aven_core_traffic_control_open)
public func openDesktopTrafficControl(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?
) -> UnsafeMutableRawPointer? {
    guard let handle else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = trafficChild(child, owner: owner)
    guard child == nil || window != nil, let session = DesktopTrafficControl(owner: owner, child: window) else {
        return nil
    }
    return Unmanaged.passRetained(session).toOpaque()
}

@c(aven_core_traffic_control_close)
public func closeDesktopTrafficControl(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopTrafficControl>.fromOpaque(handle).release() }
}

@c(aven_core_traffic_control_edit)
public func editDesktopTrafficControl(
    _ handle: UnsafeMutableRawPointer?, _ action: Int32, _ id: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let action = DesktopTrafficEdit(rawValue: action),
        let id = id.map({ String(validatingCString: $0) }) ?? "",
        let value = value.map({ String(validatingCString: $0) }) ?? ""
    else { return 0 }
    return Unmanaged<DesktopTrafficControl>.fromOpaque(handle).takeUnretainedValue().edit(action, id: id, value: value)
        ? 1 : 0
}

@c(aven_core_traffic_control_visit)
public func visitDesktopTrafficControl(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ state: DesktopTrafficStateVisitor?,
    _ space: DesktopTrafficSpaceVisitor?, _ rule: DesktopTrafficRuleVisitor?
) -> Int32 {
    guard let handle, let state, let space, let rule else { return 0 }
    let session = Unmanaged<DesktopTrafficControl>.fromOpaque(handle).takeUnretainedValue()
    guard !session.visiting, let owner = session.owner, !owner.visiting else { return 0 }
    session.visiting = true
    defer { session.visiting = false }
    var visited = false
    owner.visitSnapshot(in: session.child) { workspace in
        guard session.refresh(owner) else { return }
        if let unavailable = session.draft.unavailable {
            unavailable.withCString { state(context, "", "", "", $0, 0) }
            visited = true
            return
        }
        let draft = session.draft
        let valid = draft.isValid(in: workspace)
        draft.fallback.withCString { fallback in
            draft.testURL.withCString { test in
                (draft.preview(in: workspace) ?? "").withCString { preview in
                    state(context, fallback, test, preview, "", valid ? 1 : 0)
                }
            }
        }
        for item in workspace.spaces where owner.protectedAccess.isAccessible(item) {
            item.id.uuidString.withCString { id in
                item.name.withCString { title in
                    item.profileID.uuidString.withCString {
                        space(context, id, title, $0, 1)
                    }
                }
            }
        }
        for item in draft.rules {
            item.id.uuidString.withCString { id in
                item.pattern.withCString { pattern in
                    item.spaceID.uuidString.withCString {
                        rule(
                            context, id, Int32(TrafficMatch.allCases.firstIndex(of: item.match) ?? 1), pattern,
                            $0, item.enabled ? 1 : 0)
                    }
                }
            }
        }
        visited = true
    }
    return visited ? 1 : 0
}

@c(aven_core_traffic_control_save)
public func saveDesktopTrafficControl(
    _ handle: UnsafeMutableRawPointer?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        guard let handle else { throw WorkspaceStatus.invalid }
        let session = Unmanaged<DesktopTrafficControl>.fromOpaque(handle).takeUnretainedValue()
        guard !session.visiting, let owner = session.owner else { throw WorkspaceStatus.invalid }
        try owner.mutate(in: session.child ?? owner.primaryWindowID) { workspace in
            guard session.refresh(owner),
                let preferences = session.draft.applying(
                    in: workspace, locked: owner.lockedTrafficSpaces(in: workspace))
            else { throw WorkspaceStatus.invalid }
            workspace.preferences = preferences
        }
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}
