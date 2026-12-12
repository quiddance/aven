import AppKit
import AvenCore
import SwiftUI

struct ManagedServicesSettings: View {
    @State private var snapshot: ManagedSnapshot?
    @State private var task: Task<Void, Never>?
    @State private var warning: Warning?
    @State private var message: String?
    private enum Warning: String, Identifiable {
        case start = "Save a recovery kit and connect?"
        case recover = "Revoke all previous devices?"
        case rotate = "Replace your recovery kit?"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .start:
                "Aven will create a private identity for subscriptions. Sync stays off. Keep the kit offline. Anyone with it can restore your identity. If you lose every device and the kit, support cannot restore access."
            case .recover:
                "Restoring from a kit disconnects your other devices. Their downloaded data remains. Replace the kit after recovery."
            case .rotate:
                "Save the replacement separately. Keep both files until you verify the new generation. The previous kit then stops working."
            }
        }
    }

    var body: some View {
        if managedProvider.availability != .excluded {
            SettingsGroup("Your Aven") {
                if let snapshot, let device = snapshot.device {
                    Text("This device · \(String(device.prefix(10))) · Recovery kit \(snapshot.generation ?? 0)")
                    Text("Permissions · \(permissions(snapshot.rights))")
                    if let capability = snapshot.service {
                        Text(
                            snapshot.status == .entitled
                                ? "\(capability) · Active" : "\(capability) · Subscription required")
                    } else {
                        Text("Subscription status is unavailable.")
                    }
                    HStack {
                        if snapshot.status == .needsSubscription {
                            Button("Subscribe…") { run(.checkout) }
                        }
                        if snapshot.rights & 2 != 0 {
                            Button("Manage subscription…") { run(.portal) }
                        }
                        if snapshot.rights & 1 != 0 {
                            Button("Replace recovery kit…") { warning = .rotate }
                        }
                    }.disabled(task != nil)
                } else {
                    Text("Use a private identity for optional subscriptions. Local browsing works without one.")
                    HStack {
                        Button("Set up subscriptions…") { warning = .start }
                        Button("Recover identity…") { warning = .recover }
                    }.disabled(task != nil)
                }
                if let task {
                    HStack {
                        Text("Contacting your provider…")
                        Button("Cancel") { task.cancel() }
                    }
                } else {
                    Button("Refresh status") { run(.refresh) }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .onDisappear { task?.cancel() }
            .alert(item: $warning) { action in
                Alert(
                    title: Text(action.rawValue), message: Text(action.detail),
                    primaryButton: .default(Text("Choose file…")) { choose(action) },
                    secondaryButton: .cancel())
            }
        }
    }

    private func permissions(_ rights: Int) -> String {
        [(1, "Administration"), (2, "Billing"), (4, "Services")]
            .compactMap { rights & $0.0 != 0 ? $0.1 : nil }.joined(separator: ", ")
    }

    @MainActor private func choose(_ action: Warning) {
        let panel: NSSavePanel = action == .recover ? NSOpenPanel() : NSSavePanel()
        if action != .recover { panel.nameFieldStringValue = "Aven recovery kit.tessera" }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        switch action {
        case .start: run(.activateAndSave(file))
        case .recover: run(.recoverAndRevokeOthers(file))
        case .rotate: run(.replaceKit(file))
        }
    }

    @MainActor private func run(_ operation: ManagedOperation) {
        guard task == nil else { return }
        message = nil
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let update = try await managedProvider.perform(operation)
                try Task.checkCancellation()
                if let url = update.hostedPage {
                    guard url.scheme == "https", ["checkout.stripe.com", "billing.stripe.com"].contains(url.host),
                        NSWorkspace.shared.open(url)
                    else { throw ManagedError.invalid }
                    message = "Refresh after returning from Stripe to check your subscription."
                } else {
                    snapshot = update
                    if update.status == .needsIdentity { message = "No identity on this device." }
                }
            } catch is CancellationError {
                message = "Refresh to check whether the operation completed."
            } catch ManagedError.storage {
                message = "Check Keychain access and choose a new file for exports."
            } catch ManagedError.conflict {
                message = "An identity or pending change already exists. Refresh before retrying."
            } catch {
                message = "Couldn’t confirm the change. Keep your recovery files and refresh before retrying."
            }
        }
    }
}
