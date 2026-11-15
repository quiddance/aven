#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobileRecentTabs: View {
        @ObservedObject var store: WebKitWorkspace
        @Binding var snapshot: RecentTabs
        let select: (UUID) -> Void

        private var highlighted: UUID? { snapshot.choice(nil, in: store.workspace) }
        private var current: UUID? { store.space.selectedTabID }
        private var shortcutActionsBlocked: Bool {
            store.pendingWorkspaceChange != nil || store.workspaceChangeNotice != nil
        }

        var body: some View {
            let tabs = Dictionary(
                uniqueKeysWithValues: store.workspace.spaces.flatMap { space in
                    space.tabs.map { ($0.id, (tab: $0, space: space.name)) }
                })
            let entries = snapshot.ids.compactMap { tabs[$0] }
            NavigationStack {
                ScrollViewReader { proxy in
                    List {
                        ForEach(entries, id: \.tab.id) { entry in
                            row(entry.tab, in: entry.space).id(entry.tab.id)
                        }
                    }
                    .onChange(of: highlighted, initial: true) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .center) }
                    }
                    .onChange(of: entries.map(\.tab.id), initial: true) { _, _ in
                        snapshot.discardMissing(in: store.workspace)
                    }
                }
                .navigationTitle("Recent Tabs")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: cancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Open") { open(highlighted) }
                            .disabled(highlighted == nil)
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        moveButton(.previousRecentTab, icon: "chevron.up", title: "Previous Recent Tab")
                        moveButton(.recentTab, icon: "chevron.down", title: "Next Recent Tab")
                        Spacer()
                        if let id = highlighted, let tab = store.tab(id) { closeButton(tab) }
                    }
                }
            }
            .background { if !shortcutActionsBlocked { keyboardActions } }
            .modifier(WorkspaceChangeAlert(store: store, enabled: true))
            .interactiveDismissDisabled(shortcutActionsBlocked)
            .accessibilityAction(.escape, cancel)
        }

        private var keyboardActions: some View {
            VStack {
                Button("Dismiss Recent Tabs", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityHidden(true)
                Button("Open Highlighted Tab") { open(highlighted) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityHidden(true)
                ForEach(store.browserShortcuts.filter { $0.defersToNativeKeyboard }) { shortcut in
                    Button(shortcut.menuTitle) { move(shortcut.command) }
                        .keyboardShortcut(shortcut.binding?.keyboardShortcut)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 0, height: 0)
            .clipped()
            .accessibilityHidden(true)
        }

        private func row(_ tab: AvenTab, in space: String) -> some View {
            Button {
                open(tab.id)
            } label: {
                HStack(spacing: 12) {
                    MobileTabIcon(tab: tab, size: 20).frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tab.displayTitle).lineLimit(2)
                        Text(space).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if tab.id == current {
                        Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.displayTitle)
            .accessibilityValue(tab.id == current ? "\(space), Current Tab" : space)
            .accessibilityAddTraits(tab.id == highlighted ? .isSelected : [])
            .accessibilityIdentifier("recent-tab-\(tab.id.uuidString)")
            .listRowBackground(tab.id == highlighted ? Color.primary.opacity(0.10) : nil)
            .swipeActions(allowsFullSwipe: false) { closeButton(tab) }
        }

        private func moveButton(_ command: BrowserCommand, icon: String, title: String) -> some View {
            Button(title, systemImage: icon) { move(command) }
                .labelStyle(.iconOnly)
                .disabled(snapshot.ids.count < 2)
        }

        private func move(_ command: BrowserCommand) {
            guard !shortcutActionsBlocked, snapshot.ids.count > 1 else { return }
            snapshot.advance(in: store.workspace, selected: current, backward: command == .previousRecentTab)
        }

        private func cancel() {
            if !shortcutActionsBlocked { snapshot = RecentTabs() }
        }

        private func closeButton(_ tab: AvenTab) -> some View {
            Button(tab.pinned ? "Reset Pin" : "Close Tab", systemImage: "xmark", role: .destructive) {
                guard !shortcutActionsBlocked, snapshot.choice(tab.id, in: store.workspace) != nil else { return }
                store.close(tab.id) { _ = snapshot.remove(tab.id) }
            }
            .accessibilityHint("Acts on \(tab.displayTitle)")
        }

        private func open(_ id: UUID?) {
            guard !shortcutActionsBlocked, let id, snapshot.choice(id, in: store.workspace) != nil else { return }
            select(id)
        }
    }
#endif
