import SwiftUI

struct BrowserPane<Header: View, Content: View>: View {
    var cornerRadius: CGFloat = BrowserShape.cornerRadius
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}
