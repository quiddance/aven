import AvenCore
import Foundation

@c(aven_core_private_window_visit_splits)
public func visitDesktopPrivateSplits(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopSplitVisitor?
) {
    guard let handle, let generation, let visitor,
        let expected = String(validatingCString: generation).flatMap(UUID.init(uuidString:))
    else { return }
    let window = DesktopPrivateWindow.fromHandle(handle)
    guard window.generation == expected else { return }
    window.visitSplits(visitor, context: context)
}

@c(aven_core_private_window_split)
public func applyDesktopPrivateSplit(
    _ handle: OpaquePointer?, _ generation: UnsafePointer<CChar>?, _ phase: Int32, _ operation: Int32,
    _ selected: UnsafePointer<CChar>?, _ target: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?,
    _ order: UnsafePointer<UnsafePointer<CChar>?>?, _ count: Int,
    _ revision: UnsafeMutablePointer<UInt64>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let generation,
            let expected = String(validatingCString: generation).flatMap(UUID.init(uuidString:)),
            let target, let id = String(validatingCString: target).flatMap(UUID.init(uuidString:)),
            let selection = selected.map({ String(validatingCString: $0) }) ?? "",
            selection.isEmpty || UUID(uuidString: selection) != nil,
            let value = value.map({ String(validatingCString: $0) }) ?? "", let revision,
            (0...4).contains(count), count == 0 || order != nil
        else { throw WorkspaceStatus.invalid }
        let window = DesktopPrivateWindow.fromHandle(handle)
        guard window.generation == expected else { throw WorkspaceStatus.invalid }
        let members = try (0..<count).map { index -> UUID in
            guard let text = order?[index],
                let id = String(validatingCString: text).flatMap(UUID.init(uuidString:))
            else { throw WorkspaceStatus.invalid }
            return id
        }
        let result = try window.split(
            phase: phase, operation: operation, selected: UUID(uuidString: selection), target: id,
            value: value, order: members, expectedRevision: &revision.pointee)
        outcome(.ok, status: status, error: error)
        return result.map { copyString($0.uuidString) }
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}
