import AvenCore

// Owned by one native download index. Calls and destruction are serialized
// on its owner sequence. Zero is reserved for unavailable or invalid calls.
private final class DesktopDownloadDrag {
    var gate = DownloadDragGate()
}

@c(aven_core_download_drag_create)
public func desktopDownloadDragCreate() -> UnsafeMutableRawPointer {
    Unmanaged.passRetained(DesktopDownloadDrag()).toOpaque()
}

@c(aven_core_download_drag_destroy)
public func desktopDownloadDragDestroy(_ pointer: UnsafeMutableRawPointer?) {
    guard let pointer else { return }
    Unmanaged<DesktopDownloadDrag>.fromOpaque(pointer).release()
}

@c(aven_core_download_drag)
public func desktopDownloadDrag(
    _ pointer: UnsafeMutableRawPointer?, _ action: Int32, _ key: UnsafePointer<CChar>?, _ version: UInt64
) -> UInt64 {
    guard let pointer else { return 0 }
    let index = Unmanaged<DesktopDownloadDrag>.fromOpaque(pointer).takeUnretainedValue()
    if action == 0 { return index.gate.revision + 1 }
    guard let key, let id = String(validatingCString: key), !id.isEmpty else { return 0 }
    switch action {
    case 1: index.gate.begin(id)
    case 2, 3: index.gate.finish(id, succeeded: action == 2)
    case 4: return version > 0 && index.gate.current(id, at: version - 1) ? 1 : 0
    default: return 0
    }
    return index.gate.revision + 1
}
