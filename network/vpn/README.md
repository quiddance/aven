# Space VPN transport

macOS development integration, updated 7 December 2026. Aven routes Space-owned
requests through this helper and its native socket adapters. The browser publishes
Connected only after installing the corresponding network policy. A helper
`transport-ready` event alone is not an app-level connected VPN. See
[Space VPN](../../docs/SPACE_VPN.md) and the
[small VPN test fixture](../../docs/VPN_TESTING.md) for scope and current evidence.

The helper uses OpenConnect's caller-supplied packet descriptor and gVisor's
userspace TCP/UDP stack. It opens no kernel TUN device, runs no route/DNS script,
and exposes no localhost proxy listener. Each process owns one Space and one
connection generation. Different processes can use identical tunnel addresses.
Website TLS stays with the browser; the helper forwards its TCP bytes.

## Browser protocol

On macOS launch with two inherited **Unix stream socket pairs**, marked close-on-exec
after adoption. Keep both parent ends in the trusted browser process:

- **FD 3:** setup, authentication and status. Send a four-byte big-endian JSON
  length, followed by the version-2 [`setup`](internal/helper/session.go). It includes a Space
  UUID, nonzero generation and public gateway/protocol configuration. Username,
  password, gateway cookies and one-time answers are not setup fields.
- Authentication events have an ID and generation. The browser returns an
  accepted/cancelled reply with the same ID and the requested field values. The
  native browser must scope Keychain autofill to the exact connection and
  gateway/protocol/realm, check the authentication event's actual origin, and
  show challenges in Aven. External-browser authentication is an explicit
  HTTPS event; the helper does not execute a browser command itself.
- **FD 4:** flow requests. Send one version byte with exactly one stream FD in
  `SCM_RIGHTS`, then a four-byte length and the JSON `broker.Request`. The helper
  rejects the wrong generation. Do not pass this control FD to a renderer or
  utility process. The browser can give the sandboxed network service only the
  per-flow data end. Darwin does not support Unix `SOCK_SEQPACKET`; the marker
  is received separately from the length-framed payload.
- A data stream starts with a length-framed `broker.Response`. TCP then carries
  raw bytes. UDP uses the documented bounded address/payload records in
  `broker/control.go`, including an unconnected socket with several peers.
  Version 2 records contain BE32 body length, BE16 endpoint length, one TOS
  byte (DSCP/ECN), ASCII IP:port and payload; the maximum payload is 65,535 bytes.
  DNS requests use only the tunnel's supplied DNS servers, with TCP retry.
- Closing either control connection, cancellation, packet-pump failure or a
  reconnect revokes the generation and its sockets. There is no direct-network
  fallback operation. The browser must make the user's disconnected-traffic
  decision after retiring its old factories and connections.

Interface candidates come only from `transport-ready.addresses`. The candidate Chromium P2P adapter uses these virtual addresses in tunnel
mode and suppresses host-interface discovery/mDNS; browser verification is pending.
The current broker supports outbound TCP, routed UDP and resolution; it
does not expose inbound TCP acceptance or multicast membership APIs. Unsupported
operations fail closed in the browser integration.

Authenticated server split include/exclude prefixes select the route before a
TCP connection or UDP datagram is sent. A family with no includes defaults to
the tunnel; includes restrict that family's tunnel destinations, with the most
specific matching prefix winning. Equal include/exclude prefixes keep the tunnel.
Supplied DNS servers and virtual interface addresses always stay in the tunnel.
Other destinations use ordinary numeric-address sockets only when that policy
permits them, and those sockets are revoked with the same generation. A failed
tunnel request is never retried directly. An unsupported address family remains
blocked, including IPv6 on an IPv4-only tunnel. No system route or DNS setting is
changed. Static IP routes are supported; split-domain DNS is not implemented.
Recovery retains a generation only if its addresses, DNS, MTU and routes match.

Limits belong to this backend: 1,024 active flows per helper, 4 KiB flow
requests, 64 KiB setup/authentication messages, and four Go scheduler processors
at most. OpenConnect authentication forms have bounded fields/choices/text;
passwords are never echoed into a subsequent form. Changing a realm does not
apply a password to the previous realm. Library diagnostics are discarded
because they can contain authentication data. Corporate host-check executables
are refused. These are not substitutes for sandboxing and independent leak
tests.

## Build and checks

The current Mac development build uses the installed OpenConnect **9.21** public
header/library, Apple Security/CoreFoundation and the pinned Go module. It does
not install or change system VPN settings. From this directory, with the SDK
include/library paths supplied by the build environment:

```sh
CGO_CPPFLAGS=-I/opt/homebrew/include CGO_LDFLAGS=-L/opt/homebrew/lib \
  GOMAXPROCS=4 go test -p 1 -tags vpnfixtures -race ./...
CGO_CPPFLAGS=-I/opt/homebrew/include CGO_LDFLAGS=-L/opt/homebrew/lib \
  go build -o ../../.local/vpn-macos-arm64/aven-vpn ./cmd/aven-vpn
```

The `vpnfixtures` tag includes Aven-authored native authentication forms and a
loopback-only authenticated tunnel fixture. It is not used for the production
helper build; never install a tagged test helper as the normal application. Tests use in-memory IP links, Unix socket
pairs, a child helper fixture and dummy credentials. They cover IPv4/IPv6 TCP
and UDP, DNS/TCP retry, overlapping addresses, cancellation/revocation, stale
generations, malformed frames, authentication correlation and realm changes.
`openconnect/testdata/provider_test.c` separately verifies ownership of the
caller-supplied descriptor against the installed library without connecting.
Mac `VPNCredentialsTests` checks Keychain record encoding/scoping without
accessing real Keychain items.

The build helper bundles and signs the installed OpenConnect dependency cohort
with notices. This does not establish release clearance or complete source-offer
obligations. Corporate interoperability and the complete protocol/leak matrix
remain unqualified. Other platforms have no OpenConnect driver or product
integration in this change.

## Implementation provenance

Sources reviewed on 27 November 2026:

- Explicit Aven requirements and [Space VPN requirements](../../docs/SPACE_VPN.md).
- User-owned Via's `ViaCore/Credentials.swift`, `Profile.swift`, and
  `ViaOpenConnect/OpenConnectSession.swift`: credential scoping, system trust,
  authentication and cancellation concepts. No saved Via connection or secret
  was read or imported. Aven uses its own Keychain namespace and stores both
  login fields in its encrypted value.
- Installed OpenConnect 9.21's public header and the licensed upstream
  [TUN adapter](https://github.com/openconnect/openconnect/blob/master/tun.c),
  [library API](https://github.com/openconnect/openconnect/blob/master/library.c)
  and [authentication API](https://github.com/openconnect/openconnect/blob/master/auth.c).
  The native descriptor check verifies the installed library's ownership
  behavior; no proprietary implementation research was used.
- [gVisor's official Go branch](https://github.com/gvisor/gvisor/tree/go), pinned
  to `26a23e1b54abd197b9237f016a062ad009b5ab2a`, 26 November 2026, for the public
  stack/channel/gonet APIs. `go.sum` identifies the module and transitive inputs.
  The earlier WireGuard MIT netstack adapter was consulted for public API usage;
  its adapter and WireGuard protocol are not runtime dependencies.
- Apple's public SecItem and SecTrust APIs; Aven's existing credential actors;
  Go's documented `net.Resolver`, Unix FD passing and context cancellation APIs.

Dependency license identities are in [THIRD_PARTY.md](THIRD_PARTY.md). These
records establish the sources consulted, not project-wide provenance clearance
or a completed VPN isolation/security review.

Split routing, reviewed 7 December 2026: the user explicitly requested following
the server's routes while retaining disconnected-traffic policy. Sources were
Aven's own helper, the installed OpenConnect 9.21 public `oc_ip_info` route lists,
the licensed installed `vpnc-script`, its official
[routing documentation](https://www.infradead.org/openconnect/vpnc-script.html),
and the user's own Via routing wrapper. Aven's prefix selection and socket
lifetime code are independently authored; no script implementation was copied.
Tests cover prefix validation/precedence, full-tunnel refusal, mixed IPv4/IPv6 UDP,
direct TCP cancellation, and a real OpenConnect server changing routes on recovery.

## Shared transport and platform boundary

The Swift clients share AvenCore connection configuration, credential scope and routing policy. In this module, broker.ServeFlows owns validation and flow lifetime. The Unix adapter accepts data descriptors and passes streams to it. Stack.PumpPackets owns the common packet lifecycle. The Unix packet adapter supplies complete datagrams and truncation flags. The Apple helper still uses those entry points through Serve and Pump.

For Windows ARM64 and x64 portability, cross-compile the `broker`, `transport`,
`openconnect` and `internal/helper` tests with `-tags vpnfixtures` on macOS.
Use the [Windows helper verification procedure](../../docs/VPN_TESTING.md#windows-arm64-helper--17-december-2026)
for the build commands and guest checks. Only a run in the matching guest
exercises the Windows process and pipe adapters.

### Windows helper contract

The parent creates two local, single-instance, overlapped byte pipes, connects both ends itself, and transfers only the client handles to a dedicated child. The parent retains both server ends. `RunWindows` checks the server process, removes inheritance and requires cancellable I/O. The setup and authentication frames use the shared version-2 protocol. No local proxy or externally supplied pipe name is used.

For each flow, the trusted parent transfers two new connected client handles into that child exactly once. The flow channel carries the exact 36 ASCII bytes of the setup Space UUID, the child read and write handle values as two unsigned big-endian 64-bit integers, then the length-prefixed `broker.Request` with its generation. Serialize this entire transfer. Keep the control channel and process handle private to the parent. A failed transfer requires retiring the helper. A wrong Space terminates the channel. A stale generation refuses the flow. The reply and data use the per-flow pipes, so a TCP writer can close while the reader drains.

The packet interface uses a separate overlapped message pipe. The fixture substitutes a local userspace IP peer for the Windows gateway provider. Direct Windows UDP supports unmarked packets. A rejected traffic marking does not authorize that peer as a reply source. See [Space VPN](../../docs/SPACE_VPN.md) for the remaining browser and provider requirements.
