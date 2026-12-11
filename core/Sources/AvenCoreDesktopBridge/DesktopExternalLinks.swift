import AvenCore
import Foundation

public typealias DesktopExternalDestinationVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32
    ) -> Void

@c(aven_core_workspace_external_destination)
public func desktopExternalDestination(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ address: UnsafePointer<CChar>?,
    _ glanceChord: Int32, _ context: UnsafeMutableRawPointer?, _ visitor: DesktopExternalDestinationVisitor?
) -> Int32 {
    guard let handle, let address, let value = String(validatingCString: address), let url = URL(string: value),
        ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
        glanceChord == 0 || glanceChord == 1, let visitor
    else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.flatMap { owner.regularWindow(for: $0)?.id }
    guard child == nil || window != nil else { return 0 }
    guard !owner.visiting, let workspace = owner.rawCommandSnapshot(in: window) else { return 0 }
    owner.visiting = true
    defer { owner.visiting = false }
    return {
        let kind: Int32
        let space: String
        let profile: UUID
        switch workspace.externalDestination(for: url, glanceChord: glanceChord != 0) {
        case .space(let id):
            guard let index = workspace.spaceIndex(id) else { return 0 }
            kind = 0
            space = id.uuidString
            profile = workspace.spaces[index].profileID
        case .glance:
            guard
                case .create(let record) = workspace.auxiliaryOpen(
                    url, profileID: nil, quickView: false, isPrivate: false, onboarding: false,
                    webLink: true, existingGlances: [])
            else { return 0 }
            kind = 1
            space = ""
            profile = record.profileID
        }
        space.withCString { space in
            profile.uuidString.withCString {
                visitor(context, kind, space, $0, owner.profileIsAccessible(profile) ? 1 : 0)
            }
        }
        return 1
    }()
}

@c(aven_core_workspace_begin_external_glance)
public func beginDesktopExternalGlance(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ address: UnsafePointer<CChar>?,
    _ expectedProfile: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?, _ glanceChord: Int32
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let address, let value = String(validatingCString: address), let url = URL(string: value),
        ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
        let expectedProfile, let profile = String(validatingCString: expectedProfile).flatMap(UUID.init(uuidString:)),
        let page, let pageID = String(validatingCString: page).flatMap(UUID.init(uuidString:)),
        glanceChord == 0 || glanceChord == 1
    else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.flatMap { owner.regularWindow(for: $0)?.id }
    guard child == nil || window != nil, !owner.visiting, let snapshot = owner.rawCommandSnapshot(in: window),
        case .glance = snapshot.externalDestination(for: url, glanceChord: glanceChord != 0),
        case .create(let record) = snapshot.auxiliaryOpen(
            url, profileID: nil, quickView: false, isPrivate: false, onboarding: false,
            webLink: true, existingGlances: []), record.profileID == profile,
        let id = owner.beginGlance(
            from: child.map(DesktopRegularWindow.fromHandle), profile: profile, page: pageID,
            independent: true, externalURL: url)
    else { return nil }
    return copyString(id.uuidString)
}
