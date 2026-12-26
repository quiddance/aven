import AvenCore
import Foundation

private let appearances: [SpaceTheme.Appearance] = [.automatic, .light, .dark]

public typealias SpaceProfileChangeVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>
    ) -> Void

@c(aven_core_workspace_change_space_profile)
public func changeWorkspaceSpaceProfile(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ operation: Int32,
    _ space: UnsafePointer<CChar>?, _ sourceProfile: UnsafePointer<CChar>?, _ targetProfile: UnsafePointer<CChar>?,
    _ name: UnsafePointer<CChar>?, _ icon: UnsafePointer<CChar>?, _ ticket: UnsafeMutablePointer<UInt64>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: SpaceProfileChangeVisitor?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    changeDesktopSpaceProfile(
        handle, source, operation, space, sourceProfile, targetProfile, name, icon, ticket, context, visitor, error,
        manager: false)
}

@c(aven_core_workspace_change_space_profile_in_manager)
public func changeWorkspaceSpaceProfileInManager(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ operation: Int32,
    _ space: UnsafePointer<CChar>?, _ sourceProfile: UnsafePointer<CChar>?, _ targetProfile: UnsafePointer<CChar>?,
    _ name: UnsafePointer<CChar>?, _ icon: UnsafePointer<CChar>?, _ ticket: UnsafeMutablePointer<UInt64>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: SpaceProfileChangeVisitor?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    changeDesktopSpaceProfile(
        handle, source, operation, space, sourceProfile, targetProfile, name, icon, ticket, context, visitor, error,
        manager: true)
}

private func changeDesktopSpaceProfile(
    _ handle: UnsafeMutableRawPointer?, _ source: OpaquePointer?, _ operation: Int32,
    _ space: UnsafePointer<CChar>?, _ sourceProfile: UnsafePointer<CChar>?, _ targetProfile: UnsafePointer<CChar>?,
    _ name: UnsafePointer<CChar>?, _ icon: UnsafePointer<CChar>?, _ ticket: UnsafeMutablePointer<UInt64>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: SpaceProfileChangeVisitor?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, manager: Bool
) -> Int32 {
    do {
        guard let handle, let ticket, let space = space.flatMap(String.init(validatingCString:)),
            let spaceID = UUID(uuidString: space),
            let sourceProfile = sourceProfile.flatMap(String.init(validatingCString:)),
            let sourceID = UUID(uuidString: sourceProfile),
            let rawTarget = targetProfile.map({ String(validatingCString: $0) }) ?? "",
            let name = name.map({ String(validatingCString: $0) }) ?? "",
            let icon = icon.map({ String(validatingCString: $0) }) ?? "",
            rawTarget.isEmpty || UUID(uuidString: rawTarget) != nil,
            operation == 2 || visitor != nil
        else { throw WorkspaceStatus.invalid }
        let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let child = source.flatMap { workspace.regularWindow(for: $0) }
        guard source == nil || child != nil else { throw WorkspaceStatus.invalid }
        try workspace.changeSpaceProfile(
            operation: operation == 3 ? 0 : operation, from: child, space: spaceID, sourceProfile: sourceID,
            targetProfile: UUID(uuidString: rawTarget), name: name, icon: icon.isEmpty ? nil : icon,
            ticket: &ticket.pointee, manager: manager, supportsDetach: operation == 3
        ) { profile, replacements in
            profile.uuidString.withCString { profile in
                "".withCString { empty in visitor?(context, empty, empty, empty, profile) }
                for (previous, next, address) in replacements {
                    previous.uuidString.withCString { previous in
                        (next?.uuidString ?? "").withCString { next in
                            address.absoluteString.withCString { visitor?(context, previous, next, $0, profile) }
                        }
                    }
                }
            }
        }
        outcome(.ok, status: nil, error: error)
        return WorkspaceStatus.ok.rawValue
    } catch let failure {
        let result = failure as? WorkspaceStatus ?? .ioError
        outcome(result, status: nil, error: error)
        return result.rawValue
    }
}

@c(aven_core_space_editor_name)
public func spaceEditorName(
    _ draft: UnsafePointer<CChar>?, _ saved: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let draft, let draft = String(validatingCString: draft),
        let saved, let saved = String(validatingCString: saved), !saved.isEmpty
    else { return nil }
    return copyString(SpaceEditorDraft(name: draft).nameForCommit(fallback: saved))
}

// A solid uses the primary handle alone. Keep its spread so restoring a gradient
// uses the same spacing as the last preview, without mutating the workspace.
@c(aven_core_space_gradient_resolve)
public func resolveSpaceGradient(
    _ count: Int32, _ hue: Double, _ spread: Double, _ saturation: Double, _ handle: Int32,
    _ requestedHue: Double, _ requestedSaturation: Double,
    _ primary: UnsafeMutablePointer<Double>?, _ second: UnsafeMutablePointer<Double>?,
    _ third: UnsafeMutablePointer<Double>?, _ resolvedSpread: UnsafeMutablePointer<Double>?,
    _ resolvedSaturation: UnsafeMutablePointer<Double>?
) -> Int32 {
    guard (1...3).contains(count), (-1..<count).contains(handle),
        hue.isFinite, spread.isFinite, saturation.isFinite, requestedHue.isFinite, requestedSaturation.isFinite,
        let primary, let second, let third, let resolvedSpread, let resolvedSaturation
    else { return 0 }
    var gradient = SpaceGradient(hue: hue, spread: spread).settingColorCount(Int(count))
    gradient.moveColor(at: 0, saturation: saturation)
    if handle >= 0, !gradient.moveColor(at: Int(handle), to: requestedHue, saturation: requestedSaturation) {
        return 0
    }
    let hues = gradient.hues
    primary.pointee = gradient.hue
    second.pointee = count > 1 ? hues[1] : 0
    third.pointee = count > 2 ? hues[2] : 0
    resolvedSpread.pointee = gradient.spread
    resolvedSaturation.pointee = gradient.saturation
    return 1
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
