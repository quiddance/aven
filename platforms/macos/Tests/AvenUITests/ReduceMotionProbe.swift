import SwiftUI

struct ReduceMotionProbe: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    let report: (Bool) -> Void

    var body: some View {
        Color.clear.onChange(of: reducedMotion, initial: true) { _, value in report(value) }
    }
}
