import AppKit
import AvenCore
import SwiftUI

struct ManagedServicesSettings: View {
    let showShortcuts: () -> Void
    @State private var snapshot: ManagedSnapshot?
    @State private var task: Task<Void, Never>?
    @State private var inspecting = false
    @State private var savingName = false
    @State private var devicesExpanded = false
    @State private var editingName = false
    @State private var editingRights: ManagedDevice?
    @State private var checkingKit = false
    @State private var warning: Warning?
    @State private var message: String?
    private enum Warning: String, Identifiable {
        case start = "Save a recovery kit and connect?"
        case preview = "Check a recovery kit?"
        case check = "Verify your backup?"
        case resume = "Resume recovery?"
        case takeover = "Disconnect all previous devices?"
        case close = "Permanently close this identity?"
        case rotate = "Replace your recovery kit?"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .start:
                "Aven will create a private identity for subscriptions. Sync stays off. Keep the kit offline. Anyone with it can restore your identity. If you lose every device and the kit, support cannot restore access."
            case .preview, .check:
                "Aven will check the selected kit against your provider’s records. The kit stays on this Mac. Checking it won’t disconnect any devices."
            case .resume:
                "Choose the current kit to finish the recovery you already approved. This disconnects previous devices."
            case .takeover:
                "Only this Mac will retain access. Downloaded data stays on other devices. Replace your kit after recovery."
            case .close:
                "All devices will lose access, including this Mac. Recovery kits will stop working. Closing your identity does not cancel your subscription or erase local data."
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
                        if checkingKit {
                            Text("Checking the recovery kit…")
                        } else if savingName {
                            Text("Saving device name on this Mac…")
                        } else {
                            Text(inspecting ? "Checking this Mac…" : "Contacting your provider…")
                        }
                        Button("Cancel") {
                            task.cancel()
                            self.task = nil
                            message =
                                inspecting
                                ? "Local check canceled."
                                : checkingKit
                                    ? "Kit check canceled. No devices were changed."
                                    : "Refresh to check whether the change completed."
                        }
                    }
                } else if let snapshot {
                    details(snapshot)
                    if snapshot.canRecover {
                        HStack {
                            if snapshot.canSetUp {
                                Button("Set up subscriptions…") { warning = .start }
                            }
                            if managedProvider.supportsRecoveryReview {
                                if case .pendingRecovery = snapshot {
                                    Button("Resume recovery…") { warning = .resume }
                                } else {
                                    Button("Recover identity…") { warning = .preview }
                                }
                            }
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
                editingRights = nil
                devicesExpanded = false
                message = nil
            }
            .alert(item: $warning) { action in
                let button: Alert.Button
                switch action {
                case .takeover:
                    button = .destructive(Text("Recover identity")) {
                        if case .recoveryReview(let review) = snapshot { run(.confirmRecovery(review)) }
                    }
                case .close:
                    button = .destructive(Text("Close identity")) {
                        if case .connected(let membership) = snapshot { run(.manage(membership, .close)) }
                    }
                default:
                    button = .default(Text("Choose file…")) { choose(action) }
                }
                return Alert(
                    title: Text(action.rawValue), message: Text(action.detail),
                    primaryButton: button, secondaryButton: .cancel())
            }
        }
        #if AVEN_MODULES
            ModuleSettingsSections(
                account: ModuleAccount(provider: managedProvider.availability, snapshot: snapshot),
                showShortcuts: showShortcuts)
        #endif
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
        case .checkedKit(let generation, let revision):
            Text("Kit \(generation) verified at membership revision \(revision). No devices were changed.")
        case .recoveryReview(let review):
            Text("Verified kit \(review.generation) · Membership revision \(review.revision)")
            Text("Recovery will replace all connected devices (\(review.deviceCount)) with this Mac.")
            HStack {
                Button("Cancel") { run(.inspect) }
                Button("Recover identity…", role: .destructive) { warning = .takeover }
            }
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
                    if membership.canManageIdentity {
                        Button("Edit permissions…") { editingRights = device }
                            .accessibilityLabel(
                                "Edit permissions for \(device == membership.current ? "this Mac" : device.id)")
                    }
                }
            }
            .sheet(item: $editingRights) { device in
                ManagedPermissionsEditor(membership: membership, device: device) { change in
                    editingRights = nil
                    run(.manage(membership, change))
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
            if managedProvider.supportsRecoveryReview {
                Button("Check recovery kit…") { warning = .check }
            }
            if membership.current.canAdminister {
                Button("Replace recovery kit…") { warning = .rotate }
            }
            if membership.permits(.close) {
                Button("Close identity…", role: .destructive) { warning = .close }
            }
        }
    }

    private func permissions(_ rights: Int) -> String {
        if rights == 0 { return "No permissions" }
        return [(1, "Administration"), (2, "Billing"), (4, "Services")]
            .compactMap { rights & $0.0 != 0 ? $0.1 : nil }.joined(separator: ", ")
    }

    @MainActor private func choose(_ action: Warning) {
        let save = action == .start || action == .rotate
        let panel: NSSavePanel = save ? NSSavePanel() : NSOpenPanel()
        if save { panel.nameFieldStringValue = "Aven recovery kit.tessera" }
        guard panel.runModal() == .OK, let file = panel.url, let snapshot else { return }
        switch (action, snapshot) {
        case (.start, .empty): run(.activateAndSave(file))
        case (.preview, .empty), (.preview, .recoveryRequired): run(.previewRecovery(file))
        case (.resume, .pendingRecovery): run(.resumeRecovery(file))
        case (.check, .connected): run(.checkKit(file))
        case (.rotate, .connected(let membership)) where membership.current.canAdminister: run(.replaceKit(file))
        default: break
        }
    }

    @MainActor private func run(_ operation: ManagedOperation) {
        guard task == nil else { return }
        snapshot = nil
        message = nil
        if case .inspect = operation { inspecting = true } else { inspecting = false }
        if case .renameCurrentDevice = operation { savingName = true } else { savingName = false }
        switch operation {
        case .checkKit, .previewRecovery: checkingKit = true
        default: checkingKit = false
        }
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
                    switch operation {
                    case .confirmRecovery, .resumeRecovery:
                        message = "Identity recovered. Refresh, then replace your kit and store the new file offline."
                    case .manage(_, .permissions), .manage(_, .remove):
                        message = "Device access updated. Refresh to verify the latest permissions."
                    default: break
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
                if checkingKit {
                    message = "Couldn’t verify this kit. Check the file and your connection. No devices were changed."
                    return
                }
                switch error {
                case ManagedError.storage:
                    message = "Check Keychain access and choose a new file for exports."
                case ManagedError.conflict:
                    message = "Identity data changed or a request is pending. Refresh and review the latest status."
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

private struct ManagedPermissionsEditor: View {
    let membership: ManagedMembership
    let device: ManagedDevice
    let save: (ManagedChange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rights: Int
    @State private var removing = false

    init(membership: ManagedMembership, device: ManagedDevice, save: @escaping (ManagedChange) -> Void) {
        self.membership = membership
        self.device = device
        self.save = save
        _rights = State(initialValue: device.rights)
    }

    private func permission(_ bit: Int) -> Binding<Bool> {
        Binding(
            get: { rights & bit != 0 },
            set: { enabled in rights = enabled ? rights | bit : rights & ~bit })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(device == membership.current ? "Permissions for this Mac" : "Device permissions")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Text(device.id).font(.caption.monospaced()).textSelection(.enabled)
            Toggle("Administration", isOn: permission(1))
            Toggle("Billing", isOn: permission(2))
            Toggle("Services", isOn: permission(4))
            if rights & 1 == 0 && !membership.devices.contains(where: { $0 != device && $0.canAdminister }) {
                Text("At least one device must keep administration access.").foregroundStyle(.secondary)
            }
            HStack {
                if membership.permits(.remove(device)) {
                    Button("Remove device…", role: .destructive) { removing = true }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save permissions") { save(.permissions(device, rights: rights)) }
                    .disabled(!membership.permits(.permissions(device, rights: rights)))
            }
        }
        .padding(20)
        .frame(width: 420)
        .alert("Remove this device?", isPresented: $removing) {
            Button("Remove device", role: .destructive) { save(.remove(device)) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The device will lose access to this identity. Downloaded data will remain on it.")
        }
    }
}
