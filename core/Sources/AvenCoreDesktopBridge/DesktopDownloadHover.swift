/// Inactive Recent Downloads owner. Keep one per mounted footer. Deliver each
/// timer once to that owner, replacing the scheduled callback only on token change.
public struct DesktopDownloadHover {
    public enum Event {
        case button(Bool)
        case popup(Bool)
        case timer(UInt64)
        /// Explicit close, e.g. Escape from a focused Windows row.
        case dismiss
        /// Immediate teardown, including opening Library or losing the sidebar.
        case reset
    }

    public struct Timer: Equatable {
        public let token: UInt64
        public let delayMilliseconds: Int
    }

    public struct Snapshot: Equatable {
        public let isPresented: Bool
        public let pending: Timer?
        /// Applies only to the visibility change produced by this event.
        public let animationMilliseconds: Int
    }

    private var overButton = false
    private var overPopup = false
    private var presented = false
    private var generation: UInt64 = 0
    private var pending: Timer?

    public init() {}

    /// Windows supplies the native download drag status at expiry. Other hosts
    /// leave it false. Reduced motion changes the animation, never the dwell.
    @discardableResult
    public mutating func send(_ event: Event, reduceMotion: Bool = false, dragActive: Bool = false) -> Snapshot {
        let wasPresented = presented
        var animate = !reduceMotion
        switch event {
        case .button(let inside):
            overButton = inside
        case .popup(let inside):
            // Retiring content cannot keep a subsequent presentation open.
            overPopup = presented && inside
        case .timer(let token):
            if pending?.token == token {
                pending = nil
                // During a Windows drag, rearm the full dismissal delay.
                if !presented || !dragActive { presented.toggle() }
            }
        case .dismiss, .reset:
            overButton = false
            overPopup = false
            presented = false
            if case .reset = event { animate = false }
        }

        if presented == (overButton || overPopup) {
            pending = nil
        } else if pending == nil {
            generation += 1
            pending = Timer(token: generation, delayMilliseconds: presented ? 180 : 240)
        }
        return Snapshot(
            isPresented: presented, pending: pending,
            animationMilliseconds: animate && presented != wasPresented ? 180 : 0)
    }
}
