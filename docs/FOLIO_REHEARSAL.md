# Folios 1.0 on macOS

## Decision on 27 December 2026

**Hold release.** The optional optimized sharing library passed local checks.
The default release still excludes sharing. The complete signed application,
upgrade and rollback still need verification. Keep release settings, public
routes, Orbit and the update feed unchanged pending an explicit launch decision.

## Local distribution rehearsal on 27 December 2026

[QUI-214](https://linear.app/quiddance/issue/QUI-214) used Aven `7c029ea4`
plus the new test and required-test list below. The Apple silicon build
used the [pinned sources](../tools/folio-eidos/pins.json), macOS 26.5,
Swift 6.3.3 and Rust 1.96.0. Follow the
[isolated sharing build](../tools/folio-eidos/README.md#isolated-sharing-build)
with synthetic HTTPS origins and the matching owner adapter. No browser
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
hosted checks below remain open.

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

1. Stage an independently signed browser using the [pinned Chromium 159.0.8154.113](../platforms/macos/chromium/lock.json).
   The available 158 build had a different bridge header. Verify signature,
   app identity, build inputs, absence of Orbit and the expected sharing
   configuration on the packaged candidate. Run the [hidden Folio smoke](../tools/folio-eidos/README.md#chromium-validation)
   against that exact app. Verify actual split drag, viewport capture and paste.
2. Use a disposable workspace in the hidden macOS guest for Finder launch,
   export panels, keyboard focus, VoiceOver and live provider playback.
   Verify physical trackpad pan and pinch over embeds on a test Mac.
   The guest runner was unavailable here. No personal browser was used.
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
