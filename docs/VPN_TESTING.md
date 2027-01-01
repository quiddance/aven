# Space VPN regression fixtures

Aven requirement, 7 December 2026: test a small VPN with a private origin and a
public origin, VPN on/off, and both disconnected-traffic policies. Run browser
checks without visible windows or application activation, with disposable data.
Never restart or automate the user's current browser for these checks.

## Topology and scope

`network/vpn/internal/vpntest` implements one loopback TLS/CSTP gateway and a
userspace IP network. The private HTTP/HTTPS origin and DNS server listen only
inside that network at `10.98.0.1`; there is no host interface, route, port
forward, privileged service, or public deployment. The public origin also has
loopback HTTP/HTTPS listeners. Both origins count requests, including requests
whose response was subsequently discarded. The gateway refuses concurrent
clients because the fixture assigns a single test address.

The browser fixture uses Aven's real helper IPC, flow broker, OpenConnect
post-authentication tunnel, packet framing, DNS, sockets, TLS and route changes.
The `vpnfixtures` Go build tag supplies a loopback-only test trust anchor and a
dummy authenticated session. It **does not exercise corporate sign-in or MFA**.
The production helper cannot select that path through flags, configuration or
environment. `--fixture-version` succeeds only in a fixture binary.

| Space VPN | Tunnel | Disconnected policy | Public origin | Private origin |
| --- | --- | --- | --- | --- |
| Off | None | Either | Reachable directly | Unreachable |
| On | Connected, full routes | Either | Reachable through VPN | Reachable through VPN |
| On | Connected, split routes | Either | Reachable directly | Reachable through VPN |
| On | Disconnected | Block traffic | Blocked, zero requests | Blocked, zero requests |
| On | Disconnected | Allow normal internet | Reachable directly | Unreachable |

The runner executes the entire matrix with full routes and again with split
routes, each in a fresh browser profile. The split server advertises its private
subnet and resolves the public origin to its separate loopback listener. Origin
counters prove connected public traffic takes the expected route; successful
responses alone are insufficient. Full routing resolves both origins inside the
tunnel. The matrix checks both HTTP and HTTPS, a private HTTPS page, manual disconnect,
server-initiated tunnel loss, cancellation of an in-flight HTTPS response, and
turning VPN off again. While connected, it also opens sixteen auxiliary page
owners in the same Space, closes half during navigation, waits for the retained
pages to load, and checks a fresh tunneled request. This covers page creation
and connection bursts without displaying a Glance window or changing focus.
The packet-pump test deliberately fills a local datagram receive buffer, checks
that the tunnel survives, then drains it and verifies delivery and cancellation.
Go transport tests additionally exercise larger encrypted
responses, DNS failures, default UDP negotiation falling back to TLS, explicit
TLS-only mode, and existing IPv4/IPv6, broker and revocation cases. A temporary
transport interruption is distinct from a server termination: the former
retains the authenticated stack and existing/new HTTP connections after recovery;
the latter ends the session. A changed DNS configuration during recovery also
retires the old stack; the authenticated Go fixture also verifies retirement
when split routes change. Mixed TCP/UDP transport tests verify that ordinary
sockets close with their generation and full-tunnel failures never retry directly.
This fixture
does not emulate DTLS, every supported VPN protocol, corporate split DNS, a
system VPN, or hardware-protected Space unlock. Existing
`SpaceNetworkPolicyTests` and `SpaceVPNTests` cover locked-profile admission;
this browser matrix uses a regular Space protected by its VPN policy.

## Run locally

Use the existing inactive macOS staging slot and matching compiled Aven UI.
Preserve the current build and rollback. Compilation remains on the host and
uses the normal shared compiler coordination. Do not modify an active app.

1. Build the tagged helper and server into the reusable `.local/vpn-test` folder:

   ```sh
   mkdir -p .local/vpn-test
   CGO_CPPFLAGS=-I/opt/homebrew/include CGO_LDFLAGS=-L/opt/homebrew/lib \
     go build -C network/vpn -tags vpnfixtures -o ../../.local/vpn-test/aven-vpn ./cmd/aven-vpn
   go build -C network/vpn -tags vpnfixtures -o ../../.local/vpn-test/vpn-test-server ./cmd/vpn-test-server
   ```

2. Start the owned server once to emit `ca.pem`, then stop and await that exact
   process. In the inactive staging app, use `tools/vpn.py`'s
   `stage(app, binary=fixture_helper)` to bundle the helper and its licensed
   dependencies. Copy `ca.pem` to `Contents/Resources/VPNFixture/ca.pem`.
   Sign the changed VPN libraries, helper and app with the configured development
   identity using the existing `engine.sign_code`/`verify_signatures` helpers.
   Record this as a test-only candidate; never install or promote it as a normal
   build. Normal packaging calls `vpn.stage(app)` without a fixture binary.

3. Run the signed test app, passing its exact Chromium version:

   ```sh
   python3 tools/vpn_smoke.py /absolute/path/to/inactive/out/Aven.app 158.0.8127.18
   ```

The runner starts/stops its own server, checks the fixture helper and matching
certificate, refuses old UI builds and active apps before launching a browser,
and monitors window visibility and activation. It has no headed fallback. It
uses temporary profiles and workspace data, terminates only its owned process
group, waits for helper retirement, and writes `.local/vpn-test/routing-results.json`
for both routing modes, with the latest individual run in `result.json`,
and bounded current logs. If owned processes do not retire, their temporary
data is retained for inspection rather than removed while active.

## CI

`.github/workflows/vpn.yml` runs the tagged Go race tests and runner refusal
checks on changes. OpenConnect 9.21 is checked explicitly; a provider upgrade
must update the qualified dependency cohort rather than silently change it.

The same workflow is callable after an existing macOS packaging job. Supply
`fixture-artifact` and `chromium-version` to enable its browser job. The artifact
must contain `vpn-fixture.tar.gz`, holding `out/Aven.app`, sibling component
libraries and `fixture-revision.txt` containing the tested commit SHA. The app
must already be signed and prepared as above. The archive preserves executable
permissions and symlinks; the browser job verifies signatures before running.
There is currently no versioned macOS Chromium packaging workflow producing
that artifact in this checkout. Accordingly, transport CI is configured to run
automatically, while browser CI requires that signed build input. No hosted CI
run is claimed by local validation.

The browser job uses [download-artifact v8.0.2](https://github.com/actions/download-artifact/blob/9000827ccba6bdab643e8b6fd33ac0654aef8333/action.yml)
to fetch the named artifact from the calling workflow run. A digest mismatch
stops the job before the runtime tarball is unpacked. No cross-run token or
Actions read permission is needed. Reviewed 27 December 2026 against the
action manifest and GitHub's [runner reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).

## Provenance and investigation

Implementation is independently authored from the explicit Aven requirement,
Aven's existing transport/packaging code, Go's standard library HTTP/TLS test
servers and public OpenConnect 9.21 APIs. Reviewed upstream sources on
7 December 2026:
[packet adapter](https://gitlab.com/openconnect/openconnect/-/blob/v9.21/tun.c),
[library](https://gitlab.com/openconnect/openconnect/-/blob/v9.21/library.c), and
[public test server](https://gitlab.com/openconnect/openconnect/-/blob/v9.21/tests/fake-cisco-server.py).
No proprietary implementation research was used. This fixture is not a vendor
server implementation, full authentication emulator or release clearance.

The initial real HTTP/HTTPS matrix and Go race suite passed locally. Those
results did not reproduce the reported corporate VPN stall. A later user
observation also reproduces it with Aven's VPN disconnected and normal internet
allowed while a system VPN is active. The separate direct diagnostic
`--aven-smoke-vpn-direct-url=HTTPS_URL`, used only with the hidden VPN suite,
fetches that explicitly supplied URL with VPN off and in direct fallback. It
records status/error only, uses disposable data, and submits no credentials.
The standard loopback fixture URLs remain required for smoke initialization.


Final local fixture result: all twelve reported checks passed with the real
bundled OpenConnect helper, no visible windows and no activation. The Go race
suite and Python runner/packaging checks passed. Receipts are in
`.local/vpn-test/result.json` and `.local/vpn-connected/`.

After the recovery and credential-editor changes, the matrix passed again on
7 December 2026: twelve reported checks, zero exit, 6,263 visibility samples
with no visible window or activation. The same inactive staging slot was used
serially for the fixture, then restored to the production helper; its fixture
certificate was removed, signatures reverified and the production helper's
fixture flag rejected. The resulting normal build remains staged, awaiting the
user's restart instruction. The running browser, Via configuration and user
Keychain were not modified. The corporate VPN and DTLS remain unverified on
this successor; this local result does not resolve corporate public-site egress.

The separate corporate direct request reproduced the timeout. DNS returned the
correct private address; TCP did not complete. Read-only inspection then found
Aven explicitly excluded by the active Via profile. The old saved Aven build's
code-signing requirement validates both the current and diagnostic app, and
Via's application matcher applies that requirement to containing app bundles.
This explains why the system-VPN comparison bypasses Via for Aven while other
browsers work. The rule, running apps and VPN session were left unchanged.
This finding does not establish the cause of the original connected Space-VPN
failure. No fresh corporate authentication was attempted.

Server split-routing verification, 7 December 2026: both complete browser
matrices passed with the signed candidate and real OpenConnect helper, twelve
reported checks per mode. The observer recorded 517 samples with no visible
window or activation. Each mode made twelve public and four private probe
requests: eight public requests were direct in full mode (the off/disconnected
cases), versus all twelve in split mode. The runner asserts these counter
differences as well as each browser policy case. The race-enabled Go suite,
Go vet and nine runner/packaging checks also passed. Receipts are in
`.local/vpn-test/routing-results.json` and `.local/vpn-public/`.
The test helper and trust anchor were removed afterward, normal signatures
reverified, and the production helper rejected the fixture flag. The current
user browser and VPN were not restarted or modified. Talk on the actual
corporate server remains unverified until the updated app is used with a new
connection; no corporate route advertisement was captured.

Additional permitted investigation sources, 7 December 2026: the user's own
Via `Profile.swift`, `AppExclusions.swift`, `ApplicationMatcher.swift` and
`ProxyProvider.swift`; saved routing metadata only (no credentials); Aven's
native resolver/socket adapters; and the pinned official Chromium 158 source.
Apple's [local-network privacy definition](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
was reviewed to distinguish local-link restrictions from VPN routes. No routing
policy or OS privacy setting was bypassed or modified.

### Keep-alive qualification — 8 December 2026

The `vpnfixtures` gateway can now impose a data-idle timeout. Only tunneled IP
packets reset it; CSTP keep-alives do not. The race-enabled
`TestAuthenticatedTunnelKeepAlivePreventsIdleDisconnect` passed with real
OpenConnect: disabled sends no data and is disconnected; enabled sends exactly
two ping round trips at the production 30-second cadence and survives the
35-second idle limit. An explicit server logout still retires the helper.
The transport tests cover IPv4/IPv6 echo packets, exclusion-route isolation,
DNS target preference, gateway fallback, cancellation and stack retirement.
All Go packages passed with `-race -tags vpnfixtures`, and vet passed.

The hidden browser VPN matrix enables this option on its disposable connection,
so normal page routing, disconnected blocking and auxiliary-page lifetime tests
also exercise the new helper setup payload. Swift configuration and helper-IPC
checks cover old-file default-off, enabled persistence, transport revision and
explicit enabled/disabled delivery; the existing restored-session test retains
its no-auto-connect requirement. Editor rendering is checked offscreen in both
appearances. Task receipts: `.local/macos-vpn-keepalive/`. Browser and render
results are appended after completion. No live corporate server is qualified by
these local checks; its ICMP and timeout policy may differ.

Completion: 16 selected Swift tests, scoped lint/format and the signed release
build passed. Both full and split hidden browser matrices passed all 14 checks
on the final run, with 501 total visibility observations and no visible window
or activation. The first split run timed out on the existing auxiliary-page
readiness check while the VPN remained Connected; seven of nine private pages
reached the origin. Its logs/result are retained. The identical candidate passed
both matrices on retry without changing assertions or deadlines; the first
failure's cause is not established. Production helper/signatures were restored,
the fixture trust anchor removed, and owned test actors retired. The current
personal PID 68244 and its build/profile were unchanged. The update remains
staged; no corporate VPN, visible UI or personal relaunch was tested.

## Windows ARM64 helper — 17 December 2026

From `network/vpn` on macOS, use the repository's shared build lock and the pinned Go toolchain with the dependencies already cached. Use a separate fixed test slot for each architecture. For x64, set `arch=amd64` and use `../../.local/windows-amd64-space-vpn-route`. Run each set only in its matching guest.

```sh
(
  set -eu
  arch=arm64
  slot=../../.local/windows-space-vpn-route
  mkdir -p "$slot"
  for package in broker transport openconnect internal/helper; do
    output="$slot/aven-vpn-${package##*/}.test.exe"
    test ! -e "$output" && test ! -L "$output" || exit 1
    GOTOOLCHAIN=local GOPROXY=off GOOS=windows GOARCH="$arch" CGO_ENABLED=0 \
      go test -c -tags vpnfixtures -mod=readonly -trimpath -buildvcs=false \
      -o "$output" "./$package"
  done
)
```

Make the four outputs available to the disposable Windows session and compare each SHA-256 digest with the host copy before execution. Run each with `'-test.v' '-test.timeout=75s' '-test.count=3'`. Each helper child is an instance of the same test binary, with only synthetic sign-in data. The tests use the Windows pipe adapter, the shared broker, a pair of userspace interfaces and loopback listeners. No corporate gateway, personal credentials, browser profile, system route or system DNS setting is required.

The Windows 11 ARM64 run passed three consecutive iterations on 17 December. The [two-process checks](../network/vpn/internal/helper/channel_windows_test.go) used two Space UUIDs, identical interface addresses and the same generation number. Only the split Space reached the excluded TCP listener. The private TCP endpoint returned each Space's own marker. Stale generations failed. Retiring the split Space closed its direct and tunneled flows while the full Space continued exchanging data. A wrong Space closed the flow channel. One UDP binding sent tunneled, direct and tunneled packets in sequence. The synthetic resolver answered through the tunnel despite its explicit exclusion.

[Routing tests](../network/vpn/transport/routes_test.go) cover IPv4 and IPv6, equal and nested prefixes, an unavailable protected destination with a direct listener, unsupported address families and retirement. [DNS checks](../network/vpn/transport/stack_test.go) observed UDP and TCP retry on the virtual resolver across full, outside-include and explicitly excluded policies. [Packet checks](../network/vpn/openconnect/packets_windows_test.go) cover message boundaries and cancellation. An initial fixture treated stack shutdown before parent cancellation as a failure. The check now accepts the broker's explicit closed-stack result and still rejects unexpected transport failures.

Windows x64 was compile-only. The Mac host ran the tagged Go race suite and vet, including the existing authenticated OpenConnect split fixture. Its production helper refused startup without inherited channels. The Windows SDK used here had no OpenConnect provider library. Windows gateway authentication, route changes on actual reconnect, Chromium traffic attribution, disconnected blocking and release qualification remain open. A passing helper test cannot establish browser traffic protection.

**Provenance.** The user's 17 December request for split tunneling and F64/Q05 supplied the behavior. Implementation sources were Aven `7a6ddbc3`, its [server route policy](SPACE_VPN.md#server-split-routing--7-december-2026), local test gateway and packet stack, the installed OpenConnect 9.21 public header's Windows caller-supplied handle declaration, Go 1.27.3 and the pinned `golang.org/x/sys/windows` interfaces. Local logs and hashes are under `.local/windows-space-vpn-route/`. The test data channel uses Aven's own protocol. No proprietary implementation material or new dependency was used.

## QUI-132 recovery — 24 December 2026

The Windows worktree based on Aven `0cf922cf` held the uncommitted helper changes.
Recovery onto `4cc8b7df` preserved the move of the macOS setup tests into
[`internal/helper`](../network/vpn/internal/helper/session_test.go). All 22 changed
or added Go files matched the SHA-256 values in the 17 December qualification
record. The macOS command-line helper and Windows adapter use the same
[session implementation](../network/vpn/internal/helper/session.go).

On macOS ARM64, Go 1.27.3 verified the cached modules offline. The four packages
above passed untagged `go test -race -count=1` and `go vet`. Vet also covered
`cmd/aven-vpn`. The host cross-compiled all four Windows ARM64 test programs
with `vpnfixtures` and ran Windows-targeted vet. The recovery checks exclude
the tagged macOS gateway tests, x64, production sign-in, browser integration
and real network changes. Windows Connect remains unavailable.

Windows 11 ARM64 build 26300 verified all four SHA-256 digests and launched
each program from the host share with `-test.v -test.run=^Test -test.timeout=75s -test.count=3`.
The guest recorded 18 helper, 45 transport and 3 packet test passes. Space
isolation, split DNS and UDP, protected-address refusal, packet boundaries
and cancellation, and DNS over TCP retry each passed three times.

The standalone broker check covered compilation and launch only. Its
[descriptor tests](../network/vpn/broker/control_test.go) require Unix, and
the filter excluded the shared [`FuzzUDPRecords`](../network/vpn/broker/datagram_test.go)
seeds. The Windows [helper tests](../network/vpn/internal/helper/channel_windows_test.go)
exercised the shared broker through the pipe adapter. After the guest tests
exited, the host removed the four verified executables and kept the checksums
and test receipts.

## Advanced protection

Run the same signed hidden matrix with `AVEN_SMOKE_LORICA_VPN=control`, then `AVEN_SMOKE_LORICA_VPN=both`. The second launch sets the two advanced preferences in the temporary process. The loopback OpenConnect peer answers the private test name with a synthetic cross-site CNAME and a tunnel address. It never contacts the canonical host. The page checks WebGL 1 and 2 extension visibility and a green pixel, then requests a body and a redirect. Use an inline icon to keep the blocked count independent of favicon loading.

On 1 January 2027 the macOS Chromium 159.0.8154.113 candidate passed full and split routing, both disconnection policies and the ordinary auxiliary page and retirement checks. Each route saw two initial bodies and two redirects per mode. Two final requests arrived with protections off and zero with them on. Neither browser was visible or activated. The auxiliary page stress check intermittently missed loads while the VPN still reported connected, including with both protections off (QUI-679). Three subsequent paired matrices passed. These results cover Aven’s local tunnel peer. No corporate account or production VPN was used.

[The transport](../network/vpn/transport/aliases.go) observes a single lookup’s UDP answers only when requested. It checks question, identity, chain and returned addresses. Ambiguous, truncated, unsupported and TCP-only results keep ordinary address resolution. No alias cache or secondary resolver is introduced. The [browser broker](../platforms/macos/chromium/embedder/aven_network_browser.mm) rechecks the route and generation. Chromium receives at most eight names including the question. The Go parser is listed in the [VPN inventory](../network/vpn/THIRD_PARTY.md).
