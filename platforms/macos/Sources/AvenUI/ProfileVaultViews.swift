import AvenCore
import AvenKit
import SwiftUI
import UniformTypeIdentifiers

struct ProfileFillPicker: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var profiles: LocalProfiles
    let target: ProfileFillTarget
    let dismiss: () -> Void
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Autofill", isExpanded: $expanded) {
            if expanded {
                let access = profiles.access(target.profile)
                AutofillRequest(
                    store: store, target: target, access: access, dismiss: dismiss,
                    cancel: { expanded = false }
                ).id(access)
            }
        }
    }
}

private struct AutofillRequest: View {
    @ObservedObject var store: AvenStore
    let target: ProfileFillTarget
    let access: SavedItemAccess
    let dismiss: () -> Void
    let cancel: () -> Void
    @State private var entries: [ProfileFillChoice]?
    @State private var unavailable = false
    @State private var remember = false
    @State private var decision: Decision?
    @State private var once: ProfileLookup?
    @State private var saveFailed = false
    private enum Decision { case once, addresses }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(target.host).font(.callout.weight(.semibold)).textSelection(.enabled)
            if access == .ask && decision == nil {
                permission
            } else {
                if access == .off {
                    Text("Login and card sharing is off in Autofill settings.").font(.caption)
                } else if decision != .addresses {
                    Label(
                        entries == nil && !unavailable
                            ? "Checking saved logins and cards" : "Login and card access allowed",
                        systemImage: "lock.shield"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
                results
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: decision) {
            guard access != .ask || decision != nil else { return }
            let sensitive = access == .remembered || decision == .once
            guard entries == nil, !Task.isCancelled else { return }
            let lookup = access == .remembered ? store.beginLookup(target) : once
            guard !sensitive || lookup != nil else { unavailable = true; return }
            do {
                let result = try await store.fillChoices(target, lookup: lookup)
                guard !Task.isCancelled else { return }
                entries = result.choices
                unavailable = result.unavailable
            } catch {
                if !Task.isCancelled { unavailable = true }
            }
        }
    }

    @ViewBuilder private var permission: some View {
        Label("Allow access to logins and cards?", systemImage: "lock.shield")
            .font(.headline)
        Text(
            "Autofill looks up matching logins and saved cards so you can use them here and on playback pages. Filling a login or card requires your selection and device authentication."
        )
        .font(.callout)
        Toggle("Remember on this Mac", isOn: $remember).toggleStyle(.checkbox)
        if remember {
            Text(
                "Allow future lookups on all sites in Spaces that share these saved details. Change this in Autofill settings."
            )
            .font(.caption).foregroundStyle(.secondary)
        }
        if saveFailed { Text("Couldn’t save approval. Try allowing once.").font(.caption) }
        HStack {
            Button("Not Now", action: cancel)
            Spacer()
            Button(remember ? "Always Allow" : "Allow Once") {
                if remember {
                    // Persisting approval replaces this prompt with the remembered lookup view.
                    saveFailed = store.beginLookup(target, approval: .remember) == nil
                } else {
                    once = store.beginLookup(target, approval: .once)
                    decision = .once
                }
            }.buttonStyle(.borderedProminent)
        }.buttonStyle(.bordered)
        Button("Addresses Only") { decision = .addresses }
    }

    @ViewBuilder private var results: some View {
        if let entries {
            if unavailable {
                Text(entries.isEmpty ? "Saved entries unavailable" : "Some saved entries are unavailable").font(
                    .caption)
            } else if entries.isEmpty {
                Text("No matching entries. Add one in Autofill settings.").font(.caption)
            }
            ForEach(entries) { entry in
                Button {
                    dismiss()
                    store.fill(entry, in: target)
                } label: {
                    let title = entry.label.isEmpty ? "Saved login" : entry.label
                    Label(
                        (entry.updatesAven
                            ? "Update and " : entry.savesToAven ? "Save and " : "")
                            + (entry.automatic ? "Sign in as " : entry.savesToAven ? "Fill " : "") + title,
                        systemImage: entry.payment
                            ? "creditcard" : entry.login ? "key" : "person.crop.rectangle"
                    )
                    .lineLimit(1)
                }
            }
        } else if unavailable {
            Text("Saved entries unavailable").font(.caption)
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

struct ProfileVaultSettings: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var profiles: LocalProfiles
    let profile: UUID
    @State private var failedPreference = false
    private var snapshot: [String: Any] { store.autofillSettings(profile) }

    private func preference(_ title: String, key: String) -> some View {
        SettingsToggle(
            title,
            isOn: Binding(
                get: { profiles.autofill(profile, snapshot: snapshot)[key] as? Bool == true },
                set: { enabled in
                    failedPreference =
                        !store.profileVaultAvailable(profile)
                        || !profiles.setAutofill(profile, key: key, enabled: enabled, snapshot: snapshot)
                })
        )
        .disabled(!ProfileAutofillPreferences.allows(key, snapshot: snapshot))
    }

    @State private var entries: [ProfileEntry] = []
    @State private var removals: [VaultRemoval] = []
    @State private var choosingTransfer = false
    @State private var suggest = false
    @State private var importResult: String?
    @State private var operation: Task<Void, Never>?
    @State private var site = ""
    @State private var fields: [String: String] = [:]
    private enum Category { case login, address, card }
    @State private var category: Category = .login
    private var login: Bool { category == .login }
    @State private var problem: String?
    @State private var loadProblem: String?
    @State private var working = false
    @State private var expanded = false

    private let contactLabels = [
        "name": "Full name", "email": "Email", "tel": "Phone", "address-line1": "Street address",
        "address-line2": "Apartment or suite", "address-level2": "City", "address-level1": "State or region",
        "postal-code": "Postal code", "country": "Country code",
    ]

    var body: some View {
        SettingsGroup("Saved details") {
            Text(
                "Choose Autofill in Page Actions to use saved logins, addresses and cards. Save and Fill keeps a copy on this Mac."
            )
            .font(.caption).foregroundStyle(.secondary)
            let access = profiles.access(profile)
            SettingsToggle(
                "Share logins and cards in Page Actions",
                isOn: Binding(
                    get: { access != .off },
                    set: { failedPreference = !store.setSavedItemSharing($0, profile: profile) }))
            if access == .remembered {
                Text(
                    "Approval is remembered for all sites on this Mac in Spaces that share these details. Filling still requires authentication."
                )
                .font(.caption).foregroundStyle(.secondary)
                Button("Ask Every Time") {
                    failedPreference = !store.forgetLookupApproval(profile)
                }
            } else {
                Text(
                    access == .off
                        ? "Only addresses are available in Page Actions. Saved items and built-in suggestions are unchanged."
                        : "Autofill will ask before looking up logins and cards. You can remember approval on this Mac."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            preference("Sign in automatically with Page Actions", key: "automaticSignIn")
                .disabled(access == .off)
            Text(
                "After you choose a login and authenticate, submit the form when possible."
            )
            .font(.caption).foregroundStyle(.secondary)
            preference("Use cards in Page Actions", key: "fillPaymentMethods")
                .disabled(access == .off)
            Text("Turn on Fill payment methods, then select the card number field before choosing a card.")
                .font(.caption).foregroundStyle(.secondary)
            if failedPreference {
                Text("Couldn’t save autofill settings.").foregroundStyle(.secondary).font(.caption)
            }
            DisclosureGroup("Manage logins, addresses and cards", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 10) {
                    if !removals.isEmpty {
                        Text("Removal of the original will retry as you browse.").font(.caption)
                    }
                    ForEach(removals) { removal in
                        HStack {
                            Text("Removal pending · " + (removal.site ?? "Payment card")).font(.caption)
                            Spacer()
                            Button("Retry Removal") {
                                perform { try await store.retryRemoval(removal) }
                            }
                        }
                    }
                    ForEach(entries) { entry in
                        HStack {
                            Label(
                                entry.site ?? (entry.payment ? "Card" : "Address"),
                                systemImage: entry.payment
                                    ? "creditcard" : entry.site == nil ? "person.crop.rectangle" : "key")
                            Text(entry.label).foregroundStyle(.secondary).lineLimit(1)
                            if entry.link?.pending == true {
                                Text("Original update unconfirmed").font(.caption)
                            }
                            Spacer()
                            Button("Remove", role: .destructive) {
                                AvenPrompt(
                                    title: "Remove this saved entry?",
                                    message: removalMessage(entry),
                                    accept: "Remove", destructive: true
                                ).confirm {
                                    perform { try await store.removeEntry(entry, profile: profile) }
                                }
                            }
                        }
                    }
                    Divider()
                    Picker("Add", selection: $category) {
                        Text("Login").tag(Category.login)
                        Text("Address").tag(Category.address)
                        Text("Payment card").tag(Category.card)
                    }.pickerStyle(.segmented)
                    if login {
                        TextField("Website", text: $site, prompt: Text("example.com"))
                        TextField("Username", text: field("username"))
                        SecureField("Password", text: field("password"))
                    } else if category == .card {
                        TextField("Name on card", text: field("cc-name"))
                        SecureField("Card number", text: field("cc-number"))
                        HStack {
                            TextField("Month (MM)", text: field("cc-exp-month"))
                            TextField("Year (YYYY)", text: field("cc-exp-year"))
                        }
                        Text("Aven never saves the security code. Saving a card again updates its name and expiration.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(ProfileVault.contactKeys, id: \.self) { key in
                            TextField(contactLabels[key] ?? key, text: field(key))
                        }
                    }
                    if category != .address && store.canCreateSuggestion(profile) {
                        Toggle("Create a built-in suggestion for new items", isOn: $suggest).toggleStyle(.checkbox)
                        Text("If a copy is already connected, you’ll be asked separately before updating it.")
                            .font(.caption).foregroundStyle(.secondary)
                        if suggest {
                            Text(
                                "For a new item, authenticate to save a second copy on this Mac. Removing the item also removes its unchanged copy."
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button(login ? "Save Login" : category == .card ? "Save Card" : "Save Address") {
                        save()
                    }.disabled(!enabled)
                    DisclosureGroup("Import from a file") {
                        Button("Choose File…") { choosingTransfer = true }
                            .disabled(!store.profileVaultAvailable(profile))
                            .fileImporter(isPresented: $choosingTransfer, allowedContentTypes: transferTypes) {
                                result in
                                guard case .success(let file) = result else { return }
                                perform(importing: true) {
                                    let summary = try await store.importVaultFile(file, profile: profile)
                                    importResult = "Imported \(summary.imported). Skipped \(summary.skipped)."
                                }
                            }
                        Text(transferHelp).font(.caption).foregroundStyle(.secondary)
                        if let importResult { Text(importResult).font(.caption) }
                    }
                    if let problem { Text(problem).foregroundStyle(.secondary).font(.caption) }
                    if let loadProblem { Text(loadProblem).foregroundStyle(.secondary).font(.caption) }
                }
                .textFieldStyle(.roundedBorder)
                .disabled(working)
                .task(id: profiles.vaultRevision) { await reload() }
                .onDisappear {
                    operation?.cancel(); reset()
                }
            }
        }
        .onChange(of: category) { _, _ in reset() }
        .onChange(of: expanded) { _, open in if !open { reset() } }
    }

    private var transferTypes: [UTType] {
        if #available(macOS 26, *) { return [.commaSeparatedText, .json] }
        return [.commaSeparatedText]
    }

    private var transferHelp: String {
        if #available(macOS 26, *) {
            return
                "Choose a password CSV or one account in Apple credential exchange JSON. One authentication covers the file. Existing entries are kept. Imported items are saved separately."
        }
        return "Choose a password CSV. Existing entries are kept. Importing a file with cards requires macOS 26."
    }

    private func removalMessage(_ entry: ProfileEntry) -> String {
        guard let link = entry.link else {
            return "This removes the item from all Spaces that share these saved details."
        }
        if link.pending { return "Remove only this copy. The original item will stay saved." }
        return
            "Remove this item and its original on this Mac. If unavailable, removal retries as you browse. Newer copies are kept."
    }

    private var enabled: Bool {
        let policy = ProfileFillPolicy(profiles.autofill(profile, snapshot: snapshot))
        if category == .card { return policy.payments && ProfilePayment(cardFields) != nil }
        if login { return policy.saveLogins && ProfileSite.parse(site) != nil && fields["password"]?.isEmpty == false }
        return policy.contacts && ["name", "email", "tel", "address-line1"].contains { fields[$0]?.isEmpty == false }
    }

    private func reset() {
        fields = [:]
        suggest = false
        site = ""
        problem = nil
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 })
    }

    private var cardFields: [String: String] {
        fields.merging(["cc-name": ""]) { value, _ in value }
    }

    private func save() {
        let includeSuggestion = suggest
        if category == .card {
            let card = cardFields
            perform {
                try await store.savePayment(card, profile: profile, suggest: includeSuggestion)
                reset()
            }
            return
        }
        let address = login ? site : nil
        let values = fields
        let replace =
            login
            && entries.contains {
                $0.site == ProfileSite.parse(site) && $0.label.utf8.elementsEqual((fields["username"] ?? "").utf8)
            }
        let action = {
            perform {
                try await store.saveEntry(
                    profile: profile, site: address, fields: values, replace: replace, suggest: includeSuggestion)
                reset()
            }
        }
        if replace {
            AvenPrompt(
                title: "Replace saved password?",
                message: "This changes the saved password for this website and username.",
                accept: "Replace", destructive: true
            ).confirm(action: action)
        } else {
            action()
        }
    }

    private func perform(importing: Bool = false, _ operation: @escaping () async throws -> Void) {
        working = true
        problem = nil
        importResult = nil
        self.operation = Task {
            defer { working = false }
            do {
                try await operation()
                await reload()
            } catch ProfileVaultError.unconfirmedCopy {
                reset()
                await reload()
                problem =
                    "Saved for Page Actions. Couldn’t confirm another copy for built-in suggestions. An entry may already exist."
            } catch ProfileVaultError.unsynchronized {
                reset()
                await reload()
                problem = "Saved locally. Couldn’t confirm the change to the original."
            } catch ProfileRemovalError.changed {
                await reload()
                problem = "Removed. A newer copy was kept."
            } catch ProfileRemovalError.pending {
                await reload()
                problem = nil
            } catch {
                await reload()
                problem =
                    importing
                    ? "Import didn’t finish. Check the file format and your authorization."
                    : "Couldn’t finish the update. Check your saved details."
            }
        }
    }

    private func reload() async {
        do {
            let saved = try await store.profileEntries(profile)
            let waiting = try await store.pendingRemovals(profile)
            guard !Task.isCancelled else { return }
            entries = saved
            removals = waiting
            loadProblem = nil
        } catch {
            guard !Task.isCancelled else { return }
            entries = []
            removals = []
            loadProblem = "Couldn’t open saved details."
        }
    }
}
