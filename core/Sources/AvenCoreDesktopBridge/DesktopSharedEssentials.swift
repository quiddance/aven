import AvenCore
import Foundation

@c(aven_core_workspace_bind_essential_pages)
public func desktopBindEssentialPages(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?, _ loaded: DesktopTabLoaded?
) -> Int32 {
    guard let handle, let context, let loaded else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard !owner.visiting, !owner.essentialPagesBound else { return 0 }
    owner.bindEssentialPages { id in id.uuidString.withCString { loaded(context, $0) != 0 } }
    return 1
}

private struct SharingRequest: Decodable {
    let op: String
    let id: String
    let enabled: Bool?
}

private enum EssentialContext: Int32 {
    case regular, detached, restoring
}

// Settings belongs to the regular window that opened it. Never use the preview
// picker's Space or silently substitute the primary window for a retired child.
@c(aven_core_workspace_shared_essentials)
public func desktopSharedEssentials(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ rawContext: Int32, _ request: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let context = EssentialContext(rawValue: rawContext), let request,
        let raw = String(validatingCString: request), raw.utf8.count <= 1024,
        let input = try? JSONDecoder().decode(SharingRequest.self, from: Data(raw.utf8)),
        input.op == "sharedEssentials"
    else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.flatMap(owner.regularWindow(for:))
    guard !owner.visiting, child == nil || window != nil, let workspace = owner.rawCommandSnapshot(in: window?.id)
    else { return nil }
    let id = workspace.selectedSpaceID
    let available =
        owner.essentialPagesBound && owner.spaceIsAccessible(id)
        && workspace.canToggleSharedEssentials(in: id, isPrivate: false, isDetached: context == .detached)
    var response: IntegrationData = [
        "available": available, "enabled": workspace.sharesEssentials,
        "source": available ? id.uuidString : "",
        "name": available ? workspace.spaces.first(where: { $0.id == id })?.name ?? "" : "",
    ]
    if !available {
        let regular = workspace.spaces.contains { $0.id == id && $0.protection == nil }
        response["reason"] =
            regular && context != .detached && owner.essentialPagesBound
            ? "Only web addresses can be shared. Check the Essentials in this Space."
            : "Open Settings from a regular window in an unprotected Space."
    } else if context == .restoring, input.enabled == true, !workspace.sharesEssentials {
        response["error"] = "An Essential is still opening. Try sharing again when it finishes."
    } else if let enabled = input.enabled, enabled != workspace.sharesEssentials {
        do {
            guard input.id == id.uuidString else { throw WorkspaceStatus.invalid }
            try owner.mutate(in: window?.id ?? owner.primaryWindowID) { current in
                guard current.selectedSpaceID == id,
                    current.updateBrowserPreferences({ $0.shareEssentials = enabled }) != nil
                else { throw WorkspaceStatus.invalid }
            }
            owner.integrations.reads.prune(owner)
            response["enabled"] = enabled
            response["changed"] = true
        } catch {
            response["error"] =
                input.id == id.uuidString
                ? (error as? WorkspaceStatus ?? .ioError).message
                : "The current Space changed. Check its Essentials and try again."
        }
    }
    guard let data = try? JSONSerialization.data(withJSONObject: response) else { return nil }
    return copyString(String(decoding: data, as: UTF8.self))
}
