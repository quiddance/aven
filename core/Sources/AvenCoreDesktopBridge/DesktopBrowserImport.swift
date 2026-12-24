import AvenCore
import Foundation

private final class DesktopBrowserImport {
    var additions = BrowserImportBatch()
    weak var owner: DesktopWorkspace?
    var sealed = false
    weak var committed: DesktopWorkspace?
    var pendingHistory = Set<UUID>()
}

@c(aven_core_browser_import_setup)
public func desktopBrowserImportSetup(_ workspace: UnsafeMutableRawPointer?) -> Int32 {
    guard let workspace else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    guard !owner.visiting, let snapshot = owner.rawSnapshot else { return 0 }
    return BrowserStartup.destination(
        engineAvailable: true, previewUpdate: false,
        onboardingPending: owner.file.created || snapshot.onboardingPending == true, startupError: false, smoke: false)
        == .onboarding ? 1 : 0
}

@c(aven_core_browser_import_candidate)
public func desktopBrowserCandidate(_ name: UnsafePointer<CChar>?, _ standard: Int32) -> Int32 {
    guard let name, let entry = String(validatingCString: name), !BrowserFolderLayout.reserved(entry)
    else { return 0 }
    if standard == 2 { return 1 }
    guard standard == 0 || standard == 1, ArcSidebarImport.validProfileDirectory(entry), entry.lowercased() != "network"
    else { return 0 }
    return standard == 0 || BrowserProfileSelection.standardChromiumName(entry) != nil ? 1 : 0
}

// Only this stage accepts source bytes. Failed reads leave earlier accepted files intact.
@c(aven_core_browser_import_add)
public func desktopBrowserImportAdd(
    _ output: UnsafeMutablePointer<UnsafeMutableRawPointer?>?, _ format: Int32, _ name: UnsafePointer<CChar>?,
    _ bytes: UnsafePointer<UInt8>?, _ count: Int32,
    _ prefs: UnsafePointer<UInt8>?, _ prefsCount: Int32, _ containers: UnsafePointer<UInt8>?, _ containersCount: Int32,
    _ gecko: UnsafeMutableRawPointer? = nil
) -> Int32 {
    guard count <= BookmarkImport.maximumFileSize, prefsCount <= 4 * 1024 * 1024, containersCount <= 1024 * 1024
    else { return -1 }
    guard let output, let format = BrowserImportBatch.Format(rawValue: format),
        let name, let label = String(validatingCString: name),
        (format == .database || format == .databaseWithVisits) ? count == 0 : (bytes != nil && count > 0),
        prefsCount >= 0, containersCount >= 0
    else { return 0 }
    let draft =
        output.pointee.map { Unmanaged<DesktopBrowserImport>.fromOpaque($0).takeUnretainedValue() }
        ?? DesktopBrowserImport()
    guard !draft.sealed else { return 0 }
    do {
        try draft.additions.add(
            format: format, name: label, data: bytes.map { Data(bytes: $0, count: Int(count)) } ?? Data(),
            preferences: prefs.map { Data(bytes: $0, count: Int(prefsCount)) },
            containers: containers.map { Data(bytes: $0, count: Int(containersCount)) },
            gecko: gecko.map { Unmanaged<DesktopBookmarkImport>.fromOpaque($0).takeUnretainedValue().bookmarks })
    } catch WorkspaceMigrationError.oversizedFile {
        return -1
    } catch WorkspaceMigrationError.unreadableFile {
        return 2
    } catch { return 0 }
    if output.pointee == nil { output.pointee = Unmanaged.passRetained(draft).toOpaque() }
    return 1
}

public typealias DesktopBrowserSource =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?
    ) -> Void

@c(aven_core_browser_import_source)
public func desktopBrowserImportSource(
    _ handle: UnsafeMutableRawPointer?, _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBrowserSource?
) -> Int32 {
    guard let handle, let visit else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed else { return 0 }
    if let profile = draft.additions.historyDestination {
        profile.uuidString.withCString { visit(sink, $0, nil) }
    }
    for url in draft.additions.iconTargets.keys { url.withCString { visit(sink, nil, $0) } }
    return 1
}

@c(aven_core_browser_import_icon)
public func desktopBrowserImportIcon(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ png: UnsafePointer<UInt8>?, _ count: Int32
) -> Int32 {
    guard let handle, let address, let key = String(validatingCString: address), let png, (1...65_536).contains(count)
    else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed else { return 0 }
    return draft.additions.attachIcon(Data(bytes: png, count: Int(count)), to: key) ? 1 : 0
}

public typealias DesktopBrowserSpace =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, Int32, Int32, Int32, Int32, Int32,
        Int32
    ) -> Void

@c(aven_core_browser_import_apply)
public func desktopBrowserImportApply(
    _ workspace: UnsafeMutableRawPointer?, _ handle: UnsafeMutableRawPointer?, _ commit: Int32,
    _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBrowserSpace?
) -> Int32 {
    guard let workspace, let handle else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !owner.visiting, let workspace = owner.snapshot, !draft.additions.spaces.isEmpty else { return 0 }
    if commit == 1 {
        let batch = draft.additions
        guard draft.owner === owner else { return 0 }
        draft.owner = nil
        do {
            try owner.mutate { state in
                guard batch.canAppend(to: owner.protectedAccess.presentation(state)) else {
                    throw WorkspaceStatus.invalid
                }
                state.profiles += batch.profiles
                state.spaces += batch.spaces
            }
            draft.committed = owner
            draft.pendingHistory = batch.historyProfiles
            return 1
        } catch { return 0 }
    }
    guard commit == 0, let visit, !draft.sealed else { return 0 }
    draft.additions.prepareNames(in: workspace)
    let batch = draft.additions
    draft.sealed = true
    owner.visiting = true
    defer { owner.visiting = false }
    for space in batch.spaces {
        guard let profile = batch.profiles.first(where: { $0.id == space.profileID }) else { return 0 }
        let counts = BrowserSpaceCounts(space)
        space.name.withCString { title in
            profile.name.withCString { name in
                visit(
                    sink, title, name, Int32(counts.essentials), Int32(counts.pins), Int32(counts.tabs),
                    Int32(counts.folders), Int32(batch.profiles.count), Int32(batch.duplicates), Int32(batch.skipped))
            }
        }
    }
    draft.owner = owner
    return 1
}

// Only newly created profiles of this committed selection can accept the
// corresponding history. Each destination is admitted once, never on review.
@c(aven_core_browser_import_history)
public func desktopBrowserImportHistory(
    _ workspace: UnsafeMutableRawPointer?, _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?
) -> Int32 {
    guard let workspace, let handle, let profile, let id = UUID(uuidString: String(cString: profile)) else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard draft.committed === owner, !owner.visiting, owner.profileIsAccessible(id),
        draft.pendingHistory.remove(id) != nil
    else { return 0 }
    return 1
}

@c(aven_core_browser_import_close)
public func desktopBrowserImportClose(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopBrowserImport>.fromOpaque(handle).release() }
}
