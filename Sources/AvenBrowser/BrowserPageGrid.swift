import AvenCore
import SwiftUI

package struct BrowserPageGrid<Pane: View>: View {
    let order: [UUID]
    let layout: SplitLayout?
    let bounds: CGRect
    let animation: Animation?
    let pane: (UUID, CGFloat) -> Pane

    package init(
        order: [UUID], layout: SplitLayout?, bounds: CGRect, animation: Animation? = nil,
        @ViewBuilder pane: @escaping (UUID, CGFloat) -> Pane
    ) {
        self.order = order
        self.layout = layout
        self.bounds = bounds
        self.animation = animation
        self.pane = pane
    }

    package var body: some View {
        let frames = layout?.frames(in: bounds) ?? [bounds]
        ForEach(Array(zip(order, frames)), id: \.0) { id, slot in
            pane(id, slot.width)
                .frame(width: slot.width, height: slot.height)
                .position(x: slot.midX, y: slot.midY)
                .animation(animation, value: order)
                .animation(animation, value: layout)
        }
    }
}
