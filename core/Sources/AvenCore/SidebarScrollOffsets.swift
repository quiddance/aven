/// One instance per browser window, accessed on its UI thread. Keep positions
/// in logical units without publishing changes to rows or the saved workspace.
public final class SidebarScrollOffsets<Space: Hashable> {
    private var offsets: [Space: Double] = [:]

    public init() {}

    public subscript(space: Space) -> Double {
        get { offsets[space] ?? 0 }
        set {
            guard newValue.isFinite else { return }
            offsets[space] = newValue > 0 ? newValue : nil
        }
    }

    /// A preview or cancelled reveal must not replace the saved position.
    public func restoredOffset(for space: Space, maximum: Double) -> Double {
        guard maximum.isFinite, maximum > 0 else { return 0 }
        return min(self[space], maximum)
    }
}
