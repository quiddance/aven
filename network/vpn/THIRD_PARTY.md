# VPN backend dependency inventory

27 November 2026; development inputs, not distribution clearance.

| Component | Pinned input | License |
| --- | --- | --- |
| gVisor netstack | `v0.0.0-20261126195700-26a23e1b54ab` | Apache-2.0 |
| google/btree | `v1.1.2` | BSD-3-Clause |
| golang.org/x/exp | `v0.0.0-20250711185948-6ae5c78190dc` | BSD-3-Clause + Go patent grant |
| golang.org/x/net/dns/dnsmessage | `v0.60.0` | BSD-3-Clause + Go patent grant |
| golang.org/x/sys | `v0.51.0` | BSD-3-Clause + Go patent grant |
| golang.org/x/time | `v0.15.0` | BSD-3-Clause + Go patent grant |
| Go runtime/standard library | Go 1.27.5 minimum. The build receipt records the module's selected toolchain. | BSD-3-Clause + Go patent grant |
| OpenConnect | Installed 9.21 public header and dynamic library | LGPL-2.1; review upstream's complete terms before bundling |
| Apple Security/CoreFoundation | macOS SDK/system frameworks | Apple SDK/system terms |

Go-module license/patent texts are retained under `licenses/`. OpenConnect and
its cryptographic/XML/compression dependencies currently come from the installed
development SDK. A release must bundle and identify the chosen libraries,
preserve their notices and satisfy applicable source/relinking obligations;
linking this development executable does not complete those obligations.

WireGuard's MIT `tun/netstack` adapter was an API reference during evaluation,
not a linked component. Its notice is retained for attribution. The transport
uses gVisor directly and does not implement or link the WireGuard protocol.

On 26 December 2026 the VPN and updater moved together to
[Go 1.27.5](https://go.dev/doc/devel/release#go1.27.5) and
[x/sys v0.51.0](https://pkg.go.dev/golang.org/x/sys@v0.51.0). Their license and
patent files match the copies here. The [helper builder](../../tools/vpn.py)
checks [Go toolchain selection](https://go.dev/doc/toolchain) in the VPN module
with the build cache settings. Before replacing a provider built with a different
toolchain, preserve one verified helper and receipt in the rollback slot. Build
in the inactive slot, verify it and retain the prior pair for rollback. Do not
edit the receipt to bypass the toolchain check.
