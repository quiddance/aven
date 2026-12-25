import AvenCore
import AvenKit
import SwiftUI

struct StreamingSettings: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var profiles: LocalProfiles
    let profile: UUID
    @State private var input = ""
    private var rules: StreamingRules { profiles.rules(profile) }
    private var parsed: String? { StreamingRules.parse(input) }

    var body: some View {
        if store.canConfigureStreaming(profile) {
            SettingsGroup("Streaming playback") {
                SettingsToggle(
                    "Suggest WebKit on known video players",
                    isOn: Binding(
                        get: { rules.suggestPlayback }, set: { value in change { $0.suggestPlayback = value } }))
                Text(
                    "Opening a site in WebKit shares compatible sign-in cookies and sign-outs with Chromium on this Mac. Some sites require separate sign-in and sign-out. Use Autofill in Page Actions for matching logins. Chromium extensions and content blocking don’t carry over."
                )
                .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("Suggested sites") {
                    Text(
                        "Aven suggests WebKit only on likely player pages at these sites, once per service until you quit. Switch manually in Page Actions on other sites."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(StreamingRules.suggestions, id: \.self) { host in
                        HStack {
                            Text(host)
                            Spacer()
                            Button("Always use WebKit") { change { $0.add(host) } }
                                .disabled(rules.automatic.contains(host) || rules.automatic.count >= 100)
                                .accessibilityLabel("Always use WebKit for \(host)")
                        }
                    }
                }
                Divider()
                Text("Always open in WebKit").fontWeight(.medium)
                Text(
                    "Use the exact HTTPS host, including www if needed. Applies to new visits on this Mac. Tabs, pins and Essentials can use WebKit when the profile allows normal internet. Private windows and protected Spaces use Chromium."
                )
                .font(.caption).foregroundStyle(.secondary)
                ForEach(rules.automatic, id: \.self) { host in
                    HStack {
                        Text(host).lineLimit(1).truncationMode(.middle).help(host)
                        Spacer()
                        Button("Remove") { change { $0.remove(host) } }
                            .accessibilityLabel("Remove \(host) from automatic playback")
                    }
                }
                HStack {
                    TextField("video.example.com", text: $input)
                        .accessibilityLabel("Streaming website").onSubmit(add)
                    Button("Add Site", action: add).disabled(!canAdd)
                }
                if rules.automatic.count >= 100 {
                    Text("Remove a site to add another.").font(.caption)
                } else if !input.isEmpty && !canAdd {
                    Text(parsed == nil ? "Enter an HTTPS host without a path or port." : "This site is already listed.")
                        .font(.caption)
                }
                if !profiles.signedOutSites(profile).isEmpty {
                    Text(
                        "After sign-out, Aven blocks late cookie updates. Allow a new sign-in before logging in again."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(profiles.signedOutSites(profile), id: \.self) { host in
                        HStack {
                            Text(host).lineLimit(1).truncationMode(.middle).help(host)
                            Spacer()
                            Button("Allow New Sign-In") { store.allowNewSignIn(profile, host: host) }
                                .accessibilityLabel("Allow new sign-in for \(host)")
                        }
                    }
                }
                if profiles.hasData(profile) {
                    Divider()
                    if profiles.removalTarget(profile) == .webKit {
                        Text("WebKit data removal is incomplete. Clear the data again to resume playback.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Clear WebKit Site Data…") {
                        AvenPrompt(
                            title: "Clear WebKit site data?",
                            message:
                                "This removes WebKit data and stops sharing until the next playback visit. Chromium sign-ins and your site list stay intact.",
                            accept: "Clear Data", destructive: true
                        ).confirm {
                            Task { await store.clearPlaybackData(profile) }
                        }
                    }.disabled(
                        profiles.clearing.contains(profile)
                            || profiles.removalTarget(profile).map { $0 != .webKit } == true)
                }
                ForEach(profiles.pausedSites(profile), id: \.self) { host in
                    Text("Sign-in sharing paused for \(host). Check both accounts or clear WebKit site data.")
                        .font(.caption).foregroundStyle(.red)
                }
                if let failure = profiles.failure { Text(failure).font(.caption).foregroundStyle(.red) }
            }
        }
    }

    private var canAdd: Bool {
        guard let parsed else { return false }
        return !rules.automatic.contains(parsed) && rules.automatic.count < 100
    }

    private func add() {
        guard canAdd else { return }
        change { $0.add(input) }
        if profiles.failure == nil { input = "" }
    }

    private func change(_ update: (inout StreamingRules) -> Void) {
        guard store.canConfigureStreaming(profile) else { return }
        var next = rules
        update(&next)
        profiles.set(next, for: profile)
    }
}

/// Lives outside the sidebar so an eligible page can reveal the hidden address control.
struct PlaybackSuggestionObserver: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var profiles: LocalProfiles
    @ObservedObject var vpn: SpaceVPN
    @Binding var prompt: PlaybackOption?
    let available: Bool
    let popoverPresented: Bool
    let present: (PlaybackOption) -> Void
    @State private var keyWindow = false

    private struct Input: Equatable {
        let current: PlaybackOption?
        let prompt: PlaybackOption?
        let available: Bool
        let busy: Bool
    }

    var body: some View {
        let tab = store.selectedTab?.id
        let input = Input(
            current: tab.flatMap(store.playbackOption), prompt: prompt,
            available: keyWindow && available, busy: popoverPresented)
        PopoverWindowActivity(isKey: $keyWindow)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: input) {
                guard !Task.isCancelled else { return }
                if let request = input.prompt {
                    guard input.available, store.canSwitch(request) else {
                        if prompt == request { prompt = nil }
                        return
                    }
                    return
                }
                guard input.available, !input.busy, let option = input.current,
                    option.suggested, option.restriction == nil
                else { return }
                // Let transient loads, redirects and other anchored controls settle first.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, prompt == nil, store.canSwitch(option),
                    store.playbackOption(option.tab)?.suggested == true
                else { return }
                present(option)
            }
    }
}

@MainActor
private extension PlaybackOption {
    func networkMessage(_ reason: SpaceNetworkPolicy.DirectRouteRestriction, in store: AvenStore) -> String {
        func space(_ id: UUID?) -> String {
            guard let id, let current = store.workspace.spaces.first(where: { $0.id == id }),
                current.protection == nil
            else { return "a Space using this profile" }
            return "“\(current.name)”"
        }
        switch reason {
        case .configuration: return "Aven couldn’t read Space VPN settings. Check them before using WebKit."
        case .changing(let id): return "Wait for the VPN connection in \(space(id)) to finish changing."
        case .tunnel(let id): return "WebKit can’t use the active VPN in \(space(id))."
        case .blocked(.missingConnection, let id): return "Space VPN in \(space(id)) needs a valid connection."
        case .blocked(.disconnected, let id):
            return "VPN is disconnected in \(space(id)). Its settings block normal internet for this profile."
        case .blocked(.conflictingVPNs, _): return "Spaces using this profile require different VPN connections."
        case .blocked(.invalidTransport, let id): return "Aven couldn’t verify the VPN connection in \(space(id))."
        case .blocked(.inaccessibleProfile, _): return "The network route for this profile is unavailable."
        }
    }

    func explanation(in store: AvenStore) -> String? {
        switch restriction {
        case .loading: "Waiting for the page to finish loading."
        case .network(let reason): networkMessage(reason, in: store)
        case .tab: "Open this site in a regular tab in its assigned profile."
        case .storage: "Finish clearing this profile’s site data before using WebKit."
        case .unavailable: "WebKit playback is unavailable in this browser."
        case nil: nil
        }
    }
}

struct PlaybackMenu: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var profiles: LocalProfiles
    @ObservedObject var vpn: SpaceVPN
    let tab: UUID
    let dismiss: () -> Void
    let confirm: (PlaybackOption) -> Void
    private struct Context: Hashable {
        let tab: UUID
        let profile: UUID
        let host: String
        let webKit: Bool
    }

    private func isCurrent(_ context: Context) -> Bool {
        context.webKit && store.selectedTab?.id == context.tab
            && store.profile(forTab: context.tab) == context.profile
            && store.playbackHost(context.tab) == context.host
    }

    var body: some View {
        let host = store.playbackHost(tab)
        let option = store.playbackOption(tab)
        if let site = host ?? option?.host, let profile = store.profile(forTab: tab) {
            let context = Context(tab: tab, profile: profile, host: site, webKit: host != nil)
            let original = context.webKit ? store.playbackOriginal(tab) : nil
            PlaybackControls(
                webKit: context.webKit,
                restriction: option?.explanation(in: store),
                coverage: store.playbackCoverage(tab),
                canAutofill: context.webKit && store.fillTarget != nil,
                canReopen: original != nil,
                signedOut: context.webKit && profiles.signedOutSites(profile).contains(site),
                switchEngine: {
                    if let option {
                        confirm(option)
                    } else if isCurrent(context) {
                        dismiss()
                        store.returnToChromium(tab)
                    }
                },
                reopen: {
                    guard let original, isCurrent(context), store.playbackOriginal(tab) == original else { return }
                    dismiss()
                    store.reopenPlaybackOriginal(tab, url: original)
                },
                allowSignIn: {
                    guard isCurrent(context) else { return }
                    store.allowNewSignIn(profile, host: site)
                }
            )
            .id(context)
        }
    }
}

struct PlaybackControls: View {
    @State var expanded = false
    let webKit: Bool
    let restriction: String?
    let coverage: ProfileCookieSession.Coverage?
    let canAutofill: Bool
    let canReopen: Bool
    let signedOut: Bool
    let switchEngine: () -> Void
    let reopen: () -> Void
    let allowSignIn: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summary: String {
        if signedOut { return "WebKit sign-in sharing is paused." }
        return webKit ? "Using WebKit for protected video." : "Using Chromium for regular browsing."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(avenSymbol: "play.circle.fill", size: 15).frame(width: 20).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Video playback")
                        if !expanded { caption(summary) }
                    }
                    Spacer(minLength: 0)
                    Image(avenSymbol: "chevron.right", size: 10, weight: .semibold)
                        .foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(.horizontal, 6).padding(.vertical, 5).frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Video playback")
            .accessibilityValue(summary)
            .accessibilityHint(expanded ? "Hide playback options" : "Show playback options")

            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    choice("Chromium", detail: "Standard browsing with extensions", selected: !webKit)
                    choice("WebKit", detail: "For sites that use protected video", selected: webKit)
                }
                .padding(3)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                if let restriction {
                    caption(restriction).padding(.horizontal, 6)
                } else if webKit {
                    recovery
                }
            }
        }
        .buttonStyle(AvenButtonStyle(layout: .row))
    }

    private func choice(_ title: String, detail: String, selected: Bool) -> some View {
        Button {
            guard !selected, restriction == nil else { return }
            switchEngine()
        } label: {
            HStack(spacing: 8) {
                Image(avenSymbol: "checkmark", size: 12, weight: .semibold)
                    .frame(width: 16).opacity(selected ? 1 : 0).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(selected ? .medium : .regular)
                    caption(detail)
                }
                Spacer(minLength: 0)
            }
            .padding(7).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(selected || restriction != nil)
    }

    @ViewBuilder private var recovery: some View {
        VStack(alignment: .leading, spacing: 6) {
            if signedOut {
                caption("Aven paused sign-in sharing after sign-out.")
                Button("Allow New Sign-In", action: allowSignIn)
            } else if let coverage, coverage != .matched {
                caption(
                    canAutofill
                        ? "You may need to sign in again. You can use Autofill below."
                        : "This site may ask you to sign in again.")
            }
            if canReopen {
                Button("Open starting page in Chromium", action: reopen)
                    .help("Go back to the page you were on before switching to WebKit")
            }
        }
        .padding(.horizontal, 6).padding(.top, 4)
        .buttonStyle(.link).font(.system(size: 12))
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct PlaybackConfirmation: View {
    let host: String
    let enabled: Bool
    let dismiss: () -> Void
    let accept: () -> Void
    @Environment(\.avenPopoverSizeLimit) private var limit
    @State private var height: CGFloat = 240

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label("Try WebKit for video playback?", avenSymbol: "play.circle.fill")
                    .labelStyle(.titleAndIcon).font(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: host).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                Text(
                    "WebKit can play some protected videos that Chromium can’t. This tab will reload without extensions or blocking rules."
                )
                Text(
                    "Aven shares compatible cookies and sign-outs for this site within this profile on this Mac. You may need to sign in again."
                )
                .foregroundStyle(.secondary)
                HStack {
                    Spacer(minLength: 0)
                    Button("Cancel", action: dismiss)
                    Button("Use WebKit", action: accept)
                        .fontWeight(.medium)
                        .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        .disabled(!enabled)
                }
                .buttonStyle(AvenButtonStyle())
            }
            .font(.system(size: 13))
            .padding(14)
            .frame(width: 304, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0.rounded(.up) }
        }
        .defaultScrollAnchor(.top)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 304, height: min(height, limit.height))
    }
}
