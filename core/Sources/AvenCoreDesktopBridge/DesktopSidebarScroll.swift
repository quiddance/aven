import AvenCore

private typealias WindowOffsets = SidebarScrollOffsets<String>

@c(aven_core_sidebar_scroll_create)
public func desktopSidebarScrollCreate() -> UnsafeMutableRawPointer {
    Unmanaged.passRetained(WindowOffsets()).toOpaque()
}

@c(aven_core_sidebar_scroll_destroy)
public func desktopSidebarScrollDestroy(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<WindowOffsets>.fromOpaque(handle).release() }
}

@c(aven_core_sidebar_scroll_save)
public func desktopSidebarScrollSave(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ offset: Double
) {
    guard let handle, let space, let id = String(validatingCString: space), !id.isEmpty else { return }
    Unmanaged<WindowOffsets>.fromOpaque(handle).takeUnretainedValue()[id] = offset
}

@c(aven_core_sidebar_scroll_restore)
public func desktopSidebarScrollRestore(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ maximum: Double
) -> Double {
    guard let handle, let space, let id = String(validatingCString: space), !id.isEmpty else { return 0 }
    return Unmanaged<WindowOffsets>.fromOpaque(handle).takeUnretainedValue().restoredOffset(for: id, maximum: maximum)
}
