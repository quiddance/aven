import AvenCore
import AvenKit
import SwiftUI

struct BrowserImportReview: View {
    let importer: LocalBrowserImport
    let preview: BrowserImportPreview?
    let destination: String
    @Binding var checkedCategories: Set<LocalBrowserImport.Category>
    @Binding var checkedExtensions: Set<String>
    @Binding var extensionSettings: Bool
    @Binding var diaPins: Set<UUID>
    var diaProfiles: Binding<[UUID: String]> = .constant([:])
    var applying = false
    var cancelTitle = "Cancel"
    let onBack: () -> Void
    let onCancel: () -> Void
    let onImport: () -> Void
    @State private var allSpaces = false
    @State private var allExtensions = false
    @State private var categoryWidth: CGFloat = OnboardingView.windowSize.width - 56
    @AccessibilityFocusState private var headingFocused: Bool

    private var selection: BrowserImportSelection? {
        guard let preview else { return nil }
        return importer.selection(
            preview: preview, categories: checkedCategories, extensions: checkedExtensions,
            copySettings: extensionSettings, diaPins: diaPins, diaProfiles: diaProfiles.wrappedValue)
    }

    private var diaDestinations: DiaProfileReview.Destinations? {
        guard let selection else { return nil }
        return importer.chrome?.diaDestinations(
            selection.diaProfiles, categories: selection.categories, extensionIDs: selection.extensions)
    }

    var canImport: Bool {
        !applying && selection?.categories.isEmpty == false && diaDestinations?.exceedsLimit != true
    }

    var needsApproval: Bool { selection?.protectedCategories.isEmpty == false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Bring what matters.")
                    .font(OnboardingStyle.heading)
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($headingFocused)
                Text(
                    (preview?.createsProfiles ?? (importer.arc != nil || importer.chrome != nil || importer.zen != nil))
                        ? "From \(importer.name). New Spaces and profiles; your Aven data stays."
                        : "From \(importer.name) into \(destination) and its profile. Your Aven data stays."
                )
                .font(.system(size: 13)).foregroundStyle(OnboardingStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28).padding(.top, 25).padding(.bottom, 20)
            Divider()
            if let preview {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if needsApproval {
                            Label(
                                "You’ll review encrypted data before Aven asks for Keychain access.", avenSymbol: "lock"
                            )
                            .font(.system(size: 13, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        let categories = importer.categories.filter { $0 != .extensions }
                        if !categories.isEmpty {
                            LazyVGrid(
                                columns: Array(
                                    repeating: GridItem(.flexible(), spacing: 10, alignment: .topLeading),
                                    count: Self.categoryColumnCount(width: categoryWidth, items: categories.count)),
                                alignment: .leading, spacing: 10
                            ) {
                                ForEach(categories, id: \.self) { category in
                                    categoryTile(category, preview: preview)
                                }
                            }
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { categoryWidth = $0 }
                        }
                        if checkedCategories.contains(.spaces), !preview.spaces.isEmpty {
                            if let profiles = preview.diaProfileReview, let destinations = diaDestinations {
                                DiaProfilePicker(
                                    review: profiles, spaces: preview.spaces, selection: diaProfiles,
                                    pinCounts: preview.diaPinReview?.selectedCounts(diaPins) ?? [:],
                                    counts: spaceCounts, destinations: destinations)
                                if preview.skippedOrganizationItems > 0 {
                                    Text(
                                        "\(quantity(preview.skippedOrganizationItems, "unsupported source item")) won’t be included."
                                    )
                                    .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                                }
                            } else {
                                DisclosureGroup("Review Spaces (\(preview.spaces.count))") {
                                    spaceList(preview).padding(.top, 10)
                                }.font(.system(size: 12))
                            }
                            if let review = preview.diaPinReview {
                                DiaPinPicker(review: review, selection: $diaPins)
                            }
                        }
                        if importer.categories.contains(.extensions) {
                            if !categories.isEmpty { Divider() }
                            extensionSection(preview)
                        }
                        if importer.chrome?.isChrome == true, !preview.issues.isEmpty {
                            ForEach(Array(preview.issues.enumerated()), id: \.offset) { _, issue in
                                Label(issue, avenSymbol: "exclamationmark.triangle")
                                    .font(.system(size: 13)).foregroundStyle(OnboardingStyle.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else if !preview.issues.isEmpty {
                            DisclosureGroup("Import notes (\(preview.issues.count))") {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(preview.issues.enumerated()), id: \.offset) { _, issue in
                                        Text(issue).fixedSize(horizontal: false, vertical: true)
                                    }
                                }.padding(.top, 8)
                            }.font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                        }
                        if importer.zen != nil {
                            DisclosureGroup("About Zen profiles and passwords") {
                                Text(
                                    "Containers keep separate profiles. Shared bookmarks and history go into each source profile’s Default profile. To bring saved passwords, use a CSV export under Advanced on the source screen."
                                )
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                            }.font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28).padding(.vertical, 20)
                    .disabled(applying)
                }
                .frame(minHeight: 0, maxHeight: .infinity)
            } else {
                ProgressView("Preparing import preview…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 12) {
                Button("Back", action: onBack).keyboardShortcut(.cancelAction)
                Spacer()
                if applying {
                    ProgressView().controlSize(.small).accessibilityLabel("Importing browser data")
                }
                Button(cancelTitle, action: onCancel)
                Button(needsApproval ? "Continue" : "Import Data", action: onImport)
                    .onboardingPrimary()
                    .keyboardShortcut(.defaultAction).disabled(!canImport)
            }
            .onboardingButtons().disabled(applying).padding(.horizontal, 26).padding(.vertical, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onboardingSurface().onAppear { headingFocused = true }
    }

    private func selected(_ category: LocalBrowserImport.Category) -> Binding<Bool> {
        Binding(
            get: { checkedCategories.contains(category) },
            set: {
                if $0 { checkedCategories.insert(category) } else { checkedCategories.remove(category) }
            })
    }

    static func categoryColumnCount(width: CGFloat, items: Int) -> Int {
        max(1, min(3, items, Int((width + 10) / 234)))
    }

    private func categoryTile(_ category: LocalBrowserImport.Category, preview: BrowserImportPreview) -> some View {
        let title = category == .spaces ? "Spaces & tabs" : category.rawValue
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Image(avenSymbol: category.migrationSymbol, size: 15).foregroundStyle(OnboardingStyle.secondary)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
                Spacer(minLength: 0)
                Toggle(title, isOn: selected(category)).toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel("\(title), \(count(category, preview: preview))")
            }
            Text(count(category, preview: preview)).font(.system(size: 12, weight: .medium)).monospacedDigit()
            Text(detail(category, preview: preview)).font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .topLeading).frame(height: 116, alignment: .topLeading)
        .onboardingCheckboxTile(selected: checkedCategories.contains(category))
    }

    var eligibleExtensionIDs: Set<String> {
        preview?.eligibleExtensionIDs ?? []
    }

    var allExtensionsChecked: Bool {
        checkedCategories.contains(.extensions)
            && !eligibleExtensionIDs.isEmpty && eligibleExtensionIDs.isSubset(of: checkedExtensions)
    }

    func toggleAllExtensions() {
        guard !applying, !eligibleExtensionIDs.isEmpty else { return }
        if allExtensionsChecked {
            checkedExtensions.subtract(eligibleExtensionIDs)
        } else {
            checkedExtensions.formUnion(eligibleExtensionIDs)
            checkedCategories.insert(.extensions)
        }
    }

    private func extensionSection(_ preview: BrowserImportPreview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button("Extensions") { if !applying { selected(.extensions).wrappedValue.toggle() } }
                    .buttonStyle(.plain).font(.system(size: 14, weight: .semibold))
                    .focusable(false).accessibilityHidden(true)
                Button(allExtensionsChecked ? "Uncheck all" : "Check all", action: toggleAllExtensions)
                    .font(.system(size: 12)).disabled(eligibleExtensionIDs.isEmpty)
                    .accessibilityLabel(allExtensionsChecked ? "Uncheck all extensions" : "Check all extensions")
                Spacer(minLength: 0)
                Text(count(.extensions, preview: preview)).font(.system(size: 12))
                    .monospacedDigit().foregroundStyle(OnboardingStyle.secondary)
                Toggle("Extensions", isOn: selected(.extensions)).toggleStyle(.checkbox).labelsHidden()
            }
            if checkedCategories.contains(.extensions) { extensionList(preview) }
        }
    }

    private func count(_ category: LocalBrowserImport.Category, preview: BrowserImportPreview) -> String {
        switch category {
        case .spaces:
            let tabs = preview.spaces.reduce(0) { $0 + $1.tabs + $1.pins + $1.essentials }
            return "\(quantity(preview.spaces.count, "space")) · \(quantity(tabs, "tab"))"
        case .extensions:
            let eligible = preview.extensions.filter { $0.unavailableReason == nil }
            let selected = eligible.filter { checkedExtensions.contains($0.id) }.count
            return checkedCategories.contains(.extensions) ? "\(selected) selected" : "\(eligible.count) available"
        case .bookmarks:
            if let bookmarks = preview.bookmarks {
                return "\(quantity(bookmarks.pins, "pin")) · \(quantity(bookmarks.folders, "folder"))"
            }
            return "Count available during import"
        case .history, .passwords, .cookies:
            let count = preview.profiles[category]?.count ?? 0
            return "\(count) \(count == 1 ? "source profile" : "source profiles")"
        }
    }

    private func quantity(_ count: Int, _ noun: String) -> String {
        "\(count.formatted()) \(noun)\(count == 1 ? "" : "s")"
    }

    private func detail(_ category: LocalBrowserImport.Category, preview: BrowserImportPreview) -> String {
        switch category {
        case .bookmarks:
            if let stores = preview.bookmarks?.chromeStores, !stores.isEmpty {
                if stores.count > 1 { return "Local and account bookmarks." }
                return stores.contains(.account) ? "Account bookmarks." : "Local bookmarks."
            }
            return preview.bookmarks?.hasNestedFolders == true
                ? "Pins and nested folders."
                : "Saved links and folders."
        case .history:
            return "Your visited pages."
        case .passwords: return "Saved logins and passwords."
        case .cookies:
            return importer.arc != nil || importer.name == LocalBrowserImport.Source.dia.rawValue
                ? "Website data and sign-ins."
                : "Website data, including active sign-ins."
        case .spaces: return "Essentials, pins, folders and open tabs."
        case .extensions: return ""
        }
    }

    private func columns(_ count: Int) -> [GridItem] {
        count <= 2
            ? Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .topLeading), count: max(1, count))
            : [GridItem(.adaptive(minimum: 224), spacing: 10, alignment: .topLeading)]
    }

    private func spaceList(_ preview: BrowserImportPreview) -> some View {
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns(preview.spaces.count), alignment: .leading, spacing: 10) {
                ForEach(allSpaces ? preview.spaces : Array(preview.spaces.prefix(6))) { space in
                    HStack(alignment: .top, spacing: 10) {
                        SpaceIcon(symbol: space.symbol).font(.system(size: 17)).frame(width: 21, height: 20)
                            .foregroundStyle(OnboardingStyle.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(space.name).font(.system(size: 13, weight: .medium)).lineLimit(2).help(space.name)
                            Text(spaceCounts(space, additionalPins: 0)).font(.system(size: 12))
                                .foregroundStyle(OnboardingStyle.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if Set(preview.spaces.map(\.profileID)).count > 1 {
                                Text(space.profile).font(.system(size: 11)).foregroundStyle(OnboardingStyle.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(space.profile)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12).frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .topLeading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityElement(children: .combine)
                }
            }
            if preview.spaces.count > 6 {
                Button(allSpaces ? "Show fewer Spaces" : "Show all \(preview.spaces.count) Spaces") {
                    allSpaces.toggle()
                }
                .buttonStyle(.plain).foregroundStyle(.tint).font(.system(size: 12))
            }
            if preview.skippedOrganizationItems > 0 {
                Text("\(quantity(preview.skippedOrganizationItems, "unsupported source item")) won’t be included.")
                    .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
            }
        }
    }

    private func spaceCounts(_ space: BrowserImportPreview.Space, additionalPins: Int) -> String {
        var parts = [String]()
        let dia = preview?.diaProfileReview != nil
        if !dia || space.pins + additionalPins > 0 { parts.append(quantity(space.pins + additionalPins, "pin")) }
        if !dia || space.tabs > additionalPins || space.essentials + space.pins + space.folders + additionalPins == 0 {
            parts.append(quantity(space.tabs - additionalPins, "tab"))
        }
        if space.essentials > 0 { parts.insert(quantity(space.essentials, "essential"), at: 0) }
        if space.folders > 0 { parts.append(quantity(space.folders, "folder")) }
        return parts.joined(separator: " · ")
    }

    private func extensionList(_ preview: BrowserImportPreview) -> some View {
        let eligible = preview.extensions.filter { $0.unavailableReason == nil }
        let visible = allExtensions ? eligible : Array(eligible.prefix(9))
        let groups = Dictionary(grouping: visible, by: \.profileID)
        let unavailable = preview.extensions.filter { $0.unavailableReason != nil }
        return VStack(alignment: .leading, spacing: 12) {
            Text("You’ll approve permissions for each extension.")
                .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
            ForEach(groups.keys.sorted(), id: \.self) { id in
                let items = groups[id] ?? []
                if Set(eligible.map(\.profileID)).count > 1 {
                    Text(items.first?.profile ?? id).font(.system(size: 12, weight: .medium)).foregroundStyle(
                        .secondary)
                }
                LazyVGrid(columns: columns(items.count), alignment: .leading, spacing: 10) {
                    ForEach(items) { item in
                        let selection = Binding(
                            get: { checkedExtensions.contains(item.id) },
                            set: {
                                if $0 { checkedExtensions.insert(item.id) } else { checkedExtensions.remove(item.id) }
                            })
                        HStack(alignment: .top, spacing: 8) {
                            Button {
                                if !applying { selection.wrappedValue.toggle() }
                            } label: {
                                HStack(alignment: .top, spacing: 9) {
                                    Group {
                                        if let data = item.icon, let icon = NSImage(data: data) {
                                            Image(nsImage: icon).resizable().renderingMode(.original).scaledToFit()
                                        } else {
                                            Image(avenSymbol: "puzzlepiece.extension", size: 17)
                                                .foregroundStyle(OnboardingStyle.secondary)
                                        }
                                    }.frame(width: 20, height: 20).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(2).help(
                                            item.name)
                                        if item.disabled {
                                            Text("Keeps disabled").font(.system(size: 12)).foregroundStyle(
                                                OnboardingStyle.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).focusable(false).accessibilityHidden(true)
                            Toggle(item.name, isOn: selection).toggleStyle(.checkbox).labelsHidden()
                                .accessibilityHint(item.disabled ? "Keeps disabled" : "")
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .topLeading).frame(
                            height: 84, alignment: .topLeading
                        )
                        .onboardingCheckboxTile(selected: checkedExtensions.contains(item.id))
                    }
                }
            }
            if eligible.count > 9 {
                Button(allExtensions ? "Show fewer extensions" : "Show all \(eligible.count) extensions") {
                    allExtensions.toggle()
                }
                .buttonStyle(.plain).foregroundStyle(.tint).font(.system(size: 12))
            }
            if !unavailable.isEmpty {
                DisclosureGroup(
                    "\(unavailable.count) \(unavailable.count == 1 ? "extension can’t" : "extensions can’t") be migrated"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(unavailable) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).fontWeight(.medium)
                                Text(item.unavailableReason ?? "Unavailable")
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.top, 8)
                }.font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
            }
            if !eligible.isEmpty {
                DisclosureGroup(extensionSettings ? "Extension data · settings included" : "Extension data") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Copy extension settings", isOn: $extensionSettings)
                            .toggleStyle(.checkbox).font(.system(size: 13))
                        Text(
                            "Quit the source browser first. Local and sync settings may contain tokens or private data. Other databases, sign-ins and companion apps aren’t copied."
                        )
                        .font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, 8)
                }.font(.system(size: 12))
            }
        }
    }
}
