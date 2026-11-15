#if os(iOS)
    import SwiftUI
    import UniformTypeIdentifiers

    @available(iOS 18.4, *)
    struct MobileExtensionSettings: View {
        private struct Import: Identifiable {
            let id = UUID()
            let package: MobileExtensionPackage
            let profile: UUID
            let profileName: String
        }

        @ObservedObject var manager: MobileExtensions
        @ObservedObject var store: WebKitWorkspace
        let close: () -> Void
        @State private var profile: UUID?
        @State private var choosing = false
        @State private var incoming: Import?
        @State private var problem: String?
        @State private var work: Task<Void, Never>?

        private var profileID: UUID { profile ?? store.selectedPage?.profile ?? store.space.profileID }

        var body: some View {
            List {
                Section {
                    Picker("Profile", selection: $profile) {
                        ForEach(store.workspace.profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }
                    .accessibilityIdentifier("extension-profile")
                    .disabled(work != nil)
                }
                Section {
                    ForEach(manager.entries.filter { $0.profile == profileID }) { entry in
                        NavigationLink {
                            ExtensionDetails(manager: manager, id: entry.id, close: close)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(entry.name)
                                Text(status(for: entry)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if manager.storageAvailable {
                        Button("Import Styles Folder…") { choosing = true }.disabled(work != nil)
                    } else {
                        Text("Website Styles storage is unavailable.").foregroundStyle(.secondary)
                    }
                    if work != nil { ProgressView("Preparing styles…") }
                } footer: {
                    Text(
                        "Import compatible stylesheet folders for this profile. Websites can block styles and resource requests."
                    )
                }
            }
            .navigationTitle("Website Styles")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if profile == nil { profile = profileID } }
            .onDisappear { work?.cancel() }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder], onCompletion: readImport)
            .alert(
                "Install Styles?",
                isPresented: Binding(
                    get: { incoming != nil },
                    set: { if !$0 { incoming = nil } }
                ), presenting: incoming
            ) { draft in
                Button("Cancel", role: .cancel) {}
                Button("Install") { install(draft) }
            } message: { draft in
                Text(
                    verbatim:
                        "Install in the \(draft.profileName) profile? Styles start disabled with no website access.\n\nPackage name\n\(draft.package.name)"
                )
            }
            .extensionProblem($problem)
        }

        private func status(for entry: MobileExtensions.Entry) -> String {
            if manager.failures.contains(entry.id) { return "Unavailable" }
            if !entry.enabled { return "Off" }
            return entry.grants.isEmpty ? "No website access" : "On"
        }

        private func readImport(_ result: Result<URL, Error>) {
            guard let profile = store.workspace.profiles.first(where: { $0.id == profileID }), work == nil else {
                return
            }
            work = Task {
                defer { work = nil }
                do {
                    let package = try await MobileExtensionPackage.importFolder(result.get())
                    try Task.checkCancellation()
                    incoming = Import(package: package, profile: profile.id, profileName: profile.name)
                } catch is CancellationError {
                } catch {
                    problem = error.localizedDescription
                }
            }
        }

        private func install(_ draft: Import) {
            work = Task {
                defer { work = nil }
                do {
                    try await manager.install(draft.package, in: draft.profile) { [weak store] in
                        store?.isPrivate == false
                            && store?.workspace.profiles.contains { $0.id == draft.profile }
                                == true
                    }
                } catch is CancellationError {
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    @available(iOS 18.4, *)
    private struct ExtensionDetails: View {
        @ObservedObject var manager: MobileExtensions
        let id: UUID
        let close: () -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var authorizing: String?
        @State private var removing = false
        @State private var problem: String?

        var body: some View {
            if let entry = manager.entries.first(where: { $0.id == id }) {
                Form {
                    Section {
                        LabeledContent("Version", value: entry.version)
                        Toggle(
                            "Enable Styles",
                            isOn: Binding(
                                get: { entry.enabled },
                                set: { enabled in change { try manager.setEnabled(enabled, for: id) } })
                        ).disabled(manager.failures.contains(id))
                    }
                    Section("Website Access") {
                        ForEach(entry.patterns, id: \.self) { pattern in
                            Toggle(
                                isOn: Binding(
                                    get: { entry.grants.contains(pattern) },
                                    set: { allowed in
                                        if allowed {
                                            authorizing = pattern
                                        } else {
                                            change { try manager.setAccess(false, to: pattern, for: id) }
                                        }
                                    })
                            ) {
                                Text(verbatim: String(pattern.dropLast(2)))
                            }
                        }
                        .disabled(manager.failures.contains(id))
                    }
                    if manager.failures.contains(id) {
                        Text("These styles couldn’t be loaded. You can remove them and import the folder again.")
                    }
                    Section { Button("Remove Styles", role: .destructive) { removing = true } }
                }
                .navigationTitle(entry.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done", action: close).keyboardShortcut(.cancelAction)
                    }
                }
                .alert(
                    "Allow Website Access?",
                    isPresented: Binding(
                        get: { authorizing != nil },
                        set: { if !$0 { authorizing = nil } }
                    ), presenting: authorizing
                ) { pattern in
                    Button("Cancel", role: .cancel) {}
                    Button("Allow Access") { change { try manager.setAccess(true, to: pattern, for: id) } }
                } message: { pattern in
                    Text(
                        verbatim:
                            "Allow styles to change the appearance of pages at \(pattern.dropLast(2)) on any port? Styles can make network requests."
                    )
                }
                .alert("Remove Styles?", isPresented: $removing) {
                    Button("Cancel", role: .cancel) {}
                    Button("Remove Styles", role: .destructive) {
                        change {
                            try manager.remove(id)
                            dismiss()
                        }
                    }
                } message: {
                    Text("Its website permissions and the installed copy will be removed.")
                }
                .extensionProblem($problem)
            }
        }

        private func change(_ action: () throws -> Void) {
            do { try action() } catch { problem = error.localizedDescription }
        }
    }

    private extension View {
        func extensionProblem(_ problem: Binding<String?>) -> some View {
            alert(
                "Couldn’t Change Website Styles",
                isPresented: Binding(
                    get: { problem.wrappedValue != nil },
                    set: { if !$0 { problem.wrappedValue = nil } })
            ) {
            } message: {
                Text(problem.wrappedValue ?? "")
            }
        }
    }
#endif
