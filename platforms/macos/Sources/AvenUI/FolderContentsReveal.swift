import AvenKit
import SwiftUI

enum FolderDisclosureMotion {
    static let curve = UnitCurve.bezier(startControlPoint: .init(x: 0.22, y: 1), endControlPoint: .init(x: 0.36, y: 1))

    static func animation(from before: [UUID: Bool], to after: [UUID: Bool], reduceMotion: Bool) -> Animation? {
        guard !reduceMotion, before.keys == after.keys, before != after else { return nil }
        // Revealing a nested pin can open several ancestors in the same transaction.
        let opening = after.contains { id, collapsed in !collapsed && before[id] == true }
        return .timingCurve(curve, duration: opening ? 0.22 : 0.18)
    }
}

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

// Keep the footprint of every pin stable without asking a nested lazy
// stack to measure, recycle and estimate rows on every scroll boundary.
private struct FolderPinSlot<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    @State private var prepared = false

    var body: some View {
        GeometryReader { row in
            if prepared || voiceOver || visible(row) {
                content.frame(width: row.size.width).onAppear { prepared = true }
            }
        }
        .frame(height: SidebarPinTarget.height)
    }

    private func visible(_ row: GeometryProxy) -> Bool {
        guard let viewport = row.bounds(of: .scrollView(axis: .vertical)) else { return true }
        let margin = 3 * SidebarPinTarget.pitch
        return viewport.minY <= row.size.height + margin && viewport.maxY >= -margin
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
                Group {
                    // Bound retention across all open/closed runs in the folder.
                    // FolderSlot releases the rows when the folder leaves its margin.
                    if tabs.count <= 32 {
                        VStack(spacing: 3) {
                            ForEach(run.tabs) { tab in
                                FolderPinSlot { content(tab) }
                            }
                        }
                    } else {
                        LazyVStack(spacing: 3) {
                            ForEach(run.tabs) { tab in content(tab) }
                        }
                    }
                }
                .padding(.top, 3)
                .modifier(
                    FolderContentsReveal(
                        progress: !collapsed || run.staysVisible ? 1 : 0, height: CGFloat(run.tabs.count) * 40))
            }
        }
    }
}