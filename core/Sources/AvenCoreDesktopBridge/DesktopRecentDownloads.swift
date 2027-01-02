import Foundation

/// Inactive Recent Downloads presentation. One per footer, on the owning loop.
/// Use an independent instance of the row owner so the Library cannot consume
/// popup requests. Supply only admitted records for the selected regular profile.
final class DesktopRecentDownloads {
    typealias Rows = DesktopDownloadRows
    typealias Hover = DesktopDownloadHover

    struct Delivery {
        let hover: Hover.Snapshot
        /// Nil keeps the current view. Empty bytes clear and revoke a lifetime.
        let update: Rows.Update?
    }

    private let rows: Rows
    private var hover = Hover()
    private var visible: Bool { hover.snapshot.isPresented }
    private var retired = false

    init(host: Rows.Host, window: UUID, read: @escaping () -> Rows.Selection?) {
        rows = Rows(host: host, window: window, recent: true) {
            // Mac supplies the bounded DownloadIndex.recent result in display order.
            // Validate the same contract during refresh and action revalidation.
            guard let current = read(), host != .mac || current.items.count <= 5 else { return nil }
            return current
        }
    }

    /// Cancel pending timers and discard the view when retiring.
    func retire() {
        retired = true
        hover.send(.reset)
        rows.retire()
    }

    /// A nil delivery means the host must discard the presentation.
    func send(_ event: Hover.Event, reduceMotion: Bool = false, dragActive: Bool = false) -> Delivery? {
        guard !retired else { return nil }
        let previous = visible
        let state = hover.send(event, reduceMotion: reduceMotion, dragActive: dragActive)
        guard state.isPresented != previous else { return Delivery(hover: state, update: nil) }
        return publish(state)
    }

    /// Refresh on transfer or permission changes, never on pointer crossing alone.
    func refresh() -> Delivery? {
        guard visible, !retired else { return nil }
        return publish(hover.snapshot)
    }

    private func publish(_ state: Hover.Snapshot) -> Delivery? {
        guard let update = rows.refresh(presenting: visible), !retired else {
            retire()
            return nil
        }
        if state.isPresented && update.bytes.isEmpty {
            return Delivery(hover: hover.send(.reset), update: update)
        }
        return Delivery(hover: state, update: update)
    }

    func resolve(_ data: Data, from stamp: Rows.Stamp) -> Rows.Target? {
        guard visible, !retired else { return nil }
        return rows.resolve(data, from: stamp)
    }
}
