import AppKit
import AvenKit
import OSLog
import SwiftUI

@MainActor
final class BrowserUpdates: ObservableObject {
    typealias Ready = UpdateOffer<PreparedBrowserUpdate, BrowserReleaseNotes>

    private static let preferenceKey = BrowserUpdatePolling.preferenceKey
    private let updater: BrowserUpdater?
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "dev.aven.browser", category: "Updates")
    private var polling: Task<Void, Never>?
    private var poll = BrowserUpdatePolling()
    @Published private var interaction = UpdateInteraction<PreparedBrowserUpdate, BrowserReleaseNotes>()
    var ready: Ready? { interaction.ready }
    var restarting: Bool { interaction.restarting }
    var hasUncommittedRelease: Bool { interaction.hasUncommittedRelease }
    @Published var automatic: Bool {
        didSet {
            guard automatic != oldValue else { return }
            defaults.set(automatic, forKey: Self.preferenceKey)
            schedule()
        }
    }

    init(distribution: Bool, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        automatic = defaults.object(forKey: Self.preferenceKey) as? Bool ?? true
        updater = distribution ? BrowserUpdater() : nil
    }

    func start() -> BrowserReleaseNotes? {
        guard poll.start() else { return nil }
        schedule()
        return updater?.takeInstalledRelease()
    }

    func stop() {
        polling?.cancel()
        polling = nil
        interaction.ready = nil
    }

    func preview() { interaction.ready = .preview(.fixture) }

    func consumePreview() -> BrowserReleaseNotes? { interaction.consumePreview() }

    func beginRestart(checkingQuit: Bool, onboarding: Bool) -> Bool {
        switch interaction.beginRestart(checkingQuit: checkingQuit, onboarding: onboarding, available: \.isAvailable) {
        case .ignore: return false
        case .refreshOffer:
            schedule()
            return false
        case .terminate: return true
        }
    }

    func endRestart() { interaction.endRestart() }

    func recordReleaseForShutdown() throws {
        guard let updater, case .staged(let update) = ready else { return }
        try updater.recordReleaseForShutdown(update)
        interaction.releaseRecorded()
    }

    func discardRecordedRelease() { updater?.discardRecordedRelease() }

    func commitForShutdown() {
        guard interaction.consumeShutdownCommit(), let updater, case .staged(let update) = ready else { return }
        do {
            try update.commitForShutdown()
        } catch {
            updater.discardRecordedRelease()
            try? updater.recordShutdownFailure(error.localizedDescription)
            logger.error("Could not hand off the Aven update: \(error.localizedDescription)")
        }
    }

    func takeFailure() -> String? { updater?.takePreviousFailure() }

    private func schedule() {
        polling?.cancel()
        polling = nil
        guard poll.shouldPoll(automatic: automatic, helperAvailable: updater != nil) else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.stageAvailableUpdate()
                try? await Task.sleep(for: BrowserUpdatePolling.interval)
            }
        }
    }

    private func stageAvailableUpdate() async {
        guard let updater, !restarting else { return }
        if case .staged(let update) = ready, update.isAvailable { return }
        interaction.ready = nil
        do {
            guard let offer = try await updater.check() else { return }
            try Task.checkCancellation()
            let staged = try await updater.prepare(offer)
            try Task.checkCancellation()
            interaction.ready = .staged(staged)
        } catch {
            if !Task.isCancelled { logger.error("Could not stage Aven update: \(error.localizedDescription)") }
        }
    }
}

struct SidebarUpdateBadge: View {
    @ObservedObject var updates: BrowserUpdates
    let restart: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var hoverExpanded = false
    @State private var opened = false
    @State private var actionsHeight: CGFloat = 0
    private var expanded: Bool { hoverExpanded || opened }

    var body: some View {
        if updates.ready != nil {
            let shape = RoundedRectangle(cornerRadius: expanded ? 11 : 14)
            VStack(spacing: 0) {
                Button {
                    opened = !opened
                } label: {
                    Label("Aven Update Ready", systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(AvenButtonStyle(layout: .row, radius: 10))
                .accessibilityHint("Shows restart options")
                actions
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { actionsHeight = $0 }
                    .offset(y: expanded || reduceMotion ? 0 : 6)
                    .opacity(expanded ? 1 : 0)
                    .animation(
                        .easeOut(duration: expanded ? 0.18 : 0.10)
                            .delay(expanded && !reduceMotion ? 0.05 : 0),
                        value: expanded
                    )
                    .frame(height: expanded ? actionsHeight : 0, alignment: .top)
                    .clipped()
                    .contentShape(Rectangle())
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
            }
            .background(.primary.opacity(0.075), in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false) }
            .contentShape(shape)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: expanded)
            .task(id: hovering) {
                guard hovering || expanded else { return }
                if !opened || !hovering {
                    try? await Task.sleep(for: .milliseconds(hovering ? 240 : 90))
                    guard !Task.isCancelled else { return }
                }
                hoverExpanded = hovering
                if !hovering { opened = false }
            }
            .onDisappear {
                opened = false
                hovering = false
                hoverExpanded = false
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 0) {
            Divider()
            Toggle("Automatic Updates", isOn: $updates.automatic)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .padding(.vertical, 9)
            Button(action: restart) {
                Label("Restart to Update", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(RestartUpdateButtonStyle())
            .disabled(updates.restarting)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
    }
}

enum UpdatePalette {
    static let cobalt = Color(red: 0.14, green: 0.27, blue: 0.83)
    static let violet = Color(red: 0.39, green: 0.16, blue: 0.83)
    static let gradient = LinearGradient(
        colors: [cobalt, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct RestartUpdateButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        configuration.label
            .foregroundStyle(.white)
            .background {
                shape.fill(UpdatePalette.gradient)
                    .overlay {
                        shape.fill(
                            LinearGradient(
                                colors: [.white.opacity(hovered ? 0.17 : 0.09), .clear],
                                startPoint: .top, endPoint: .bottom))
                    }
                    .shadow(color: UpdatePalette.violet.opacity(hovered ? 0.45 : 0.27), radius: 5, y: 2)
            }
            .overlay { shape.strokeBorder(.white.opacity(0.23)).allowsHitTesting(false) }
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.88 : 1) : 0.52)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .onHover { hovered = enabled && $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
