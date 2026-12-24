# Per-Space VPN

Mac development integration, 27 November 2026. The signed development build
includes the routing backend and controls. The local browser fixture verifies
scoped direct/blocked behavior and connection retirement; this is not a
completed corporate VPN, protocol-interoperability or traffic-leak qualification.

## Shared implementation and Windows status, 15 December 2026

AvenCore owns connection types, HTTPS validation, transport revisions, helper configuration, credential scope, file validation, routing policy and generation transitions. Both clients use that library. The macOS coordinator now delegates save and removal to the same configuration methods used by Windows Settings. The Mac file adapter retains its observable error state. Keychain and authentication UI stay native.

The Go broker accepts an adapter-supplied stream per request. Aven checks the bounded request, generation, operation and concurrent flow limit. The Unix adapter still receives descriptors on the inherited control channel. The common packet pump takes a packet channel. Unix preserves packet boundaries and truncation handling with its domain socket. The Windows direct UDP adapter refuses unsupported nonzero traffic-class values. Cross-compiling these packages does not produce an OpenConnect client.

Windows **Privacy → Space VPN** lists saved connections and one Configure action per accessible Space. Add and Edit validate the draft through AvenCore without touching the file. Advanced contains keep-alive and TLS-only preferences. Done in Configure stores a connection and disconnected traffic choice for that Space. Windows saves only non-secret metadata and inactive choices in `space-vpn.json` beside the workspace. It cannot connect, block traffic on disconnect or protect a Space. Normal network access continues. Server authentication, helper transport and per-owner network-service routing still require Windows implementations. The macOS provider uses Security and CoreFoundation, inherited sockets and descriptor passing. The Chromium network-service changes are Mac-specific. No system proxy or machine-wide route is installed. Keep this item open until the Windows provider and browser both acknowledge the route and scoped traffic tests pass.

**Windows assignment update, 24 December 2026.** [Space Settings → Space VPN](UI_BEHAVIOR.md#space-vpn-in-windows-space-settings-24-december-2026) opens the same assignment controls as Privacy for the invoked Space. Both send the original selection and disconnected preference with the proposed choice and its transport revision. The [shared settings bridge](../core/Sources/AvenCoreDesktopBridge/DesktopIntegrations.swift) checks the target Space and profile and rechecks the saved values before writing. A second settings read cannot authorize an old draft to replace a newer assignment. No Windows provider, browser route or credential handling is enabled by this change.

Verification uses IntegrationSettingsTests, VPNConfigurationTests, VPNCredentialsTests and Go broker and transport checks. Corporate authentication and Windows tunnel behavior are unverified.

## Windows helper and split routing — 17 December 2026

The installed Windows browser still uses the normal network. Its VPN assignments are inactive. The [Windows helper checks](VPN_TESTING.md#windows-arm64-helper--17-december-2026) exercise the shared transport with a test provider. Windows still needs a production gateway provider, sign-in, and acknowledgement from Chromium for each Space before enabling Connect or disconnected blocking.

The Mac entry point and Windows helper adapter share [setup and authentication](../network/vpn/internal/helper/session.go) and [connection validation](../network/vpn/openconnect/config.go). A provider supplies the route table after authentication. Browser flow requests cannot choose their own routes. The most specific IP prefix wins, with ties going through the tunnel. In a family with includes, destinations outside those prefixes go direct. Without includes, traffic stays tunneled except for explicit exclusions. The VPN interface and supplied DNS servers always stay on the tunnel. An unsupported address family or failed tunneled connection cannot trigger a direct retry. This is IP split routing. Split-domain DNS remains unsupported.

A Windows helper serves a single Space and generation. Its [inherited channels](../network/vpn/internal/helper/channel_windows.go) accept connected pipe handles from the parent. The [packet channel](../network/vpn/openconnect/packets_windows.go) uses one message per IP packet. It leaves the machine's network configuration alone. The provider must retire the generation when its authenticated policy changes, as the existing Mac reconnect handler does. The Windows packet and control channels have been tested without linking a Windows OpenConnect library.

## Mac development integration

The helper, native TCP/UDP/resolver adapters, trusted browser broker, Mac
coordinator and UI are packaged in the signed Apple Silicon development app.
The full pinned Chromium build and scoped browser fixture pass. The app was
launched with the existing user profile and workspace; its restored window and
VPN control were observed. A helper's `transport-ready` event is never by
itself a connected state: native policy acknowledgement is also required.

The browser retains canonical profiles, cookies, storage and extension
execution. Trusted factories carry a stable page owner; moving a page changes
its route lease and retires old connections without reloading its document.
Downloads carry a durable Space owner. Shared workers, autonomous extensions
and native smart-feature readers use the profile background agreement policy.
The native patch covers frame/isolated-world/prefetch/worker loaders,
navigation, downloads, WebSocket, WebTransport and P2P ownership. Raw outbound
TCP/UDP uses the scoped transport; unsupported incoming TCP, multicast,
broadcast and address-sharing operations fail closed. The candidate suppresses
profile-wide preconnects, whose pools cannot be reused by page leases.

`VPNConfiguration.swift` stores local connection metadata and per-Space policy
in `vpn.json` beside the workspace, separately from workspace export. It never
stores login fields. Invalid settings are preserved and block browsing until
restored; a deleted connection leaves its enabled Spaces blocked.
`VPNCredentials.swift` stores both login fields in the Keychain item value and
matches connection UUID, exact gateway, protocol and realm. Passwords and
one-time challenges do not enter workspace JSON, process arguments or logs.
Authentication forms are bounded, reject stale replies, and suppress automatic
reuse after rejection or a credential attempt. Remembered credentials are
written only after the helper reaches its authenticated transport-ready state;
one-time challenges are not classified as stable passwords. SSO uses Apple's
`ASWebAuthenticationSession` as an
explicit authentication bootstrap outside the page tunnel.

`SpaceVPN.swift` starts an unprivileged helper per enabled accessible Space,
applies native routes before marking it connected, retires routes before
publishing configured direct fallback, and stops helpers on sleep, quit and
protected-profile lock. Waking reconciles enabled Spaces. Manual disconnect
stays disconnected until a new connect action. Switching the selected Space
never chooses the shared background carrier. `VPNSettings.swift` adds a
persistent bottom-right browser control, Space header indicator/context action,
connection editor and Privacy settings. The source uses Aven's shared popover,
button, symbol and settings components. Light/dark form renders, including
editor persistence failures, pass; an independent finish review resolved its
inline-error finding. Live control interaction is pending the Mac unlock.

The helper uses OpenConnect 9.21, an isolated gVisor IP stack, tunnel DNS and
inherited Unix descriptors. Protocol version 2 carries UDP TOS/ECN metadata;
no proxy listener, system routes or system DNS are installed. Browser-owned
flow anchors revoke delivered descriptors when a route changes. Native
adapters validate the response preamble before exposing application bytes,
reject stale leases and never substitute a host socket for a failed tunnel.

Verification includes 21 Go top-level tests plus fuzz groups/race/vet, native
OpenConnect descriptor ownership, 16 Chromium socket/state/resolver tests,
57 focused Swift checks (one existing skip), and 32 scoped Mac/tooling tests.
Coordinator tests cover ACK gating, blocked retirement before direct fallback,
tunneled DNS and stale flow rejection. The Aven-authored loopback browser
fixture verifies scoped native fetches, blocked navigation, frame/subresource/
dedicated-worker loading, WebSockets, and closing a live connection when a page
moves to a blocked Space without reloading the document. The server records no
blocked or unavailable-tunnel request. It does not exercise a successful real
VPN, QUIC/WebTransport/P2P interoperability or every extension API in a browser.

The final helper loads signed app-private libraries without Homebrew runtime
paths and rejects a missing inherited control channel. The full app and its
native dependencies pass signature verification. Initial staging omitted the
explicit adblock dylib; the first loader rejection was corrected. The next
fixture exposed an asynchronous callback capture lifetime crash; using owned
bound callback arguments fixed it, and the same browser regression now passes.
Lightweight failure identities/logs are retained. The user-owned Space/profile/
tab/folder/split structure and selection match the post-quit snapshot; automatic
live-folder items are compared separately.

No corporate endpoint, real login/Keychain record or system VPN configuration
has been accessed. Successful corporate authentication, a complete leak matrix,
VoiceOver and release/distribution clearance remain unverified. A broader tooling
run also encounters an unrelated Linux staging fixture missing its copied
protected-profile patch; the 32 scoped Mac/tooling checks pass. Existing unrelated
engine-tool import/exception lint findings were left unchanged. Current receipts,
fixture results and logs live in `.local/space-vpn/`; these are local engineering
evidence, not a release approval.

## Shared profile execution

The 27 November clarification keeps extension sessions, storage and sign-ins
owned by their browser profile. A tab, content script or popup with an explicit
Space follows that Space's network route. Autonomous profile-owned background
traffic has no single Space; it uses the VPN required by that profile's enabled
Space policies when those policies agree. Regular Spaces without VPN do not
require the shared background to use a direct route. This can route background
extension traffic through a VPN while another Space using the profile browses
directly; the eventual settings/status UI must explain that shared scope.

Different required VPN connections block shared background traffic. Missing
configuration also blocks rather than selecting another connection. If no
matching tunnel is available, direct fallback requires every applicable enabled
Space to permit it. A usable existing carrier is retained until it is retired;
changing the selected Space must not choose a different carrier. Locked or
unavailable profiles remain blocked independently of VPN settings. Mapped
profiles participate even before a mapped tab opens, while protected profiles
remain exclusive to their protected Space.

`SpaceNetworkPolicy.swift` models this selection and configuration-revision
checks. `NetworkRouteTransitions.swift` makes routes unavailable during native
socket/factory retirement and rejects stale retirement completions. The portable models are independently tested; Mac enforcement additionally
depends on the native adapters and browser integration. Policies are stored
locally outside Workspace. `SpaceNetworkPolicyTests` covers shared/mapped/private
profile cases, conflicting policies, fallback, stable carrier selection,
configuration changes and superseded transitions.

## Product requirements

- A Space owns its network policy independently of browser-profile selection.
  Every page in that Space follows it, including pages assigned to another
  profile by a domain rule.
- Each Space has an enable switch, a selected VPN connection profile, and a
  configurable disconnected-traffic policy. The user explicitly requested all
  three controls rather than one fixed fallback behavior.
- Offer **Block traffic until connected** as the safe initial choice and
  **Allow normal internet while disconnected** as an explicit alternative.
  The indicator must distinguish a working VPN from direct fallback. Missing,
  deleted or invalid connection configuration must require setup rather than
  silently selecting a different connection.
- VPN connection profiles live in Settings. The Space context menu provides
  configuration; the Space has a connection indicator. A connect/disconnect
  control remains available in browser chrome while browsing, including with
  the sidebar hidden. Reuse Aven's existing popover treatment.
- The selected connection applies to all of the Space's website traffic:
  navigations, subresources, iframes, hidden/background pages, workers,
  downloads, prefetches, DNS, WebSockets, WebTransport/QUIC, and WebRTC's
  TCP/UDP, STUN/TURN and address-discovery paths. IPv6 must never escape over
  the ordinary connection when the VPN supplies only IPv4.
- Changing the active Space must not reroute the previous Space's connections.
  Tabs moved between Spaces, Quick View, native-created pages and background
  smart-feature reads must retain or deliberately change an explicit owner.
- Reuse Via's public OpenConnect integration and credential-scoping ideas.
  Save both username and password in Aven's Keychain namespace. They must not
  appear in workspace/settings JSON, logs, process arguments or exports.
  Authentication cookies and one-time challenges remain transient.
- Include extension popups, background pages and extension service workers.
  The user explicitly confirmed everything, including extensions, and then
  rejected VPN-specific extension isolation. Keep their existing profile-owned
  execution, storage and sign-ins; private-profile isolation remains unchanged.
  Space-owned requests follow their origin Space, and shared background routing
  follows the agreement/conflict rules above. A page-only implementation does
  not satisfy this feature.

## Current source findings

The earlier Mac create-page bridge supplied a Chromium Profile without a Space
network owner. The candidate adds a trusted Space-aware entry point. Domain rules can change a tab's profile, and the same profile can be used
by several Spaces. A profile-wide VPN/proxy setting therefore cannot implement
the requested boundary.

The pinned Chromium NetworkContext owns networking with profile/partition
storage. Its trusted factory interfaces have some per-request network identity
and restriction mechanisms, but those are not an existing complete per-Space
VPN. The pinned POSIX TCP and UDP BindToNetwork implementations return an
unsupported result outside Android. WebRTC also has its own P2P socket-manager
entry point. Setting a factory target-network field alone is insufficient on
the Mac build.

Further source review found that HTTP socket-pool group IDs, HTTP stream keys,
SPDY session keys and QUIC session keys already include the trusted target
network. These are candidates for scoping routes while retaining one canonical
profile data owner; the review does not justify opening a second cookie database
writer. DNS, WebTransport/P2P, PAC/certificate fetches, native Aven requests and
background execution still need explicit coverage. Shared extension sessions
must retain profile data ownership while their network factories use the
profile-background route instead of whichever Space is currently selected.

Via authenticates as the user, verifies server trust, and pins the subsequent
tunnel to that authenticated endpoint. Its current tunnel then uses a helper
and vpnc-script to change system routes and DNS. Its transparent-proxy rules
match an application's process identity. Neither mechanism currently identifies
Aven Spaces. Reusing that tunnel startup unchanged would change other traffic.

Via's Credentials stores the password in Keychain and rejects a stored item
when its gateway/user/group/protocol/login scope no longer matches. Its current
profile metadata contains the username. Aven's requested behavior is stricter:
both login fields belong in the Keychain value, with public endpoint/protocol/
realm metadata defining when the saved record may be used.

## Required implementation boundary

The browser process must mint a trusted, stable Space network owner, separately
from the browser profile that supplies website data. Requests must inherit this
owner through page creation, profile remapping, workers, previews, downloads and
background tasks. Never derive it from whichever Space happens to be selected
when a callback completes. Unknown ownership must not become a direct route for
an enabled VPN Space.

Connection pools, DNS resolution, QUIC sessions and P2P sockets must be scoped
to the selected route and its generation. Before a policy switch is published
as effective, retire the old connection generation and reject late callbacks.
A previously opened direct socket must not survive a switch to VPN. A VPN
socket must not silently migrate to the ordinary interface after tunnel loss.
All reconnect and network-service-restart paths must restore this policy before
allowing traffic.

Keep browser-profile data semantics explicit. Isolating networking must not
silently replace a mapped profile with an empty cookie jar or concurrently open
the same profile databases from independent owners. Shared workers, service
workers and profile-owned background services need an unambiguous execution
owner; tagging only foreground navigation does not solve that problem.

OpenConnect supports a userspace packet interface. This is a candidate for
keeping the tunnel out of system-wide routes and DNS, paired with a complete
TCP/UDP transport broker. A local HTTP/SOCKS setting alone is not an accepted
backend. The transport prototype must establish actual IPv4/IPv6, DNS and UDP
coverage before the UI exposes a connected VPN state. A kernel-interface
alternative would also need explicit socket ownership and failure enforcement;
app-wide process matching alone is not sufficient.

VPN authentication/control traffic must be separate from Space website
traffic: establishing the gateway connection cannot depend on an already
connected tunnel. That exception must be confined to the trusted VPN helper
and its explicit authentication session, not offered as a browser-page bypass.
No certificate-verification bypass or unverified gateway credential reuse.

## Delivery gates

1. Prove a Space-owned TCP/UDP/DNS transport, including extension owners, using
   synthetic endpoints. Record protocol and platform limitations.
2. Carry trusted ownership through Chromium and every Aven page/preview/
   download/worker creation path, preserving the selected browser profile's
   data ownership. Add browser-level tests for shared-profile and mapped-profile
   cases before claiming isolation.
3. Implement VPN connection metadata, scoped Keychain login records, transient
   authentication and tunnel lifecycle. Do not import Via's saved profiles or
   credentials without a separate user request.
4. Implement enable/disable, connection selection, disconnected behavior and
   route-generation retirement. Handle tunnel/helper crash, failed auth,
   unavailable DNS, IPv4-only tunnels, sleep/wake and network changes.
5. Add Settings, context-menu configuration, Space status and the persistent
   browser control. Report connecting, connected, reconnecting, direct fallback,
   blocked, missing setup and authentication failures accurately. Keep focus,
   keyboard access and reduced motion consistent with existing controls.
6. Run independent traffic observation, not just model or UI tests. Include two
   Spaces sharing one browser profile on different routes; one VPN Space with
   mapped profiles; HTTP(S), DNS, WebSockets, QUIC/WebTransport, WebRTC, downloads,
   workers and background jobs. Inject connection loss, route switches and
   service restarts. Verify that other Spaces and applications are unaffected.

A connection indicator is a security claim. No enabled/connected product
surface should ship ahead of the corresponding network enforcement and these
coverage checks. No corporate VPN or user credentials have been tested.

## Sources and provenance

- Explicit Aven requirements in this chat, including the user's per-Space
  enable/profile/traffic-behavior clarification and rejection of VPN-specific
  extension isolation, 27 November 2026. The conservative shared-background
  agreement/conflict behavior is Aven's independently chosen routing policy.
- User-owned Via source: README.md; ViaCore/Credentials.swift and Profile.swift;
  ViaOpenConnect/OpenConnectSession.swift; ViaExclusions/ProxyProvider.swift.
  Read-only source review; no stored profiles or Keychain items were accessed.
  Source identities are retained in the task's private research receipt.
- Aven's own WebsiteProfile.swift and Mac create-page bridge in aven_engine.mm.
- Aven-authored Mac helper-client and standalone TCP-adapter fixtures, tested
  27 November 2026. The client uses public Darwin `socketpair`, `sendmsg`,
  `SCM_RIGHTS`, `posix_spawn` and process-exit APIs. The adapter uses the pinned
  Chromium `TransportClientSocket`, `SocketPosix`, `IOBuffer`, JSON parser,
  task runner and weak-callback APIs. No third-party application internals were
  consulted. Neither component is connected to live browsing yet.
- Licensed Chromium 158.0.8127.18, commit
  6449d9f9a6a906edff724b7b220199b3fde4615c: NetworkContext Mojo definitions,
  TCP/UDP POSIX binding implementations, and StoragePartitionImpl worker
  ownership. [Network service overview](https://chromium.googlesource.com/chromium/src/+/main/services/network/README.md)
  supplies public architectural context; the pinned local source is the
  implementation basis.
- [OpenConnect manual](https://www.infradead.org/openconnect/manual.html),
  authentication phases and userspace packet mode; installed public
  openconnect.h exposes setup_tun_script/setup_tun_fd. Read 27 November 2026.
- [Apple App Proxy Provider documentation](https://developer.apple.com/documentation/networkextension/neappproxyprovider)
  supplies platform context. Via's own source establishes how its current app
  exclusions use process audit tokens.
- Backend implementation sources and exact dependency identities are recorded in
  [the backend README](../network/vpn/README.md#implementation-provenance) and
  [dependency inventory](../network/vpn/THIRD_PARTY.md). Go module inputs are
  checksum-pinned; license texts are retained. The Mac credential actor follows
  Aven's existing actor/SecItem pattern, with Via's scope-validation concept.

These are requirements and source-backed design findings, not a completed
implementation, leak-test result, or release clearance. No proprietary
third-party implementation or binary-analysis material was used.

## UI refinement and user report — 29 November 2026

The user reports that their configured VPN worked on the first attempt. This is a user-reported connection result, not an independently observed gateway/protocol or leak qualification. No gateway address or credentials were retained for this work.

The Mac UI refinement uses Aven's own shared controls, licensed Phosphor glyphs and explicit user direction: a compact control next to page loading, with separate layout slots so the two cannot overlap. It replaces the expanding bottom-right label. The connection editor groups fields, labels the protocol explicitly and discloses TLS-only settings under Advanced. Routing, authentication and provider source/binaries are unchanged. New UI source/test and verification details are in UI_BEHAVIOR.md and `.local/space-vpn-ui/`; no proprietary research, third-party assets or new dependency was used. Full provider/interoperability/leak qualification and release clearance remain outside this visual change.


## Sign-in panel refinement — 29 November 2026

The Mac quick-control panel now puts connection selection and current authentication first. Its enable switch and connection menu replace the flat setup form; secondary traffic policy and shared-background details move into a collapsed Connection settings disclosure with the policy still visible in its summary. Authentication has one heading, a requesting gateway, consistently sized fields, readable errors, a compact Keychain preference and aligned native actions. No server instructions, trust checks, credential scopes or routing policy were removed or changed. The connection editor keeps its stable parent-owned presentation.

This change uses only Aven's own UI and the user's explicit feedback. Fourteen focused tests pass, including full composed sign-in layouts in both appearances using dummy data; no user credentials were copied into fixtures. Build and live receipts are in `.local/space-vpn-panel/`. Native inputs and the exact provider binary match the preceding working build. The user's earlier successful connection remains user-reported; protocol/leak qualification is not implied by this visual refinement.

The isolated CUA fixture passed menu selection, new/edit sheet lifetime, initial focus and Tab order, validation, metadata selection, settings disclosure and Escape cancellation. The existing user profile was then relaunched with matching workspace structure/selection and VPN configuration. The complete pending sign-in panel was visually checked in that restored window and left open; no credentials were submitted. VoiceOver and the complete protocol/leak matrix were not repeated.

## Disabled-Space controls and page admission — 1 December 2026

The page control now appears only for an enabled owning Space; Settings and the Space context menu still provide setup while off. New network pages wait for the native route acknowledgment before navigation, including direct pages in VPN-disabled Spaces. Page ownership is published before policy reconciliation, concurrent creations follow the newest acknowledgment, and failure, profile lock or shutdown closes pending pages. This uses the existing bridge and preserves tunnel/block/direct and shared background rules.

Twenty-four focused policy, coordinator, configuration and UI tests pass. In the signed browser, three fresh loopback pages and three fetches succeeded in the selected disabled Space while another Space remained VPN-enabled. The control was absent visually and in accessibility, the temporary tabs were closed, and original selection, sidebar preference and VPN configuration matched afterward. No authentication was submitted through computer control. The first restored page separately hit a Blink `AssertNodeClean` renderer assertion and recovered on reload; that cold-start failure is unresolved and is not evidence of a VPN-policy refusal. See `.local/macos-run/vpn-disabled-verification.json`. Corporate VPN interoperability/leak testing and VoiceOver were not repeated.


## Repeatable VPN fixture (7 December 2026)

The [macOS test VPN](VPN_TESTING.md) adds real post-authentication encrypted
transport and headless browser coverage for public/private HTTP and HTTPS,
on/off, both disconnected-traffic policies and in-flight revocation. It does
not require a server deployment, a privileged network interface or corporate
credentials. Fixture trust/authentication code is compiled only with
`vpnfixtures`; normal app packaging excludes it. The reported corporate stall
is not considered fixed by these passing tests. CI configuration and its signed
browser-artifact prerequisite are documented separately from local results.


## Recovery and credential workflow correction, 7 December 2026

Read-only monitoring confirmed repeated exits of the running Aven VPN helper;
the user reported that the same corporate connection remains stable in Via.
Corporate email succeeded in one interval. A later example.com success occurred
after that VPN helper had exited and does not establish tunneled public access.
The public-site failure and the exact cause of each live exit remain unproven.
No packet payloads, authentication secrets or user Keychain records were read.

The source exposed a reproducible recovery defect: its successful TCP reconnect
callback always closed the virtual network and cancelled OpenConnect, with only
one second allowed for retry. The loopback fixture reproduces that termination.
The correction uses OpenConnect's documented 300-second recovery window and
retains the authenticated virtual stack only with identical addresses, DNS and
MTU. The changed-configuration path still retires the generation; direct routing
is never used as a request-level fallback. Test-server transport interruption
and explicit server termination now have separate fixture operations.

Saving credentials is an explicit connection-editor setting, not a switch
presented during ordinary connection use. Existing Keychain consent is preserved
when decoding older connection metadata; new connections default to no saving.
Saved credentials submit automatically for the exact server/protocol/group;
missing fields or 2FA alone are shown. Rejected saved credentials direct users
to edit the connection. Editor credential changes preserve the stored scope,
and opting out removes the saved login. No secret is added to configuration
JSON or logs. Details are in UI_BEHAVIOR.md.

Implementation provenance: Aven's own session_darwin.go, VPNCredentials.swift,
SpaceVPN.swift, VPNSettings.swift and owned fixtures; Via's own
Sources/ViaOpenConnect/OpenConnectSession.swift; public
[OpenConnect API](https://gitlab.com/openconnect/openconnect/-/blob/v9.21/openconnect.h),
[9.21 source archive](https://www.infradead.org/openconnect/download/openconnect-9.21.tar.gz)
and [recovery documentation](https://www.infradead.org/openconnect/manual.html).
The archive was read in memory for protocol constants and reconnect semantics;
no proprietary third-party implementation material was used.

## Server split routing — 7 December 2026

The user reported stable Space VPN access to corporate email while public Talk
failed, and explicitly chose to follow the server's split routing. Source review
found that Aven ignored OpenConnect's split include/exclude lists and sent every
destination into the tunnel. The actual corporate route advertisement has not
been captured, so this source defect and the deterministic fixture do not yet
prove the cause of that live failure. Process-only monitoring observed the
reconnected helper; no secrets or payloads were inspected.

The Mac helper now imports bounded, validated static IP prefixes from the
authenticated server. Corporate destinations matching included routes use the
tunnel; destinations outside those routes, or covered by a more specific
exclusion, use the normal connection. No advertised includes means full tunneling
for that address family. Equal include/exclude prefixes conservatively use the
tunnel. Supplied VPN DNS and the virtual interface remain tunneled, and an
unsupported address family stays blocked. There is no retry directly after a
tunnel failure and no system route/DNS modification. Split-domain DNS remains
unsupported. Both TCP and per-datagram UDP route selection obey this policy.

All sockets, including ordinary sockets permitted by split routing, belong to
the Space's current generation and close when it retires. Recovery also compares
the route policy; a changed policy requires a new generation. Disconnected
Block traffic/Allow normal internet behavior is unchanged.

Implementation and provenance: `network/vpn/openconnect/session_darwin.go`,
`transport/routes.go`, `stack.go`, `udp.go` and `udp_direct.go`; Aven's existing
broker and independently authored tests. Permitted sources reviewed on this
date were installed OpenConnect 9.21's public header and licensed `vpnc-script`,
the official [routing documentation](https://www.infradead.org/openconnect/vpnc-script.html),
and the user's own Via `Scripts/vpnc_script.py`. No script implementation was
copied and no proprietary implementation research was used. Race-enabled Go
tests cover full/split TCP and UDP, route validation and revocation, and a real
OpenConnect split server. Browser verification and its limits are recorded in
[VPN testing](VPN_TESTING.md).


## Local packet congestion — 8 December 2026

A burst of page connections could exhaust Darwin's local Unix datagram receive
buffer and return `ENOBUFS`. The helper treated that temporary packet loss as a
fatal pump error, cancelling OpenConnect and ending every flow in the Space.
A hidden browser reproduction and a pressure test reproduce the failure without
corporate credentials. The pump now discards that packet and continues; Existing TCP
retransmission and UDP packet-loss behavior apply. All other write errors and
normal cancellation still retire the transport. Routing and fallback admission
are unchanged. Race tests, vet and the full/split hidden VPN matrix pass; this
is not a corporate-MFA or visible Glance presentation qualification. Provenance
is this user report, Aven's source and local macOS socket behavior on 8 December.

## Optional keep-alive — 8 December 2026

The Mac connection editor's Advanced section has an opt-in **Keep connection
alive** switch. A missing `keepAlive` field in older configuration means off;
the helper receives an explicit Boolean. Saving a changed value creates a new
transport revision, with the existing reconnect/sign-in behavior. Credentials,
startup manual-connect policy and disconnected-traffic policy are unchanged.

`transport.KeepAlive` sends an 8-byte ICMP echo immediately and every 30 seconds
through the connection's virtual IP stack. It chooses the first supplied DNS
address, falling back to OpenConnect's already-connected gateway address. No
host DNS lookup, host socket, subprocess, system route or public test service
is used. The packet is tunnel-only even under split routing. Both IP families
use gVisor's checksum/header generation. The generation's context and Stack
closure stop the loop; it is joined before the helper retires. Lost probes
are not treated as connection loss. Unsupported/unreachable probe addresses or
ICMP filtering can prevent this best-effort mechanism from being useful. It
cannot bypass explicit logout, mandatory sign-in or maximum session limits.

Provenance: the explicit user request and Aven-authored code; installed
OpenConnect 9.21 public `oc_ip_info.gateway_addr`/DNS fields and licensed gVisor
`tcpip.Endpoint` ICMP APIs, reviewed 8 December. The public timeout sources and
UI behavior are linked in [UI behavior](UI_BEHAVIOR.md#optional-vpn-keep-alive--8-december-2026).
No new dependency, proprietary research, or network permission was introduced.

### Shared library verification on 15 December 2026

The Mac helper built and rejected startup without its inherited control channel. The Go suite with the vpnfixtures tag and race detection passed including the authenticated OpenConnect loopback server. Go vet passed. The shared transport and broker libraries cross-compiled with CGO disabled for windows/arm64 and windows/amd64. The Windows ARM64 browser fixture saved and edited a connection, rejected an HTTP gateway, saved an inactive Space choice, reopened the application, read the saved name and removed the connection. No Windows tunnel was started or inferred from those results.
