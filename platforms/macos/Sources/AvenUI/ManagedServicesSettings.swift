import AppKit
import AvenCore
import SwiftUI

struct ManagedServicesSettings: View {
    @State private var snapshot: ManagedSnapshot?
    @State private var task: Task<Void, Never>?
    @State private var inspecting = false
    @State private var savingName = false
    @State private var devicesExpanded = false
    @State private var editingName = false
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
                if let task {
                    HStack {
                        if savingName {
                            Text("Saving device name on this Mac…")
                        } else {
                            Text(inspecting ? "Checking this Mac…" : "Contacting your provider…")
                        }
                        Button("Cancel") {
                            task.cancel()
                            self.task = nil
                            message =
                                inspecting ? "Local check canceled." : "Refresh to check whether the change completed."
                        }
                    }
                } else if let snapshot {
                    details(snapshot)
                    if snapshot.canRecover {
                        HStack {
                            if snapshot.canSetUp {
                                Button("Set up subscriptions…") { warning = .start }
                            }
                            Button("Recover identity…") { warning = .recover }
                        }
                    }
                    if snapshot.canRefresh {
                        Button("Refresh status") { run(.refresh) }
                    }
                } else if inspecting {
                    Button("Check this Mac again") { run(.inspect) }
                } else {
                    Button("Refresh status") { run(.refresh) }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .onAppear { run(.inspect) }
            .onDisappear {
                task?.cancel()
                task = nil
                snapshot = nil
                warning = nil
                editingName = false
                devicesExpanded = false
                message = nil
            }
            .alert(item: $warning) { action in
                Alert(
                    title: Text(action.rawValue), message: Text(action.detail),
                    primaryButton: .default(Text("Choose file…")) { choose(action) },
                    secondaryButton: .cancel())
            }
        }
    }

    @ViewBuilder private func details(_ state: ManagedSnapshot) -> some View {
        switch state {
        case .empty:
            Text("Use a private identity for optional subscriptions. Local browsing works without one.")
        case .saved:
            Text("This Mac has saved identity data. Refresh to verify access and resume any pending change.")
        case .pending:
            Text("A change is waiting for confirmation. Keep your recovery files and refresh when online.")
        case .pendingRecovery:
            Text("Recovery is unfinished. Refresh again or choose the current kit to resume recovery.")
        case .recoveryRequired:
            Text("Another change took precedence. Use the current kit to recover this identity.")
        case .closed:
            Text("This identity is closed. Closing an identity does not cancel billing.")
        case .connected(let membership):
            Text("Recovery kit \(membership.generation) · Membership revision \(membership.revision)")
            DisclosureGroup("Connected devices (\(membership.devices.count))", isExpanded: $devicesExpanded) {
                ForEach(membership.devices) { device in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(device == membership.current ? "This Mac" : "Other device").fontWeight(.medium)
                        if device == membership.current, !membership.currentDeviceName.isEmpty {
                            Text(verbatim: membership.currentDeviceName).lineLimit(2)
                        }
                        Text(device.id).font(.caption.monospaced()).textSelection(.enabled)
                        Text(permissions(device.rights)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    if device == membership.current, managedProvider.supportsDeviceRenaming {
                        Button("Rename device…") { editingName = true }
                    }
                }
            }
            .sheet(isPresented: $editingName) {
                ManagedDeviceNameEditor(original: membership.currentDeviceName) { name in
                    editingName = false
                    run(.renameCurrentDevice(membership, name: name))
                }
            }
            if let capability = membership.service {
                Text(
                    membership.status == .entitled ? "\(capability) · Active" : "\(capability) · Subscription required")
            } else {
                Text(
                    membership.current.canUseServices
                        ? "Subscription status is unavailable." : "This device has no service access.")
            }
            if membership.current.canManageBilling {
                HStack {
                    if membership.status == .needsSubscription {
                        Button("Subscribe…") { run(.checkout) }
                    }
                    Button("Manage subscription…") { run(.portal) }
                }
            }
            if membership.current.canAdminister {
                Button("Replace recovery kit…") { warning = .rotate }
            }
        }
    }

    private func permissions(_ rights: Int) -> String {
        if rights == 0 { return "No permissions" }
        return [(1, "Administration"), (2, "Billing"), (4, "Services")]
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
        snapshot = nil
        message = nil
        if case .inspect = operation { inspecting = true } else { inspecting = false }
        if case .renameCurrentDevice = operation { savingName = true } else { savingName = false }
        task = Task { @MainActor in
            defer { if !Task.isCancelled { task = nil } }
            do {
                try Task.checkCancellation()
                let update = try await managedProvider.perform(operation)
                try Task.checkCancellation()
                if case .connected(let membership) = update, let url = membership.hostedPage {
                    guard url.scheme == "https", ["checkout.stripe.com", "billing.stripe.com"].contains(url.host),
                        NSWorkspace.shared.open(url)
                    else { throw ManagedError.invalid }
                    message = "Refresh after returning from Stripe to check your subscription."
                } else {
                    snapshot = update
                    if case .renameCurrentDevice(_, let name) = operation {
                        message = name.isEmpty ? "Local device name cleared." : "Device name saved on this Mac."
                    }
                    if case .recoverAndRevokeOthers = operation, case .connected = update {
                        message = "Identity recovered. Replace your recovery kit and store the new file offline."
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                if inspecting {
                    message = "Couldn’t check saved identity data. Check access to Application Support."
                    return
                }
                if savingName {
                    message = "Couldn’t confirm the device name. Refresh to check the latest name before editing again."
                    return
                }
                switch error {
                case ManagedError.storage:
                    message = "Check Keychain access and choose a new file for exports."
                case ManagedError.conflict:
                    message = "An identity or pending change already exists. Refresh before retrying."
                case ManagedError.refused:
                    message = "Access couldn’t be verified. Keep your recovery kit and refresh to check this device."
                default:
                    message = "Couldn’t confirm the change. Keep your recovery files and refresh before retrying."
                }
            }
        }
    }
}

private struct ManagedDeviceNameEditor: View {
    let original: String
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename device").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Aven encrypts this name and keeps it on this Mac. Your Mac’s system name stays the same.")
            TextField("Device name", text: $draft)
                .focused($focused)
                .disableAutocorrection(true)
            if !ManagedMembership.validDeviceName(draft) {
                Text("Use up to 96 UTF-8 bytes. Remove control characters and spaces at either end.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Leave blank to clear the name.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft == original || !ManagedMembership.validDeviceName(draft))
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            draft = original
            focused = true
        }
    }
}
