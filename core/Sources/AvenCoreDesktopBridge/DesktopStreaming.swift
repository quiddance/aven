import AvenCore
import Foundation

public typealias DesktopStreamingSiteVisitor = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>) -> Void

@c(aven_core_streaming_sites_visit)
public func desktopStreamingSitesVisit(_ context: UnsafeMutableRawPointer?, _ visit: DesktopStreamingSiteVisitor?)
    -> Int32
{
    guard let visit else { return 0 }
    for site in StreamingRules.suggestions {
        site.withCString { visit(context, $0) }
    }
    return 1
}

/// Read-only status for a committed page. Neither listed nor standard authorizes a switch.
@c(aven_core_streaming_page_status)
public func desktopStreamingPageStatus(
    _ handle: UnsafeMutableRawPointer?, _ spaceID: UnsafePointer<CChar>?, _ tabID: UnsafePointer<CChar>?,
    _ profileID: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?, _ isPrivate: Int32
) -> Int32 {
    func id(_ value: UnsafePointer<CChar>?) -> UUID? {
        value.flatMap { String(validatingCString: $0) }.flatMap(UUID.init(uuidString:))
    }
    guard isPrivate == 0, let handle, let space = id(spaceID), let tab = id(tabID), let profile = id(profileID),
        let address, let text = String(validatingCString: address),
        let url = URL(string: text, encodingInvalidCharacters: false)
    else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard !owner.visiting, owner.profileIsAccessible(profile), let workspace = owner.rawSnapshot,
        let location = workspace.tabLocation(tab), workspace.spaces[location.space].id == space,
        let host = workspace.streamingHost(tab: tab, profile: profile, url: url, isPrivate: false)
    else { return 0 }
    return StreamingRules.suggestions.contains(host) ? 2 : 1
}
