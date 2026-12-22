import AvenKit
import SwiftUI

struct PrivateSpacePresentationKey: PreferenceKey {
    static let defaultValue: UUID? = nil
    static func reduce(value: inout UUID?, nextValue: () -> UUID?) { value = nextValue() ?? value }
}

struct PrivateSpaceLockView: View {
    private let spaceID: UUID
    private let inSidebar: Bool
    @ObservedObject var store: AvenStore
    @ObservedObject private var access: PrivateSpaces
    @State private var secret = ""
    @State private var availability: PrivateSpaceAvailability?
    @State private var passwordInstead = false
    @State private var passwordRetryUntil = Date.distantPast
    @State private var presenceRetryUntil = Date.distantPast
    private var retryUntil: Date { needsSecret ? passwordRetryUntil : presenceRetryUntil }
    @State private var hintFailure: String?
    @State private var recovery = false
    @State private var task: Task<Void, Never>?
    @FocusState private var passwordFocused: Bool

    init(store: AvenStore, spaceID: UUID? = nil, inSidebar: Bool = true) {
        self.store = store
        self.spaceID = spaceID ?? store.presentationWorkspace.selectedSpaceID
        self.inSidebar = inSidebar
        access = store.privateSpaces
    }
    private var space: AvenSpace? { store.presentationWorkspace.spaces.first { $0.id == spaceID } }
    private var sealing: Bool { access.sealingSpaces.contains(spaceID) }
    private var busy: Bool { sealing || access.pendingSpace != nil || task != nil }
    private var unsupported: Bool { space?.protection?.storageVersion != 2 }
    private var needsSecret: Bool {
        passwordInstead || (availability.map { !$0.prefersDevice } ?? (space?.protection?.method == .password))
    }
    private var valid: Bool {
        !access.authenticationSuspended && !unsupported && availability != nil && (!needsSecret || !secret.isEmpty)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 18) {
                    Image(avenSymbol: "lock.shield", size: inSidebar ? 24 : 88, weight: .light)
                        .frame(width: inSidebar ? 52 : 104, height: inSidebar ? 52 : 104)
                        .background(.primary.opacity(inSidebar ? 0.055 : 0), in: .rect(cornerRadius: 16))
                        .accessibilityHidden(true)
                    VStack(spacing: 7) {
                        Text(
                            inSidebar
                                ? space?.name ?? "Private Space"
                                : sealing ? "Protecting your Space" : "This Space is locked"
                        ).font(.system(size: inSidebar ? 17 : 22, weight: .semibold))
                            .accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
                        Text(sealing ? "Closing pages and sealing your profile…" : "Your private profile is locked.")
                            .font(.callout).foregroundStyle(Color.primary.opacity(0.7))
                    }.multilineTextAlignment(.center)
                    if unsupported {
                        ProtectionNotice(
                            symbol: "exclamationmark.triangle", title: "New vault format required",
                            detail: "Create a new private Space for this development build.")
                    } else {
                        VStack(spacing: 12) {
                            if needsSecret {
                                SecureField(
                                    space?.protection?.portablePassword == true ? "Password" : "Password or passcode",
                                    text: $secret
                                )
                                .textFieldStyle(.roundedBorder).controlSize(.large)
                                .focused($passwordFocused).onSubmit(unlock).disabled(busy)
                            } else {
                                Label("Unlock with this Mac", avenSymbol: "laptopcomputer")
                                    .font(.callout).foregroundStyle(Color.primary.opacity(0.7))
                            }
                            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                let remaining = max(0, Int(ceil(retryUntil.timeIntervalSince(timeline.date))))
                                Button(action: unlock) {
                                    HStack(spacing: 8) {
                                        if busy { ProgressView().controlSize(.small) }
                                        Text(
                                            remaining > 0
                                                ? "Try again in \(remaining)s"
                                                : sealing ? "Sealing…" : busy ? "Unlocking…" : "Unlock Space")
                                        Spacer(minLength: 0)
                                        Image(avenSymbol: "arrow.right", size: 13)
                                    }
                                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(
                                    busy || !valid || remaining > 0)
                            }
                            if availability?.hasPasswordFallback == true && availability?.fallbackRequired == false {
                                Button(passwordInstead ? "Use Mac authentication" : "Use password instead") {
                                    passwordInstead.toggle(); secret = ""; passwordFocused = needsSecret
                                }.buttonStyle(AvenButtonStyle()).disabled(busy)
                            }
                            if busy && !sealing {
                                Button("Cancel") {
                                    access.cancel(); task?.cancel()
                                }
                            }
                        }
                    }
                    if let failure = access.failure ?? hintFailure { ProtectionError(message: failure) }
                    if !unsupported {
                        Divider()
                        Button {
                            recovery = true
                        } label: {
                            Label("Use Recovery Key…", avenSymbol: "key")
                        }.buttonStyle(AvenButtonStyle()).disabled(busy)
                    }
                }
                .frame(maxWidth: inSidebar ? 280 : 360).padding(20)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Unlock private Space")
        .preference(
            key: PrivateSpacePresentationKey.self, value: inSidebar && (recovery || task != nil) ? spaceID : nil
        )
        .accessibilityIdentifier("private-space-unlock")
        .disabled(store.presentationWorkspace.selectedSpaceID != spaceID)
        .onChange(of: store.presentationWorkspace.selectedSpaceID) { _, selected in
            guard selected != spaceID else { return }
            recovery = false; task?.cancel()
            if access.pendingSpace == spaceID { access.cancel() }
        }
        .sheet(isPresented: $recovery, onDismiss: { Task { await loadMethod() } }) {
            SpaceRecoverySheet(store: store, spaceID: spaceID)
        }
        .task(id: store.presentationWorkspace.selectedSpaceID) {
            guard store.presentationWorkspace.selectedSpaceID == spaceID else { return }
            await loadMethod()
        }
        .onDisappear {
            task?.cancel(); if access.pendingSpace == spaceID { access.cancel() }
        }
        .onExitCommand {
            guard store.presentationWorkspace.selectedSpaceID == spaceID else { return }
            access.cancel(); task?.cancel()
        }
    }
    private func loadMethod() async {
        guard store.presentationWorkspace.selectedSpaceID == spaceID else { return }
        do {
            availability = try await store.privateSpaceAvailability(spaceID)
            updateWait()
            hintFailure = nil; passwordFocused = needsSecret
        } catch { hintFailure = error.localizedDescription }
    }
    private func updateWait() {
        let now = Date()
        passwordRetryUntil = now.addingTimeInterval(TimeInterval(availability?.passwordWait ?? 0))
        presenceRetryUntil = now.addingTimeInterval(TimeInterval(availability?.presenceWait ?? 0))
    }
    private func unlock() {
        guard store.presentationWorkspace.selectedSpaceID == spaceID, !busy, valid, retryUntil <= Date() else { return }
        let value = secret
        secret = ""
        task = Task {
            _ = await store.unlockSpace(spaceID, secret: value); task = nil; await loadMethod()
        }
    }
}

struct PrivateSpaceLockedContent: View {
    @ObservedObject var store: AvenStore
    @ObservedObject private var access: PrivateSpaces

    init(store: AvenStore) {
        self.store = store
        access = store.privateSpaces
    }
    private var sealing: Bool { access.sealingSpaces.contains(store.space.id) }
    private var explanation: String {
        if sealing { return "Your pages are closing while Aven seals this private profile." }
        if store.librarySection != nil { return "Return to the Space’s sidebar to unlock and restore your tabs." }
        return "Unlock this Space in the sidebar to restore your tabs and continue browsing."
    }
    var body: some View {
        Group {
            if !store.sidebarShown {
                PrivateSpaceLockView(store: store, inSidebar: false).id(store.space.id)
            } else {
                VStack(spacing: 22) {
                    Image(avenSymbol: "lock.shield", size: 88, weight: .light)
                        .foregroundStyle(Color.primary.opacity(0.65)).accessibilityHidden(true)
                    VStack(spacing: 9) {
                        Text(sealing ? "Protecting your Space" : "This Space is locked")
                            .font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(explanation).font(.callout).foregroundStyle(Color.primary.opacity(0.7))
                    }.frame(maxWidth: 360)
                }
            }
        }
        .multilineTextAlignment(.center).padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain).accessibilityLabel("Protected browsing area")
        .accessibilityIdentifier("private-space-locked-content")
    }
}

struct SpaceProtectionSheet: View {
    @ObservedObject var store: AvenStore
    let spaceID: UUID
    private let existingProtection: SpaceProtection?
    @ObservedObject private var access: PrivateSpaces
    @Environment(\.dismiss) private var dismiss
    @State private var method: SpaceProtection
    @State private var passwordFallback = true
    @State private var consent = PortablePasswordConsent()
    @State private var currentAvailability: PrivateSpaceAvailability?
    @State private var currentPasswordInstead = false
    @State private var secret = ""
    @State private var confirmation = ""
    @State private var currentSecret = ""
    @State private var currentMethod: SpaceProtection?
    @State private var methodLoaded = false
    @State private var hintFailure: String?
    @State private var task: Task<Void, Never>?
    @State private var unchanged = false
    @State private var removing = false
    @FocusState private var currentFocused: Bool

    init(store: AvenStore, spaceID: UUID) {
        self.store = store; self.spaceID = spaceID
        existingProtection = store.presentationWorkspace.spaces.first { $0.id == spaceID }?.protection?.method
        access = store.privateSpaces
        _currentMethod = State(initialValue: existingProtection)
        _method = State(
            initialValue: existingProtection
                ?? (store.privateSpaces.supportsHardwareBinding && store.privateSpaces.supportsDeviceAuthentication
                    ? .deviceOwner : .password))
    }
    private var space: AvenSpace? { store.presentationWorkspace.spaces.first { $0.id == spaceID } }
    private var portable: Bool {
        protected ? space?.protection?.portablePassword == true : !access.supportsHardwareBinding
    }
    private var currentPrompt: String { portable ? "Current password" : "Current password or passcode" }
    private var protected: Bool { existingProtection != nil }
    private var busy: Bool { access.pendingSpace != nil || task != nil }
    private var needsCurrentSecret: Bool { currentPasswordInstead || currentMethod == .password }
    private var valid: Bool {
        guard portable || access.supportsHardwareBinding else { return false }
        if protected && (!methodLoaded || currentMethod == nil || (needsCurrentSecret && currentSecret.isEmpty)) {
            return false
        }
        if portable {
            return removing
                || consent.allows(method, secret, confirmation, existing: protected)
        }
        if protected && !removing && currentAvailability?.deviceMode == true && method == .deviceOwner
            && passwordFallback == currentAvailability?.hasPasswordFallback && (!passwordFallback || secret.isEmpty)
        {
            return false
        }
        return removing || (method != .password && !passwordFallback)
            || (PrivateSpaces.acceptsSecret(secret) && secret == confirmation)
    }

    var body: some View {
        VStack(spacing: 0) {
            ProtectionHeader(
                symbol: removing ? "lock.open.fill" : "lock.shield",
                title: removing ? "Remove protection" : protected ? "Space protection" : "Make Space private",
                subtitle: space?.name ?? "Private Space")
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if space != nil {
                        if removing {
                            ProtectionNotice(
                                symbol: "exclamationmark.triangle", title: "This profile will become readable",
                                detail:
                                    "Anyone using Aven can open it. A verified copy keeps its tabs, logins and data. Keep Aven open until it finishes."
                            )
                        } else if protected {
                            HStack(spacing: 18) {
                                Label("Same profile", avenSymbol: "person.crop.circle.fill")
                                Label("Same recovery key", avenSymbol: "key")
                            }.font(.caption).foregroundStyle(Color.primary.opacity(0.7))
                            Text("Pages close and reload when you save. Unsaved input may be lost.")
                                .font(.callout).foregroundStyle(Color.primary.opacity(0.7)).fixedSize(
                                    horizontal: false, vertical: true)
                        } else {
                            ProtectionNotice(
                                symbol: "person.crop.circle.fill", title: "New profile, fresh sign-ins",
                                detail:
                                    "These tabs reopen in a new, empty encrypted profile; unsaved input may be lost. Sign in again. Your original profile keeps its logins, cookies and data."
                            )
                        }
                        if protected && !methodLoaded {
                            if hintFailure == nil {
                                ProgressView("Loading protection…").controlSize(.small)
                                    .frame(maxWidth: .infinity, minHeight: 160)
                            }
                        } else {
                            if protected && needsCurrentSecret {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(currentPrompt).font(.caption.weight(.medium)).foregroundStyle(
                                        Color.primary.opacity(0.7))
                                    SecureField(currentPrompt, text: $currentSecret)
                                        .textFieldStyle(.plain).font(.system(size: 13)).focused($currentFocused)
                                        .onSubmit(submit).disabled(busy)
                                        .padding(.horizontal, 10).frame(height: 36)
                                        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 8))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 8)
                                                .strokeBorder(currentFocused ? Color.accentColor : .clear, lineWidth: 2)
                                                .allowsHitTesting(false)
                                        }
                                }
                            }
                            if protected && currentAvailability?.hasPasswordFallback == true
                                && currentAvailability?.fallbackRequired == false
                            {
                                Button(
                                    currentPasswordInstead ? "Use Mac authentication" : "Use current password instead"
                                ) {
                                    currentPasswordInstead.toggle(); currentSecret = "";
                                    currentFocused = needsCurrentSecret
                                }.buttonStyle(AvenButtonStyle()).disabled(busy)
                            }
                            if !removing {
                                SpaceProtectionFields(
                                    method: $method, secret: $secret, confirmation: $confirmation,
                                    passwordFallback: $passwordFallback, portable: portable, consent: $consent.accepted,
                                    supportsHardwareBinding: access.supportsHardwareBinding,
                                    supportsDeviceAuthentication: access.supportsDeviceAuthentication,
                                    busy: busy || (protected && !methodLoaded), newEnrollment: !protected,
                                    submit: submit)
                            } else if currentMethod == .deviceOwner {
                                Label("Your Mac will ask you to authenticate.", avenSymbol: "laptopcomputer")
                                    .font(.callout).foregroundStyle(Color.primary.opacity(0.7))
                            }
                        }
                        if let failure = access.failure ?? hintFailure {
                            ProtectionError(message: failure)
                        } else if unchanged {
                            Text("Protection was not changed.").font(.callout).foregroundStyle(
                                Color.primary.opacity(0.7))
                        }
                    } else {
                        Text("This Space is no longer available.").foregroundStyle(Color.primary.opacity(0.7))
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small) }
                if protected {
                    Button(removing ? "Back" : "Remove Protection…", role: removing ? nil : .destructive) {
                        removing.toggle(); unchanged = false
                    }.buttonStyle(AvenButtonStyle()).foregroundStyle(removing ? Color.primary : .red)
                        .disabled(busy || !methodLoaded)
                }
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(.bordered).controlSize(.large)
                    .keyboardShortcut(.cancelAction).disabled(task != nil)
                Button(removing ? "Remove" : protected ? "Save" : "Protect Space", action: submit)
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(busy || !valid || space == nil)
            }.padding(16)
        }.frame(width: 440, height: protected ? (removing ? 420 : 620) : 700)
            .task {
                guard protected else { return }
                do {
                    let options = try await store.privateSpaceAvailability(spaceID)
                    try Task.checkCancellation()
                    currentAvailability = options
                    method = options.deviceMode ? .deviceOwner : .password
                    currentMethod = options.prefersDevice ? .deviceOwner : .password
                    passwordFallback = options.hasPasswordFallback
                    methodLoaded = true
                } catch {
                    hintFailure = error.localizedDescription
                    methodLoaded = false
                }
                currentFocused = currentMethod == .password
            }
            .interactiveDismissDisabled(busy)
            .onDisappear {
                task?.cancel(); if access.pendingSpace == spaceID { access.cancel() }
            }
    }
    private func submit() {
        guard !busy, valid else { return }
        let value = method == .password || passwordFallback ? secret : ""
        let old = currentSecret, method = method, removing = removing
        secret = ""; confirmation = ""; currentSecret = ""; unchanged = false
        task = Task {
            let accepted: Bool
            if removing {
                accepted = await store.removeSpaceProtection(spaceID, secret: old)
            } else if protected {
                accepted = await store.changeSpaceProtection(
                    spaceID, currentSecret: old, method: method, newSecret: value)
            } else {
                accepted = await store.protectSpace(
                    spaceID, method: method, secret: value, portablePassword: portable && consent.accepted)
            }
            task = nil
            if accepted {
                dismiss()
            } else {
                unchanged = true
                if protected { currentMethod = try? await store.privateSpaceAuthenticationMethod(spaceID) }
                currentFocused = currentMethod == .password
            }
        }
    }
    private func cancel() { task?.cancel(); access.cancel(); dismiss() }
}

struct PortablePasswordConsent {
    var accepted = false

    @MainActor
    func allows(_ method: SpaceProtection, _ secret: String, _ confirmation: String, existing: Bool = false) -> Bool {
        (existing || accepted) && method == .password && PrivateSpaces.acceptsPassword(secret, portable: true)
            && secret.utf8.elementsEqual(confirmation.utf8)
    }
}

struct SpaceProtectionFields: View {
    @Binding var method: SpaceProtection
    @Binding var secret: String
    @Binding var confirmation: String
    @Binding var passwordFallback: Bool
    var portable = false
    @Binding var consent: Bool
    var supportsHardwareBinding = true
    let supportsDeviceAuthentication: Bool
    let busy: Bool
    var newEnrollment = true
    let submit: () -> Void
    @State private var details = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if portable {
                ProtectionNotice(
                    symbol: "lock.shield", title: "Password protection",
                    detail:
                        "Your profile stays encrypted without a device key. Someone with a copy can try passwords offline. Choose a long, unique password."
                )
                if newEnrollment {
                    Toggle("Use password protection without a device key", isOn: $consent)
                        .disabled(busy).accessibilityIdentifier("portable-password-consent")
                }
            } else {
                HStack(spacing: 10) {
                    methodChoice(
                        .deviceOwner, title: "This Mac", detail: "Touch ID or login password", symbol: "laptopcomputer")
                    methodChoice(.password, title: "Password", detail: "Or a personal passcode", symbol: "key")
                }.accessibilityElement(children: .contain).accessibilityLabel("Protection method")
                if !supportsHardwareBinding {
                    ProtectionNotice(
                        symbol: "exclamationmark.triangle", title: "Hardware protection unavailable",
                        detail: "This Mac cannot create hardware-backed private profiles. No weaker protection is used."
                    )
                }
            }
            if method == .deviceOwner {
                Toggle("Allow password fallback", isOn: $passwordFallback).disabled(busy)
                    .font(.callout)
                Text(
                    "When enabled, your Aven password can also unlock this Space. Both methods stay bound to this Mac."
                )
                .font(.caption).foregroundStyle(Color.primary.opacity(0.7)).fixedSize(
                    horizontal: false, vertical: true)
            }
            if method == .password || passwordFallback {
                ProtectionSecrets(
                    secret: $secret, confirmation: $confirmation, busy: busy,
                    autofocus: newEnrollment, portable: portable, submit: submit)
            } else {
                Label("Keep your recovery key: there is no password fallback.", avenSymbol: "lock.shield")
                    .font(.caption).foregroundStyle(Color.primary.opacity(0.7)).fixedSize(
                        horizontal: false, vertical: true)
            }
            if newEnrollment {
                ProtectionNotice(
                    symbol: "key", title: "Save your recovery key next",
                    detail:
                        "Keep it separate from Aven, and back up the encrypted profile. You need both to recover on another Mac."
                )
                DisclosureGroup("How protection works", isExpanded: $details) {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Separate encrypted profile · excluded from exports", avenSymbol: "lock.shield")
                        Label("Locks manually, with your Mac, and on quit", avenSymbol: "moon.fill")
                        Text(
                            "Locking closes pages; unsaved input may be lost. Files saved outside the private profile and the system clipboard stay outside its encryption."
                        )
                    }.font(.caption).foregroundStyle(Color.primary.opacity(0.7)).fixedSize(
                        horizontal: false, vertical: true
                    ).padding(
                        .top, 10)
                }.font(.callout)
            }
        }
    }
    private func methodChoice(_ choice: SpaceProtection, title: String, detail: String, symbol: String) -> some View {
        let selected = method == choice
        let available = supportsHardwareBinding && (choice != .deviceOwner || supportsDeviceAuthentication)
        return Button {
            method = choice; secret = ""; confirmation = ""
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(avenSymbol: symbol, size: 21)
                    Spacer(minLength: 0)
                    Image(avenSymbol: selected ? "checkmark.circle.fill" : "circle", size: 15)
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(available ? detail : "Unavailable on this Mac").font(.system(size: 11)).foregroundStyle(
                        Color.primary.opacity(0.7)
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading).padding(13)
                .settingsSurface(selected: selected)
        }.buttonStyle(.plain).disabled(busy || !available)
            .accessibilityLabel(choice == .password ? "Aven password or passcode" : "Mac authentication")
            .accessibilityValue(selected ? "Selected" : available ? "Not selected" : "Unavailable")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SpaceRecoverySheet: View {
    @ObservedObject var store: AvenStore
    let spaceID: UUID
    @ObservedObject private var access: PrivateSpaces
    @Environment(\.dismiss) private var dismiss
    @State private var key: URL?
    @State private var secret = ""
    @State private var confirmation = ""
    @State private var task: Task<Void, Never>?
    init(store: AvenStore, spaceID: UUID) {
        self.store = store; self.spaceID = spaceID; access = store.privateSpaces
    }
    private var portable: Bool {
        store.presentationWorkspace.spaces.first { $0.id == spaceID }?.protection?.portablePassword == true
    }
    private var valid: Bool {
        key != nil && PrivateSpaces.acceptsPassword(secret, portable: portable)
            && secret.utf8.elementsEqual(confirmation.utf8)
    }
    var body: some View {
        VStack(spacing: 0) {
            ProtectionHeader(
                symbol: "key", title: "Recover private Space", subtitle: "Keep your profile. Set a new password.")
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                Button {
                    Task { if let selected = await store.chooseSpaceRecoveryKey() { key = selected } }
                } label: {
                    HStack(spacing: 12) {
                        Image(avenSymbol: key == nil ? "doc" : "checkmark.circle.fill", size: 26).accessibilityHidden(
                            true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(key == nil ? "Choose recovery key" : "Recovery key selected").font(
                                .callout.weight(.medium))
                            Text(key?.lastPathComponent ?? "The .aven-recovery file you saved")
                                .font(.caption).foregroundStyle(Color.primary.opacity(0.7)).lineLimit(2).truncationMode(
                                    .middle)
                        }
                        Spacer(minLength: 0)
                        Image(avenSymbol: "chevron.right", size: 12).foregroundStyle(Color.primary.opacity(0.7))
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).settingsSurface()
                }.buttonStyle(.plain).disabled(task != nil).accessibilityLabel("Choose recovery key")
                ProtectionSecrets(
                    secret: $secret, confirmation: $confirmation, busy: task != nil,
                    autofocus: key != nil, portable: portable, submit: submit)
                Label(
                    portable
                        ? "Your new password protects the same encrypted profile. Keep your recovery key."
                        : "Replaces your current password or Mac authentication. Your profile, tabs and recovery key stay the same.",
                    avenSymbol: "lock.shield"
                )
                .font(.caption).foregroundStyle(Color.primary.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                if let failure = access.failure { ProtectionError(message: failure) }
            }.padding(20)
            Divider()
            HStack(spacing: 10) {
                if task != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).controlSize(.large)
                    .keyboardShortcut(.cancelAction).disabled(task != nil)
                Button(task == nil ? "Recover Space" : "Recovering…", action: submit)
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(!valid || task != nil)
            }.padding(16)
        }.frame(width: 440).interactiveDismissDisabled(task != nil)
            .onDisappear {
                task?.cancel(); if access.pendingSpace == spaceID { access.cancel() }
            }
    }
    private func submit() {
        guard valid, let key, task == nil else { return }
        let value = secret
        secret = ""; confirmation = ""
        task = Task {
            let accepted = await store.recoverSpaceProtection(spaceID, key: key, newSecret: value)
            task = nil
            if accepted { dismiss() }
        }
    }
}

private struct ProtectionHeader: View {
    let symbol: String
    let title: String
    let subtitle: String
    var body: some View {
        HStack(spacing: 12) {
            Image(avenSymbol: symbol, size: 24).frame(width: 44, height: 44)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 12)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.caption).foregroundStyle(Color.primary.opacity(0.7)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }.padding(20)
    }
}

private struct ProtectionNotice: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(avenSymbol: symbol, size: 17).padding(.top, 1).foregroundStyle(Color.primary.opacity(0.7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(Color.primary.opacity(0.7)).fixedSize(
                    horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).settingsSurface()
    }
}

private struct ProtectionSecrets: View {
    @Binding var secret: String
    @Binding var confirmation: String
    let busy: Bool
    let autofocus: Bool
    var portable = false
    private var prompt: String { portable ? "New password" : "New password or passcode" }
    let submit: () -> Void
    private enum Field: Hashable { case password, confirmation }
    @FocusState private var focused: Field?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(prompt).font(.caption.weight(.medium)).foregroundStyle(Color.primary.opacity(0.7))
            input(prompt, value: $secret, field: .password)
            input(
                portable ? "Confirm password" : "Confirm password or passcode", value: $confirmation,
                field: .confirmation)
            Text(portable ? "Use at least 12 characters, not just numbers." : "8+ characters, or 6–12 digits").font(
                .caption
            ).foregroundStyle(Color.primary.opacity(0.7))
        }
        .onAppear { if autofocus { focused = .password } }
        .onChange(of: autofocus) { if autofocus { focused = .password } }
    }
    private func input(_ title: String, value: Binding<String>, field: Field) -> some View {
        SecureField(title, text: value).textFieldStyle(.plain).font(.system(size: 13))
            .focused($focused, equals: field).onSubmit(submit).disabled(busy).accessibilityLabel(title)
            .padding(.horizontal, 10).frame(height: 36)
            .background(.primary.opacity(0.045), in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8).strokeBorder(
                    focused == field ? Color.accentColor : .clear, lineWidth: 2
                )
                .allowsHitTesting(false)
            }
    }
}

private struct ProtectionError: View {
    let message: String
    var body: some View {
        Label {
            Text(message).foregroundStyle(.primary)
        } icon: {
            Image(avenSymbol: "exclamationmark.triangle", size: 14).foregroundStyle(.red)
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}

struct PrivateProfileSettingsLock: View {
    @ObservedObject var store: AvenStore
    let profileID: UUID
    var body: some View {
        VStack(spacing: 14) {
            Image(avenSymbol: "lock.fill", size: 26).foregroundStyle(Color.primary.opacity(0.7)).accessibilityHidden(
                true)
            Text("Private Profile Locked").font(.headline)
            Text("Unlock its private Space to view or change this profile’s settings.")
                .font(.callout).foregroundStyle(Color.primary.opacity(0.7)).multilineTextAlignment(.center)
            if let space = store.presentationWorkspace.protectedSpace(forProfile: profileID) {
                Button("Open “\(space.name)”") {
                    store.selectSpace(space.id); store.focusBrowser()
                }
            }
        }.padding(28).frame(maxWidth: 360)
    }
}
