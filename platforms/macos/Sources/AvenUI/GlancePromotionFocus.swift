import Foundation

@MainActor
enum GlancePromotionFocus {
    // A workspace manager can park a window with only a sliver on screen.
    static func isOnScreen(_ frame: CGRect, screens: [CGRect]) -> Bool {
        screens.contains {
            let visible = $0.intersection(frame)
            return visible.width >= 100 && visible.height >= 40
        }
    }

    // Destroying the key window first makes explicit promotion look like
    // AppKit choosing a fallback after an ordinary close. Keep the source
    // alive until the manager has revealed the destination. Never retry focus.
    @discardableResult
    static func transfer(
        show: () -> Void, ready: @escaping @MainActor () -> Bool, close: @escaping @MainActor () -> Void,
        timeout: Duration = .seconds(1)
    ) -> Task<Void, Never>? {
        show()
        guard !ready() else {
            close()
            return nil
        }
        return Task {
            let deadline = ContinuousClock.now + timeout
            while !ready() && ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { break }
            }
            close()
        }
    }
}
