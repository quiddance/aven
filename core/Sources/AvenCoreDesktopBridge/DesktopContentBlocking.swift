import AvenCore
import Foundation

public typealias DesktopContentBlockingState = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void
public typealias DesktopContentBlockingRow =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, Int32, Int32) -> Void

@c(aven_core_workspace_visit_content_blocking)
public func visitDesktopContentBlocking(
    _ handle: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?,
    _ state: DesktopContentBlockingState?, _ row: DesktopContentBlockingRow?
) -> Int32 {
    guard let handle, let state, let row else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    var visited = false
    owner.visitSnapshot { workspace in
        let preferences = (workspace.preferences ?? BrowserPreferences()).contentBlocking
        state(context, preferences.blockAds ? 1 : 0, preferences.blockTrackers ? 1 : 0)
        for rule in preferences.exceptions.sorted(by: { $0.host < $1.host }) {
            rule.host.withCString { row(context, $0, rule.allowAds ? 1 : 0, rule.allowTrackers ? 1 : 0) }
        }
        visited = true
    }
    return visited ? 1 : 0
}

@c(aven_core_workspace_set_content_blocking_exception)
public func setDesktopContentBlockingException(
    _ handle: UnsafeMutableRawPointer?, _ input: UnsafePointer<CChar>?, _ ads: Int32, _ trackers: Int32,
    _ addOnly: Int32, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        guard let handle, let input, let text = String(validatingCString: input), text.utf8.count <= 16_384,
            let host = SiteBlockingException.normalizedHost(text), (0...1).contains(ads), (0...1).contains(trackers),
            (0...1).contains(addOnly)
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let rule = SiteBlockingException(host: host, allowAds: ads == 1, allowTrackers: trackers == 1)
        try owner.mutate { workspace in
            if addOnly == 1 {
                let current = (workspace.preferences ?? BrowserPreferences()).contentBlocking.exception(for: host)
                if current.allowAds || current.allowTrackers { return }
            }
            guard workspace.updateBrowserPreferences({ $0.contentBlocking.replaceException(rule) }) != nil else {
                throw WorkspaceStatus.invalid
            }
        }
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}
