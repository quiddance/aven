import AvenCore
import Foundation

struct ApplicationQuitStamp: Codable, Equatable {
    let window: String
    let revision: String
    let rows: String
    let context: String
}

struct ApplicationQuitStyle: Codable, Equatable {
    let id: UUID
    var name: String
    var symbol: String
    var tint: String
    var appearance: Int
    var opacity: Double
    var grain: Double?
    var gradientCount: Int
    var hue: Double
    var spread: Double
    var saturation: Double

    init(_ space: AvenSpace) {
        id = space.id
        name = space.name
        symbol = space.symbol
        tint = space.themeColor ?? ""
        let theme = space.theme ?? SpaceTheme()
        appearance = [SpaceTheme.Appearance.automatic, .light, .dark].firstIndex(of: theme.appearance) ?? 0
        opacity = theme.opacity ?? -1
        grain = theme.grain ?? -1
        gradientCount = theme.gradient?.hues.count ?? 0
        hue = theme.gradient?.hue ?? 0
        spread = theme.gradient?.spread ?? 0
        saturation = theme.gradient?.saturation ?? 0
    }

    func matchesSaved(_ saved: AvenSpace) -> Bool {
        var expected = ApplicationQuitStyle(saved)
        if grain == nil { expected.grain = nil }
        return self == expected
    }

    func apply(to workspace: inout Workspace, fallback: String) throws {
        let appearances: [SpaceTheme.Appearance] = [.automatic, .light, .dark]
        guard appearances.indices.contains(appearance), [0, 2, 3].contains(gradientCount),
            opacity == -1 || (0...1).contains(opacity), grain.map { $0 == -1 || (0...1).contains($0) } != false,
            name.utf8.count <= 4096, symbol.utf8.count <= 512,
            gradientCount == 0
                || (tint.isEmpty && (0..<1).contains(hue)
                    && SpaceGradient.spreadRange.contains(spread) && (0...1).contains(saturation))
        else { throw WorkspaceStatus.invalid }
        var theme = SpaceTheme()
        theme.appearance = appearances[appearance]
        theme.opacity = opacity == -1 ? nil : opacity
        if let grain {
            theme.grain = grain == -1 ? nil : grain
        } else {
            theme.grain = workspace.spaces.first(where: { $0.id == id })?.theme?.grain
        }
        if gradientCount > 0 {
            var gradient = SpaceGradient(hue: hue, spread: spread, hasThirdColor: gradientCount == 3)
            gradient.moveColor(at: 0, saturation: saturation)
            theme.gradient = gradient
        }
        let committedName = SpaceEditorDraft(name: name).nameForCommit(fallback: fallback)
        let color = tint.isEmpty ? nil : tint
        if let space = workspace.spaces.first(where: { $0.id == id }),
            space.name == committedName, space.symbol == symbol, space.themeColor == color,
            (space.theme ?? SpaceTheme()) == theme
        {
            return
        }
        guard workspace.editSpace(id, name: committedName, symbol: symbol, themeColor: color, theme: theme)
        else { throw WorkspaceStatus.invalid }
    }
}

struct ApplicationQuitBatch: Codable {
    struct Draft: Codable { let base: ApplicationQuitStyle; let value: ApplicationQuitStyle }
    struct Window: Codable { let id: UUID; let placement: WindowPlacement? }
    let stamps: [ApplicationQuitStamp]
    let drafts: [Draft]
    let askAgain: Bool?
    let saveLayout: Bool
    let windows: [Window]
    let retiredWindows: [UUID]
    let primaryFrame: WindowPlacement?
    let primaryHidden: Bool
}

private func encodeApplicationQuitStamp(_ stamp: ApplicationQuitStamp) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(stamp)
}

extension DesktopWorkspace {
    func applicationQuitStamp(in child: UUID? = nil) -> ApplicationQuitStamp? {
        guard !visiting, let rows = commandRevisions(in: child), rawCommandSnapshot(in: child) != nil else {
            return nil
        }
        return ApplicationQuitStamp(
            window: child?.uuidString ?? "", revision: String(revision), rows: String(rows.rows),
            context: String(rows.context))
    }
}

@c(aven_core_workspace_application_quit_stamp)
public func desktopApplicationQuitStamp(_ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?)
    -> UnsafeMutablePointer<CChar>?
{
    guard let handle else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.flatMap { owner.regularWindow(for: $0) }
    guard child == nil || window != nil, let stamp = owner.applicationQuitStamp(in: window?.id),
        let data = try? encodeApplicationQuitStamp(stamp)
    else { return nil }
    return copyString(String(decoding: data, as: UTF8.self))
}

@c(aven_core_private_window_application_quit_stamp)
public func desktopPrivateApplicationQuitStamp(
    _ handle: UnsafeMutableRawPointer?, _ generation: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle,
        let generation = generation.flatMap({ String(validatingCString: $0) }).flatMap(UUID.init(uuidString:))
    else { return nil }
    let owner = Unmanaged<DesktopPrivateWindow>.fromOpaque(handle).takeUnretainedValue()
    guard owner.generation == generation, let revision = owner.commandRevisions,
        let data = try? encodeApplicationQuitStamp(
            ApplicationQuitStamp(
                window: generation.uuidString, revision: String(revision.rows), rows: String(revision.rows),
                context: String(revision.context)))
    else { return nil }
    return copyString(String(decoding: data, as: UTF8.self))
}

@c(aven_core_workspace_commit_application_quit)
public func desktopCommitApplicationQuit(
    _ handle: UnsafeMutableRawPointer?, _ json: UnsafePointer<CChar>?,
    _ authorized: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    do {
        authorized?.pointee = nil
        guard let handle, let authorized, let json = json.flatMap({ String(validatingCString: $0) }),
            json.utf8.count <= 262144,
            let data = json.data(using: .utf8)
        else { throw WorkspaceStatus.invalid }
        let batch = try JSONDecoder().decode(ApplicationQuitBatch.self, from: data)
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try owner.commitApplicationQuit(batch)
        let stamps = try batch.stamps.map { stamp in
            guard let next = owner.applicationQuitStamp(in: stamp.window.isEmpty ? nil : UUID(uuidString: stamp.window))
            else { throw WorkspaceStatus.invalid }
            return next
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        authorized.pointee = copyString(String(decoding: try encoder.encode(stamps), as: UTF8.self))
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let status = failure as? WorkspaceStatus ?? .ioError
        outcome(status, status: nil, error: error)
        return status.rawValue
    }
}

@c(aven_core_private_preview_application_quit_stamp)
public func desktopPrivatePreviewApplicationQuitStamp(
    _ handle: UnsafeMutableRawPointer?, _ generation: UnsafePointer<CChar>?,
    _ id: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle,
        let generation = generation.flatMap({ String(validatingCString: $0) }).flatMap(UUID.init(uuidString:)),
        let id = id.flatMap({ String(validatingCString: $0) }).flatMap(UUID.init(uuidString:)),
        let page = page.flatMap({ String(validatingCString: $0) }).flatMap(UUID.init(uuidString:))
    else { return nil }
    let owner = Unmanaged<DesktopPrivateWindow>.fromOpaque(handle).takeUnretainedValue()
    guard owner.generation == generation, let stamp = owner.applicationQuitPreviewStamp(id: id, page: page)
    else { return nil }
    return copyString(stamp)
}
