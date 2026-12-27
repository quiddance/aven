import AvenCore
import Foundation

final class DesktopBookmarkImport {
    let bookmarks: BookmarkImport
    private weak var owner: DesktopWorkspace?
    private var reviewed: (space: AvenSpace, profileName: String)?
    private var finished = false

    init(_ bookmarks: BookmarkImport) {
        self.bookmarks = bookmarks
    }

    private static func available(_ space: AvenSpace, in owner: DesktopWorkspace) -> Bool {
        space.protection == nil && owner.spaceIsAccessible(space.id) && owner.profileIsAccessible(space.profileID)
    }

    static func destinations(in owner: DesktopWorkspace) -> [(AvenSpace, AvenProfile)] {
        guard !owner.visiting, let workspace = owner.snapshot else { return [] }
        return workspace.spaces.compactMap { space in
            guard available(space, in: owner),
                let profile = workspace.profiles.first(where: { $0.id == space.profileID })
            else { return nil }
            return (space, profile)
        }
    }

    func review(in workspace: DesktopWorkspace, space id: UUID, profile: UUID) throws -> BookmarkImport.Summary {
        reviewed = nil
        guard !finished, let (space, destination) = Self.destinations(in: workspace).first(where: { $0.0.id == id }),
            space.profileID == profile
        else { throw WorkspaceStatus.invalid }
        owner = workspace
        reviewed = (space, destination.name)
        return bookmarks.preview(in: space)
    }

    func save(in workspace: DesktopWorkspace, space id: UUID, profile: UUID) throws -> BookmarkImport.Summary {
        guard !finished, owner === workspace, !workspace.visiting, let (expected, profileName) = reviewed,
            expected.id == id, expected.profileID == profile, Self.available(expected, in: workspace)
        else { throw WorkspaceStatus.invalid }
        reviewed = nil
        let summary = try workspace.mutate { state in
            guard let index = state.spaceIndex(id), state.canUseProfile(profile, inSpace: id),
                state.profiles.contains(where: { $0.id == profile && $0.name == profileName })
            else {
                throw WorkspaceStatus.invalid
            }
            let space = state.spaces[index]
            guard space.name == expected.name, space.profileID == profile, space.protection == nil,
                space.folders == expected.folders, space.tabs.filter(\.pinned) == expected.tabs.filter(\.pinned)
            else { throw WorkspaceStatus.invalid }
            return bookmarks.addPins(to: &state.spaces[index])
        }
        finished = true
        return summary
    }
}

public typealias DesktopBookmarkDestination =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>
    ) -> Void

@c(aven_core_bookmark_targets)
public func desktopBookmarkTargets(
    _ handle: UnsafeMutableRawPointer?, _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBookmarkDestination?
) -> Int32 {
    guard let handle, let visit else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let targets = DesktopBookmarkImport.destinations(in: owner)
    guard !owner.visiting else { return 0 }
    owner.visiting = true
    defer { owner.visiting = false }
    for (space, profile) in targets {
        space.id.uuidString.withCString { id in
            profile.id.uuidString.withCString { profileID in
                space.name.withCString { name in
                    profile.name.withCString { visit(sink, id, profileID, name, $0) }
                }
            }
        }
    }
    return 1
}

// Parsing has no workspace handle and may run on a worker. After handoff,
// only the owning Settings sequence may review or commit the retained data.
@c(aven_core_bookmark_parse)
public func parseDesktopBookmarks(
    _ format: Int32, _ bytes: UnsafePointer<UInt8>?, _ count: Int32
) -> UnsafeMutableRawPointer? {
    guard let bytes, count > 0, count <= BookmarkImport.maximumFileSize,
        let source = DesktopBookmarkFile(rawValue: format),
        let bookmarks = try? source.read(Data(bytes: bytes, count: Int(count)))
    else { return nil }
    return Unmanaged.passRetained(DesktopBookmarkImport(bookmarks)).toOpaque()
}

@c(aven_core_bookmark_close)
public func closeDesktopBookmarks(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopBookmarkImport>.fromOpaque(handle).release() }
}

public typealias DesktopBookmarkSummary = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32, Int32, Int32) -> Void

@c(aven_core_bookmark_apply)
public func applyDesktopBookmarks(
    _ workspace: UnsafeMutableRawPointer?, _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ commit: Int32, _ sink: UnsafeMutableRawPointer?,
    _ visit: DesktopBookmarkSummary?
) -> Int32 {
    guard let workspace, let handle, let space, let profile, let visit, commit == 0 || commit == 1,
        let target = UUID(uuidString: String(cString: space)),
        let profileID = UUID(uuidString: String(cString: profile))
    else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    let draft = Unmanaged<DesktopBookmarkImport>.fromOpaque(handle).takeUnretainedValue()
    do {
        let result =
            try commit == 1
            ? draft.save(in: owner, space: target, profile: profileID)
            : draft.review(in: owner, space: target, profile: profileID)
        visit(sink, Int32(result.pins), Int32(result.folders), Int32(result.duplicates), Int32(result.skipped))
        return 1
    } catch {
        return 0
    }
}

// Each count is independent. A missing sibling never invalidates a readable tree.
// Only the resulting bookmark plan crosses into the destination-specific review.
@c(aven_core_chrome_bookmarks)
public func parseDesktopChromeBookmarks(
    _ local: UnsafePointer<UInt8>?, _ localCount: Int32,
    _ account: UnsafePointer<UInt8>?, _ accountCount: Int32,
    _ readable: UnsafeMutablePointer<Int32>?
) -> UnsafeMutableRawPointer? {
    guard let readable else { return nil }
    let result = ChromeBookmarks { store in
        let (bytes, count) = store == .local ? (local, localCount) : (account, accountCount)
        if count == 0 && bytes == nil { return nil }
        guard let bytes, count > 0, count <= BookmarkImport.maximumFileSize else {
            throw WorkspaceMigrationError.unreadableFile
        }
        return Data(bytes: bytes, count: Int(count))
    }
    readable.pointee = (result.included.contains(.local) ? 1 : 0) | (result.included.contains(.account) ? 2 : 0)
    guard let bookmarks = result.bookmarks else { return nil }
    return Unmanaged.passRetained(DesktopBookmarkImport(bookmarks)).toOpaque()
}
