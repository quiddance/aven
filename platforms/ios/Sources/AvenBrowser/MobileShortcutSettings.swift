#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobileShortcutSettings: View {
        @ObservedObject var store: WebKitWorkspace
        @State private var editing: MobileBrowserShortcut?

        private var visibleShortcuts: [MobileBrowserShortcut] {
            store.browserShortcuts.filter {
                $0.command != .focusBrowserToolbar || UIDevice.current.userInterfaceIdiom == .pad
            }
        }

        var body: some View {
            List {
                Section {
                    ForEach(visibleShortcuts) { shortcut in
                        if MobileBrowserShortcut.canCustomize(shortcut.command) {
                            Button {
                                editing = shortcut
                            } label: {
                                shortcutRow(shortcut)
                            }
                            .accessibilityIdentifier("shortcut-\(shortcut.command.rawValue)")
                        } else {
                            shortcutRow(shortcut)
                        }
                    }
                } footer: {
                    Text("System shortcuts for closing, Settings, Stop, and Find keep their standard bindings here.")
                }
            }
            .navigationTitle("Keyboard Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { shortcut in
                MobileShortcutEditor(store: store, shortcut: shortcut)
            }
        }

        private func shortcutRow(_ shortcut: MobileBrowserShortcut) -> some View {
            LabeledContent(shortcut.command.title, value: shortcut.keys)
                .foregroundStyle(.primary)
        }
    }

    private struct MobileShortcutEditor: View {
        @ObservedObject var store: WebKitWorkspace
        @Environment(\.dismiss) private var dismiss
        let shortcut: MobileBrowserShortcut
        @State private var modifiers: MobileBrowserShortcut.Modifiers
        @State private var key: String?
        @State private var problem: String?

        init(store: WebKitWorkspace, shortcut: MobileBrowserShortcut) {
            self.store = store
            self.shortcut = shortcut
            let modifiers =
                MobileBrowserShortcut.Modifiers.allCases.first { $0.flags == shortcut.binding?.modifiers }
                ?? .shiftCommand
            _modifiers = State(initialValue: modifiers)
            _key = State(
                initialValue: shortcut.binding.flatMap {
                    modifiers.flags == $0.modifiers && modifiers.keys.contains($0.key) ? $0.key : nil
                })
        }

        var body: some View {
            NavigationStack {
                Form {
                    LabeledContent("Current Shortcut", value: shortcut.keys)
                    Section {
                        Picker("Modifiers", selection: $modifiers) {
                            ForEach(MobileBrowserShortcut.Modifiers.allCases) { choice in
                                Text(choice.rawValue).tag(choice)
                            }
                        }
                        .accessibilityIdentifier("shortcut-modifiers")
                        Picker("Key", selection: $key) {
                            Text("Choose a key").tag(nil as String?)
                            ForEach(modifiers.keys, id: \.self) { letter in
                                Text(letter.uppercased()).tag(Optional(letter))
                            }
                        }
                        .accessibilityIdentifier("shortcut-key")
                    } footer: {
                        Text("Assign a letter with Shift and Command. You can add Option for more choices.")
                    }
                    .pickerStyle(.navigationLink)
                    .onChange(of: modifiers) { _, value in
                        if let key, !value.keys.contains(key) { self.key = nil }
                    }
                    Section {
                        Button("Disable Shortcut") { save(ShortcutOverride(binding: nil)) }
                            .disabled(shortcut.binding == nil)
                        Button("Restore Default") { save(nil) }
                            .disabled(store.workspace.mobileShortcutOverrides?[shortcut.command.rawValue] == nil)
                    }
                    if let problem {
                        Text(problem)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("shortcut-error")
                    }
                }
                .navigationTitle(shortcut.command.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if let key {
                                save(ShortcutOverride(binding: ShortcutBinding(key, modifiers: modifiers.flags)))
                            }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(key == nil)
                    }
                }
            }
        }

        private func save(_ value: ShortcutOverride?) {
            do {
                try store.updateBrowserShortcut(shortcut.command, override: value)
                dismiss()
            } catch ShortcutError.conflict(let command) {
                problem = "This shortcut is already assigned to \(command.title)."
            } catch ShortcutError.invalidBinding {
                problem = "Choose an available key and modifier combination."
            } catch {
                problem = error.localizedDescription
            }
        }
    }
#endif
