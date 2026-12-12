import AvenCore

private enum DesktopFindAction: Int32 {
    case stop, initialForward, initialBackward, nextForward, nextBackward
}

@c(aven_core_find_action)
public func resolveFindAction(_ query: UnsafePointer<CChar>?, _ forward: Int32, _ next: Int32) -> Int32 {
    guard let query, let text = String(validatingCString: query) else { return DesktopFindAction.stop.rawValue }
    let result: DesktopFindAction =
        switch FindAction(query: text, forward: forward != 0, next: next != 0) {
        case .stop: .stop
        case .search(_, true, false): .initialForward
        case .search(_, false, false): .initialBackward
        case .search(_, true, true): .nextForward
        case .search(_, false, true): .nextBackward
        }
    return result.rawValue
}
