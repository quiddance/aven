import AvenCore
import Foundation

private let appearances: [SpaceTheme.Appearance] = [.automatic, .light, .dark]

@c(aven_core_space_editor_name)
public func spaceEditorName(
    _ draft: UnsafePointer<CChar>?, _ saved: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let draft, let draft = String(validatingCString: draft),
        let saved, let saved = String(validatingCString: saved), !saved.isEmpty
    else { return nil }
    return copyString(SpaceEditorDraft(name: draft).nameForCommit(fallback: saved))
}

public typealias SpaceStyleVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32,
        Double, Double, Double, Double, Int32, Double, Double, Double, Double, Double
    ) -> Void

@c(aven_core_workspace_visit_space_style)
public func visitSpaceStyle(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?,
    _ visitor: SpaceStyleVisitor?
) {
    guard let handle, let visitor, let id, let rawID = String(validatingCString: id),
        let uuid = UUID(uuidString: rawID),
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot,
        let index = workspace.spaceIndex(uuid)
    else { return }
    let space = workspace.spaces[index]
    let theme = space.theme ?? SpaceTheme()
    let opacity = theme.opacity ?? workspace.backgroundOpacity ?? Workspace.defaultBackgroundOpacity
    let grain = theme.grain ?? workspace.preferences?.grain ?? 0
    let hues = theme.gradient?.hues ?? []
    space.name.withCString { name in
        space.symbol.withCString { symbol in
            (space.themeColor ?? "").withCString { tint in
                visitor(
                    context, name, symbol, tint, Int32(appearances.firstIndex(of: theme.appearance) ?? 0),
                    theme.opacity ?? -1, theme.grain ?? -1, opacity, grain, Int32(hues.count),
                    theme.gradient?.hue ?? 0, theme.gradient?.spread ?? 0, theme.gradient?.saturation ?? 0,
                    hues.count > 1 ? hues[1] : 0, hues.count > 2 ? hues[2] : 0)
            }
        }
    }
}

@c(aven_core_workspace_edit_space)
public func editSpaceStyle(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ symbol: UnsafePointer<CChar>?, _ tint: UnsafePointer<CChar>?, _ appearance: Int32,
    _ opacity: Double, _ grain: Double, _ gradientCount: Int32, _ hue: Double, _ spread: Double, _ saturation: Double,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var status = WorkspaceStatus.invalid.rawValue
    let color = tint.flatMap { String(validatingCString: $0) }
    guard let handle, let id, let rawID = String(validatingCString: id), let uuid = UUID(uuidString: rawID),
        let name, let name = String(validatingCString: name), let symbol,
        let symbol = String(validatingCString: symbol),
        tint == nil || color != nil,
        appearances.indices.contains(Int(appearance)), [0, 2, 3].contains(gradientCount),
        opacity == -1 || (0...1).contains(opacity), grain == -1 || (0...1).contains(grain),
        gradientCount == 0
            || ((color ?? "").isEmpty && (0..<1).contains(hue)
                && SpaceGradient.spreadRange.contains(spread) && (0...1).contains(saturation))
    else {
        outcome(.invalid, status: &status, error: error)
        return status
    }
    var theme = SpaceTheme()
    theme.appearance = appearances[Int(appearance)]
    theme.opacity = opacity == -1 ? nil : opacity
    theme.grain = grain == -1 ? nil : grain
    if gradientCount > 0 {
        var gradient = SpaceGradient(hue: hue, spread: spread, hasThirdColor: gradientCount == 3)
        gradient.moveColor(at: 0, saturation: saturation)
        theme.gradient = gradient
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    do {
        try owner.mutate { workspace in
            let nextTint = color.flatMap { $0.isEmpty ? nil : $0 }
            if let index = workspace.spaceIndex(uuid) {
                let current = workspace.spaces[index]
                if current.name == name, current.symbol == symbol, current.themeColor == nextTint,
                    (current.theme ?? SpaceTheme()) == theme
                {
                    return
                }
            }
            guard workspace.editSpace(uuid, name: name, symbol: symbol, themeColor: nextTint, theme: theme)
            else { throw WorkspaceStatus.invalid }
        }
        outcome(.ok, status: &status, error: error)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: &status, error: error)
    }
    return status
}
