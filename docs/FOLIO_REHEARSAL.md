# Folios 1.0 on macOS

## Decision on 28 December 2026

**Hold release.** The optional sharing build passed local signing checks.
The default build still excludes sharing. Keep release settings, public
routes, Orbit and the update feed unchanged pending an explicit launch decision.

## Signed candidate and local exchange on 28 December 2026

[QUI-287](https://linear.app/quiddance/issue/QUI-287) requires an optimized
owner and a guest on separate devices. The checks below ran on one Apple
silicon Mac with synthetic data. Each used a disposable workspace.

### Signed application

* Built Aven `32842569` against the [Chromium 159.0.8154.113 lock](../platforms/macos/chromium/lock.json)
  with the [pinned dependencies](../tools/folio-eidos/pins.json), Aven Web
  `1ff1c4d0` and Tessera `4e049d7e`. Used Swift 6.3.3, Rust 1.96.0 and
  the macOS 26.5 SDK. The first link warned that native owner objects
  targeted 26.5. After rebuilding the archive for
  [macOS 14.0](../tools/folio-eidos/README.md#isolated-sharing-build),
  SwiftPM recompiled both modules but retained the previous library.
  A fresh link with a linker map confirmed the new archive path, changed
  the library digest and cleared the warnings. Runtime compatibility on macOS 14 remains untested.
* Staged AvenUI, CustosGuardian, resources, VPN helper and branding in an
  isolated copy of the rebuilt engine output. The [engine checks](../tools/engine.py)
  verified local signatures. The bundle identifier and designated requirement
  matched the installed identifier and accepted build requirement respectively.
  The signed AvenUI SHA-256 was
  `2b2d4a3f8259989b9331da0d9bd4cab57f95fb6eb34df2e8aaa33cf384ee8f10`.
* Verified the distribution and sharing defines, origin marker for the
  synthetic HTTPS pair, both accessors and request entry point. The signed
  library had no dynamic Tessera dependency or account management, pairing,
  sync, recovery or preview exports. Checked the device-loss warning and
  connection failure copy. Neither corresponding local preview string appeared.
  These checks cannot establish which requests a live app sends.

* The [hidden Folio smoke](../tools/folio-eidos/README.md#chromium-validation)
  passed all ten checks against that exact bundle. It reported Chromium
  159.0.8154.113, the bridge version, command split, split header, provider
  parity, viewport and image caches, preview and image paste, inline layout
  and rich text. It did not exercise remote sharing.

### Separate test clients

* The windowless filter below passed 150 tests with the preview adapter and
  150 with the distribution adapter in Debug. The suites overlap. The
  [sharing tests](../platforms/macos/Tests/AvenUITests/FolioSharingTests.swift)
  checked private edits without a sharing request, excluded account settings,
  offline restart and conflict handling. Reviewed the offscreen approval
  panel. The share choices capture showed a placeholder, so its size check
  leaves the native controls to verify in a running app.
* The [Swift and Chromium exchange](https://github.com/quiddance/aven-web/blob/1ff1c4d0/folio-api/tests/guest.mjs)
  passed twice with QD Cloud `2b320e59`, disposable PostgreSQL and loopback
  NATS. The Debug Swift owner relayed requests through the Rust test harness.
  That run did not exercise native HTTPS. The guest reloaded a pending request,
  matched the owner code and symbols, gained read-only access, saw cursor
  and stroke frames over WebSocket, and received edits and undo. A trusted
  browser opened a second Folio with a PNG padded by 7 MiB.
  Revoking the first left the second accessible. Withdrawing the public copy
  cleared the canvas.
* [Viewer tests](https://github.com/quiddance/aven-web/blob/1ff1c4d0/folio-api/tests/viewer.mjs)
  passed in Chromium 158, Firefox 159 and WebKit 27.2 with simulated players.
  The download offer was visible and hid with a simulated Aven user agent.
  That run used a simulated agent. See the signed guest results below.

### Private HTTPS on 28 December 2026

The original [private rehearsal](https://github.com/quiddance/aven-web/blob/1ff1c4d0/folio-api/staging/PRIVATE.md)
uses an internal certificate for test names. The
[distribution adapter](https://github.com/quiddance/aven-web/blob/1ff1c4d0/folio-api/owner/build.rs)
rejects developer CA and port overrides. A separate staging project ran
the Aven Web `1ff1c4d0` worker and viewer behind a loopback proxy with
a publicly trusted certificate. Both temporary DNS records were removed.
No public address was added. The stage used its own database and disk media.

From one Mac, a disposable client used a private tunnel and normal certificate
verification. The served script, Wasm and CSS matched the build. For this run
only, the [signed exchange](https://github.com/quiddance/aven-web/blob/1ff1c4d0/folio-api/tests/support/stage.rs)
and [Chromium checks](https://github.com/quiddance/aven-web/blob/1ff1c4d0/folio-api/tests/stage-browser.mjs)
used the staging origins and public trust stores in place of the lab CA
and Chromium certificate exception. The Rust client exercised signed requests,
media retrieval, read-only grants, live frames and revocation. The exchange
passed again across a broker restart followed by separate reader and owner
worker restarts. Headless Chromium 158 reconnected in 1.29 seconds in both
runs against the remote service. It cleared the canvas on withdrawal while
online. When the owner withdrew the Folio while the guest was offline,
Chromium cleared it after reconnecting. The database had zero open Folios afterward.
These timings describe this tunnel and workload only.

### Signed owner and separate browser on 28 December 2026

The rehearsal used a macOS VM and its Mac host as separate devices, per
the agreed test scope. Both used normal certificate verification for one
private HTTPS origin. The host ran headless Chromium. The VM ran an
optimized development-signed Aven build with Chromium 159.0.8154.113,
Aven `6a41065b`, Aven Web `1c6ad10f` and an isolated synthetic library.
A temporary driver added the actions from
[the exchange test](../platforms/macos/Tests/AvenUITests/FolioSharingTests.swift)
to hidden smoke. It called the shipping owner adapter and used the live
Tessera store. The browser loaded the staged viewer. Only the additional
test assertions imported a local bundle of the corresponding guest module.
The driver automated owner actions at the model level. Physical UI input
and a second physical Mac were outside this run.

The VM rejected the host's optional development provisioning profile.
The test copy used the same Apple Development identity without the
profile-specific Keychain group. The host and VM verified the signature.
No device registration, trust settings or installed app changed. The VM
run cannot qualify a production-signed or notarized package.

A private edit left the VM without a managed identity and the test service
without a Folio. On explicit sharing the guest reloaded a pending request,
compared the code and symbols with the owner, then saw a read-only drawing.
The viewer preserved zoom through edits. Cursor appearance, removal, live
ink, cancellation, a moved object, typing and undo crossed the connection.
The native client read the previous committed revision back after undo.
The first large image check stopped before upload because Foundation
normalized the temporary path. Use a fresh directory under the test user's
home so the normal media path checks apply.

The trusted guest opened a second drawing without another code, decoded
a PNG padded by 7 MiB and retained access when the first grant was revoked.
A separate anonymous request was cancelled. The owner republished the
second document publicly. The host reader fetched two distinct media
chunks. The VM relay dropped during the separate large download in Aven.
After restoring the route, the host saw the queued revision. Reopening
the saved library after an earlier disconnect also allowed the owner to
withdraw both test publications. We verified zero active shares before
the next exchange.

With the host guest offline and the staging owner service stopped,
the signed app indicated a pending save. After restarting that same
worker, the browser received the edit and the owner downloaded the saved
title from the service. The owner withdrew both documents. Both host
views cleared, the service reported zero active shares and both workers
were healthy. The hidden editor suite also passed its ten checks.

The account entry was absent and the provider reported account management
excluded. The host guest recorded no billing requests. For the native
owner we checked the distribution flags, signed symbols, Folio request
adapter and service routes. In this run, enrollment followed explicit sharing.
The owner check covers linked capabilities and routing, without a full
process network trace.

A repeat with a PNG padded by 256 KiB also opened the public view inside
Aven's embedded Chromium. Captures of the rendered page showed View only,
the image, a live title change and the unavailable screen after withdrawal.
Get Aven was visible in host Chromium and absent in Aven. The larger file
was verified in host Chromium only. The synthetic PNG is a black square
placed over the text by the test fixture. Both runs ended with zero open
shares. Sanitized captures are on [QUI-287](https://linear.app/quiddance/issue/QUI-287).

For a repeat, match the single app origin to both workers and the proxy
certificate. Give both devices private routes on HTTPS port 443 and use
a new test workspace. Use separate checkouts for staging and app dependencies.
Do not carry the temporary automation or test addresses into a release.
Keep the separate upgrade and rollback checks below.

## Local distribution rehearsal on 27 December 2026

[QUI-214](https://linear.app/quiddance/issue/QUI-214) used Aven `7c029ea4`
plus the new test and required-test list below. The Apple silicon build
used the [pinned sources](../tools/folio-eidos/pins.json), macOS 26.5,
Swift 6.3.3 and Rust 1.96.0. That run used the
[former two-origin recipe](https://github.com/quiddance/aven/blob/7c029ea4/tools/folio-eidos/README.md#isolated-sharing-build)
with synthetic HTTPS origins and its matching owner adapter. No browser
installation or service deployment was involved.

* Optimized AvenUI and CustosGuardian built. The arm64 AvenUI library
  SHA-256 was `2bde9e68dfda21056a72992ccf0cda04160013c0d24eaabf7046a6c9b7edbba3`.
  Checked the Swift defines, origin-pair marker, owner and viewer accessors,
  request entry point and linked libraries. The adapter test returned zero
  optional capabilities. No dynamic Tessera dependency or account management,
  pairing or sync exports appeared. Repeat these checks on the signed bundle.
* With the distribution configuration and synthetic fixtures, 148 windowless
  Folio tests passed in Debug, including local playback and account exclusion.
  Use the filter below with a separate scratch directory for each configuration.
  The local-only editor also passed all 13 required cases. These sets overlap.
  All 78 build, smoke-runner, release-plan and CI-planner tests passed.
* The new [rollback test](../platforms/macos/Tests/AvenUITests/FolioRollbackTests.swift)
  copies a synthetic workspace together with its sibling Folio directory.
  It creates stable object IDs, adds a note, exports a portable copy and
  reopens the edited library. A separate restore of the original verifies
  the drawing, image bytes, trash and previous revision after simulated
  damage. The edited library and portable export remain readable. The test
  uses the same library version on both sides. It does not run a previous
  browser or establish binary downgrade compatibility.

The matching Chromium 159 build was unavailable during this check. The
signed app, hidden browser smoke, physical input, guest accessibility and
hosted checks were still open on 27 December.

## Tested inputs on 26 December 2026

This run used Apple silicon, macOS 26.5, Swift 6.3.3 and Rust 1.96.0.
Aven was at `7365c22d` with the [standalone pins](../tools/folio-eidos/pins.json)
updated to Eidos `a8f8baba`. Aven Canvas was at `6021e78d` and Custos at
`c946dd3d`. The optimized editor library had SHA-256
`9a9abdf6de97d7edab690f7b9c93311c9327182dd462202f34981f464bba731b`.
This identifies the local library before packaging or signing.

The separate Debug exchange used Aven Web `7d434632`, Tessera `cad3100f`,
QD Cloud `d9606355`, Bun 1.4.5, wasm-bindgen 0.2.130 and headless Playwright
Chromium 158.0.8127.18. All documents, browser contexts, databases and media
were disposable. The tests used local storage and service fixtures. They did
not access a personal profile or a production bucket.

## What passed

| Check | Evidence and limits |
| --- | --- |
| [Standalone editor](../tools/folio-eidos/README.md) | Optimized AvenUI and CustosGuardian built. All 10 required windowless tests passed. SwiftPM's release AvenUI command included Folio, files and Eidos. It excluded the sharing, Tessera and modules defines. The library had no dynamic Tessera dependency. |
| [Preview upgrade](../platforms/macos/Tests/AvenUITests/FolioUpgradeTests.swift) | A synthetic file using the envelope from Aven `abed486f` kept its bytes on open. After an edit, both notes and the original Georgian text survived reopening. After truncation, recovery produced a separate copy of the preview drawing and preserved the damaged file. |
| [Native tests](../platforms/macos/Tests/AvenUITests) | 141 Folio tests passed with Debug sharing, including library management, private-window exclusion, split layout, paste, shortcuts, simulated trackpad events, local media, archive import, PNG and PDF, offline restart and conflicts. This count overlaps the standalone suite. |
| [Owner and guest](https://github.com/quiddance/aven-web/blob/7d434632/folio-api/README.md) | The Swift owner and a read-only Chromium guest exercised approval, live strokes, reconnection, trusted access and withdrawal twice. A separate loopback TLS test published, reopened the device store, read the payload back and withdrew it. The guest used test credentials. |
| [Database and service rollback](https://github.com/quiddance/aven-web/blob/7d434632/folio-api/HOSTING.md) | Two hosting tests passed. The harness restored the pre-migration dump into a separate database, checked its ledger, verified restored object hashes, replayed removals and exercised reader outage and proxy interruption. The download page remained available. |
| Build tools | 74 Python tests passed across the Folio build, engine, smoke runner, release plan and CI plan. |

### Repeat the checks

Use a clean, isolated checkout and the [standalone commands](../tools/folio-eidos/README.md).
For the sharing tests use the sibling build with the same pins and the
[local exchange setup](https://github.com/quiddance/aven-web/blob/7d434632/folio-api/README.md#local-verification).
Keep the two Swift scratch directories separate. After building the Debug tests
with the lab environment, run the following from Aven. Set `AVEN_FOLIO_CAPTURE`
to a disposable directory containing `fixtures/sample.mp4`, `fixtures/sample.m4a`
and `fixtures/sample.png`. This run used a generated H.264 test pattern,
silent AAC and a PNG test pattern. Verify the playback test ran without a skip.

~~~sh
swift test --scratch-path .local/swift-build --skip-build \
  --filter 'Tests\.Folio[A-Za-z]+Tests/' \
  --skip 'testNativeBrowserExchange|testProviderPreviewLoads'
python3.14 -m unittest tools.tests.test_folio_build tools.tests.test_smoke \
  tools.tests.test_engine tools.tests.test_release_plan tools.tests.test_ci_plan
~~~

Run the exchange separately with the lab harness. Live provider playback
was excluded. The local tests cover layout, player continuity and fallback.
For database recovery use only the disposable hosting harness linked above.
Keep the reader offline until restored objects and withdrawals agree.

## Remaining checks before launch

1. Repeat the signed checks above with the final HTTPS configuration and
   launch candidate. Verify physical split drag, viewport capture and paste.
2. Use a disposable workspace in the hidden macOS guest for Finder launch,
   export panels, keyboard focus, VoiceOver and live provider playback.
   Verify physical trackpad pan and pinch over embeds on a test Mac.
   The local rehearsal left the personal browser untouched.
3. Close the preview app. Preserve the app, workspace file and its entire
   sibling `<workspace filename>.folios/` directory, including media, backups
   and trash. Upgrade a copy, edit it, export it and restart offline. Quit
   normally. Restore the previous app and untouched workspace together, then verify drawings and
   media. Retain post-upgrade edits separately. A successful database restore
   does not prove a packaged browser downgrade.
4. Review distribution notices and publication rights for the exact bundle.
   The locked ARM64 Cargo normal and build trees for Canvas, the toolbar and
   Custos contained 235 distinct package/version entries. Six local Canvas,
   Eidos and toolbar crates lacked license metadata. Registry entries reported
   licenses. This inventory excludes Chromium and is not distribution clearance.
   The rehearsal added no third-party artwork, branding or dependencies.
5. Qualify the sharing-enabled candidate with an isolated hosted viewer,
   owner service and storage rehearsal with release configuration and Orbit
   excluded. Obtain launch approval before enabling or publishing.

## Sharing guidance and notice review, 27 December 2026

The [Mac sharing guide](FOLIO_SHARING.md) covers the optional sharing build.
The release target includes sharing without Orbit. That decision does not enable
sharing in the standard build. The panel gates same-Mac preview instructions and
local service errors separately from distribution copy. Check the strings in the
signed artifact and verify the media disclosure reaches viewers before launch.

Source inventory for Aven `a8771d3e`, the [current pins](../tools/folio-eidos/pins.json),
the native owner adapter and the web viewer used Rust 1.96.0. Count distinct
package name and version pairs from locked Cargo trees with normal and build
edges, excluding development dependencies. These are inputs, not evidence that
every crate ships.

| Inputs | Distinct pairs | Without package license metadata |
| --- | ---: | ---: |
| Apple silicon Canvas native, toolbar and Custos | 235 | 6 |
| Same set with the native owner adapter | 313 | 9 |
| Canvas renderer with the viewer feature for wasm32 | 184 | 2 |

The local entries to check are canvas-engine, canvas-render-native, eidos,
eidos-state, eidos-canvas and folio-toolbar, plus aven-folio-owner, tessera
and tessera-wire for sharing. The viewer entries are canvas-engine and
canvas-render. Confirm first-party ownership and redistribution terms directly.
Missing package metadata alone does not determine rights.

Before packaging, reconcile these inputs with the exact linked binaries and
served bundle. Collect applicable license texts, attribution and notices,
including transitive native sources and generated Wasm bindings. Check the
browser and viewer artwork, icon licensing, provider names and playback terms.
Review Chromium, codecs, signing inputs and entitlements separately against
the [source and release record](PROVENANCE.md). The counts exclude those checks,
the site, server and non-Cargo dependencies. No distribution clearance is implied.
