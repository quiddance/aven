import AvenKit
import SwiftUI

struct FolderContentsReveal: ViewModifier, Animatable {
    var progress: CGFloat
    let height: CGFloat
    @Environment(\.sidebarDropEnabled) private var dropEnabled

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            if progress > 0 {
                content
                    .frame(width: geometry.size.width, height: height, alignment: .bottom)
                    .offset(y: height * (progress - 1))
            }
        }
        .frame(height: height * progress)
        .clipped()
        .contentShape(Rectangle())
        .allowsHitTesting(progress >= 1)
        .disabled(progress < 1)
        .accessibilityHidden(progress < 1)
        .environment(\.sidebarDropEnabled, dropEnabled && progress >= 1)
    }
}

// Keep open pins mounted while the closed runs slide beneath the preceding row.
struct FolderPinStack<Content: View>: View {
    let tabs: [AvenTab]
    let openTabIDs: Set<UUID>
    let collapsed: Bool
    @ViewBuilder var content: (AvenTab) -> Content

    private struct Run: Identifiable {
        let id: UUID
        let staysVisible: Bool
        var tabs: [AvenTab]
    }

    private var runs: [Run] {
        var result = [Run]()
        for tab in tabs {
            let visible = openTabIDs.contains(tab.id)
            if let last = result.last, last.staysVisible == visible {
                result[result.count - 1].tabs.append(tab)
            } else {
                result.append(Run(id: tab.id, staysVisible: visible, tabs: [tab]))
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(runs) { run in
                LazyVStack(spacing: 3) {
                    ForEach(run.tabs) { tab in content(tab).id(TabStackItem.tab(tab.id)) }
                }
                .padding(.top, 3)
                .modifier(
                    FolderContentsReveal(
                        progress: !collapsed || run.staysVisible ? 1 : 0, height: CGFloat(run.tabs.count) * 40))
            }
        }
    }
}