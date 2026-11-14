#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobileLinkSettings: View {
        @ObservedObject var store: WebKitWorkspace
        @State private var problem: String?
        @State private var rulesPresented = false

        var body: some View {
            Form {
                Section("Glance") {
                    Picker("Archive inactive saved Glances", selection: pref(\.glanceArchiveHours)) {
                        Text("Never").tag(0)
                        Text("1 hour").tag(1)
                        Text("6 hours").tag(6)
                        Text("12 hours").tag(12)
                        Text("24 hours").tag(24)
                        Text("7 days").tag(168)
                        Text("30 days").tag(720)
                    }
                    Toggle("Option-Command click opens Glance", isOn: pref(\.glanceModifierClick))
                }
                Section("Quick View") {
                    Toggle("Shift-click previews links", isOn: pref(\.quickViewShiftClick))
                    Toggle("Preview new pages from pinned tabs", isOn: pref(\.quickViewPinnedLinks))
                }
                Section("Link Routing") {
                    Button("Traffic Control") { rulesPresented = true }
                }
            }
            .navigationTitle("Links")
            .sheet(isPresented: $rulesPresented) {
                MobileTrafficControl(store: store) { rulesPresented = false }
            }
            .modifier(MobileSettingsErrorAlert(problem: $problem))
        }

        private func pref<Value>(_ key: WritableKeyPath<BrowserPreferences, Value>) -> Binding<Value> {
            Binding(
                get: { store.preferences[keyPath: key] },
                set: { value in
                    do { try store.updateGeneralPreferences { $0[keyPath: key] = value } } catch {
                        problem = error.localizedDescription
                    }
                })
        }
    }

    private struct MobileTrafficControl: View {
        @ObservedObject var store: WebKitWorkspace
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var draft = TrafficRulesDraft()
        @State private var problem: String?
        let close: () -> Void

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        ForEach($draft.rules) { rule in
                            ruleView(rule)
                        }
                        Button("Add Rule", systemImage: "plus") {
                            draft.rules.append(TrafficRule(pattern: "", spaceID: store.space.id))
                        }
                    } header: {
                        Text("Rules")
                    } footer: {
                        Text("Aven uses the first enabled rule that matches.")
                    }
                    Section {
                        Picker("For all other links", selection: $draft.fallback) {
                            Text("Glance").tag("glance")
                            Text("Current Space").tag("current")
                            ForEach(store.workspace.spaces) { space in
                                Text(space.name).tag(space.id.uuidString)
                            }
                        }
                        TextField("Test a URL", text: $draft.testURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if let destination = draft.preview(in: store.workspace) {
                            LabeledContent("Opens in", value: destination)
                        }
                    }
                }
                .navigationTitle("Traffic Control")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save).disabled(!draft.isValid(in: store.workspace))
                    }
                }
                .onAppear { draft = TrafficRulesDraft(workspace: store.workspace, preferences: store.preferences) }
                .modifier(MobileSettingsErrorAlert(problem: $problem))
            }
        }

        private func ruleView(_ rule: Binding<TrafficRule>) -> some View {
            let id = rule.wrappedValue.id
            let index = draft.rules.firstIndex(where: { $0.id == id })
            return VStack(spacing: 4) {
                Toggle("Enabled", isOn: rule.enabled)
                Picker("Match", selection: rule.match) {
                    Text("Host").tag(TrafficMatch.host)
                    Text("URL contains").tag(TrafficMatch.contains)
                    Text("URL starts with").tag(TrafficMatch.prefix)
                    Text("URL equals").tag(TrafficMatch.equals)
                }
                TextField("Pattern", text: rule.pattern)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Space", selection: rule.spaceID) {
                    ForEach(store.workspace.spaces) { Text($0.name).tag($0.id) }
                }
                HStack {
                    Button("Move Rule Up", systemImage: "arrow.up") { move(id, by: -1) }
                        .disabled(index == nil || index == draft.rules.startIndex)
                    Button("Move Rule Down", systemImage: "arrow.down") { move(id, by: 1) }
                        .disabled(index == nil || index == draft.rules.indices.last)
                    Button("Remove Rule", systemImage: "trash", role: .destructive) {
                        draft.rules.removeAll { $0.id == id }
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
            }
        }

        private func move(_ id: UUID, by offset: Int) {
            withAnimation(reduceMotion ? nil : .default) { draft.move(id, by: offset) }
        }

        private func save() {
            do {
                try store.updateGeneralPreferences { draft.apply(to: &$0) }
                close()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
#endif
