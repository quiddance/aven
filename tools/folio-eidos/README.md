# Native Folio controls and canvas

The macOS editor mounts independent Eidos controls and an Eidos GPU canvas in each pane. It uses the [shared design direction](../../docs/FOLIO_DESIGN.md) and the same [canvas session](../../platforms/macos/Sources/AvenUI/FolioCanvas.swift) as the SwiftUI fallback. The browser owns document lifetime, tabs, splits and local storage.

## Standalone macOS build

Start in a fresh Aven checkout on macOS with Xcode selected, Swift 6.2 or newer, Git, Python 3.14 and rustup. The first build needs network access for public sources and the locked Cargo dependencies. No sibling checkouts, signing identity or Chromium tree are needed to build and test the editor.

```sh
rustup toolchain install 1.96.0 --profile minimal
python3.14 tools/folio_build.py --prepare
python3.14 tools/folio_build.py
python3.14 tools/folio_build.py --test
```

The optional preparation step fetches detached Canvas, Eidos and Custos checkouts under `.local/folio-sdk`. [The build tool](../folio_build.py) verifies the [exact commits and Rust version](pins.json). It stops on a different revision or local changes. Move an outdated checkout aside after checking for work you want to keep, then rerun preparation. Keep the SDK variable private to the build tool. The normal sibling workflow below remains available.

The default command builds the native Canvas library, Eidos toolbar and host, Custos, then optimized AvenUI and CustosGuardian under `.local/folio-sdk/swift`. This is a developer build of the local editor. It does not install or launch a browser, enable sharing or Orbit, or change release settings. The test command builds the debug editor and runs ten windowless tests, including [preview upgrade and recovery](../../platforms/macos/Tests/AvenUITests/FolioUpgradeTests.swift). The Native Folio editor CI job uses this command and fails if a required test is absent or skipped.

### Portable documents

The Canvas pin includes the portable document codec and Eidos snapshot renderer. The build links the [file adapter](../../core/folio-files/bridge.rs) against that same Rust library. Only the main browser bundle with file support advertises `dev.aven.folio` to macOS. File panels and Finder opens both use the private Library importer. The standalone test command checks this path without installing an app or changing Launch Services defaults.

See the [Folios 1.0 rehearsal](../../docs/FOLIO_REHEARSAL.md) for the tested configurations and outstanding browser checks.

### Chromium validation

Use an independently staged, signed test app containing the matching native products and bridge. Verify its signature, identity, runtime version and isolation from the installed app before running the following command with the candidate path and exact Chromium version. Never point it at a personal browser.

```sh
python3.14 tools/smoke.py "$CANDIDATE_APP" "$CHROMIUM_VERSION" --folio-only --headless
```

[The runner](../smoke.py) requires hidden-window support and a Folio marker before launch. It checks the reported Chromium version and the complete set of editor results from [the native fixture](../../platforms/macos/Sources/AvenUI/EngineSmokeFolio.swift). A successful library build alone does not qualify a browser for distribution.

Build provenance, 23 December 2026. [QUI-202](https://linear.app/quiddance/issue/QUI-202) specifies a standalone developer build. Aven `07d103cc` discovered optional sibling sources and generated libraries. The standalone path uses the pinned public Quiddance repositories, the checked-in Cargo locks and the existing Aven native build helpers. Local checks covered Apple silicon. Intel and the repository's Chromium 159 runtime remain unverified.

## Build and compare

Place `eidos` and `aven-canvas` beside the browser checkout. Use the matching Eidos host and Rust sources from the same revision. With Xcode, Swift 6.2 or later, Python 3.14 and Rust installed, run these commands from the browser root.

```sh
python3.14 tools/preview.py
sh tools/folio-eidos/check.sh
```

The build caches the external AppKit host in `.local/folio-eidos/host`. The [build helper](build.sh) generates the project in an empty directory, retains the compiled module and archive, and discards the generated project after building. [Aven's build tools](../engine.py) fingerprint the toolbar and Eidos sources. Rebuild through the preview or browser tools after changing either Rust library.

Aven builds the native renderer through `aven-canvas/native/Cargo.toml`. Its static archive is `target/release/libcanvas_render_native.a`. An absolute `AVEN_CANVAS_PATH` selects another canvas checkout. Keep the Eidos GPU package beside that checkout. The controls use the Eidos checkout beside Aven. The preview uses both by default. `AVEN_FOLIO_TOOLBAR=swiftui` selects the comparison toolbar only. Builds linking a separate Eidos runtime through `AVEN_MODULES_PATH` keep the SwiftUI controls. All native Folio builds require Eidos Canvas.

## Ownership

- [Editor controls](src/lib.rs) own the palette, inspector rows, hints, zoom actions, group and media actions, image adjustment controls, link entry, connector settings, font choices, note paper, sliders, colors and sharing choices. Eidos uses small validated snapshots and emits intents. [The host](../../platforms/macos/Sources/AvenUI/FolioEidosSurface.swift) mounts each instance once and closes it with its pane. Keep drafts and hover local to that instance.
- [Aven](../../platforms/macos/Sources/AvenUI/FolioPane.swift) supplies the Library, title, saved state, material plates, popover windows, file and screen pickers, text input, media views, trusted-recipient data, approval and share actions. It checks the target and dispatches to the current session. A visibility choice alone never publishes a document.
- Aven Canvas owns the document, math, input operations, scene and [C contract](../../platforms/macos/Sources/CAvenFolio/Folio.h). Native scene building uses Eidos Canvas for drawing, resource binding, surface management and presentation. Frames and raw pointer movement bypass the UI snapshot channel. The web viewer has its own Wasm and HTML implementation.

## Add a native host

1. Use the Eidos Canvas adapter matching the host window. Windows supplies an HWND and HINSTANCE. Linux supplies a Wayland surface and display or an X11 window and display. Eidos selects a compatible adapter from the enabled backends. Keep the handles on the UI thread through renderer teardown. Match the physical viewport size and use the same effective scale for painting and hit testing.
2. Register the v1 native extensions `dev.aven.folio.tool`, `dev.aven.folio.navigation`, `dev.aven.folio.sizeentry`, `dev.aven.folio.share-menu`, `dev.eidos.color-gradient` and `dev.eidos.step-track`. The Rust modules define packet formats. Supply native focus, keyboard actions, accessibility, menus and sampling capabilities. On Linux, plan for the GTK Eidos host and Aven's Chromium Views window to have different lifecycles.
3. Keep media playback and IME adapters anchored to the renderer's geometry. Preserve the same assets, fonts and sRGB encoding. Compare RGBA output at multiple zoom levels and test selection, resizing, device loss, accessibility and live edits on real hardware. Only the macOS adapter has been exercised here.

The 21 December 2026 media request adds a twelfth control, Media, between notes and shapes. Its ID is 11 to preserve previous identifiers. The host opens the file or provider link chooser. The figures below predate this addition.

## Offscreen comparison

On 21 December 2026 the [toolbar harness](../../platforms/macos/Tests/AvenUITests/FolioToolbarTests.swift) ran on ARM64 macOS 26.5 in a Swift debug build. Each of three fresh processes discarded one warmup, then measured ten mounts and 100 state changes per variant in a 480 by 76 point host. The table reports the median of each process's median. The state changes alternated selection and connector mode. The measurement covers construction and synchronous layout work through `layoutSubtreeIfNeeded`. It excludes presentation latency, delayed callbacks, user input and GPU frame time.

| Variant | Mount | State change |
| --- | ---: | ---: |
| Eidos floating palette | 1.20 ms | 0.045 ms |
| Original SwiftUI row | 3.22 ms | 0.466 ms |
| Expanded SwiftUI row | 12.87 ms | 0.410 ms |

The variants differ in controls and layout. These numbers apply only to the tested implementations. The Eidos version fits all eleven controls in the measured host. Both SwiftUI rows use horizontal scrolling. Verify focus, VoiceOver, pointer tracking and interactive presentation on a real Mac before release.

Implementation sources were the 21 December 2026 Aven requirements, Aven `2b7d8a11`, Aven Canvas `12865fd` and Eidos `d4d8cc8` including its native integration guide, native extension contract and embedded host example. Aven supplies the catalog icons and original geometric glyphs.

## Isolated sharing build

[QUI-279](https://linear.app/quiddance/issue/QUI-279), 26 December 2026.
The standalone build strips sharing options. For an optimized local qualification
use the sibling checkout layout above plus compatible Tessera and Aven Web checkouts. Build
the native dependencies first. These synthetic names exercise linkage only.

~~~sh
(
  set -eu
  export AVEN_TESSERA_PATH="$(cd ../tessera && pwd)"
  export AVEN_FOLIO_OWNER_PATH="$(cd ../aven-web/folio-api/owner && pwd)"
  export AVEN_FOLIO_DISTRIBUTION=1 TESSERA_SERVICE_ONLY=1
  export TESSERA_PROVIDER=https://owner.folio.example
  export AVEN_FOLIO_VIEWER_ORIGIN=https://read.folio.example
  (cd "$AVEN_FOLIO_OWNER_PATH" && cargo build --locked --release --features native --target-dir target/distribution)
  swift build --scratch-path .local/release -c release --product AvenUI
)
~~~

Use the same two canonical HTTPS origins with Aven Web's Folio service. The Aven adapter
validates the pair and publishes a link symbol suffixed by the SHA-256 of the
UTF-8 owner origin, newline and viewer origin. Swift requires the same symbol.
An archive change also invalidates the compiled client. Check the final library
for the two origin accessors and the Folio job entry point, no account, pairing
or sync entry points, and no external Tessera dynamic library. Repeat against
the final signed app before rollout. No production names or release switches
are supplied here.

Local Debug retains its own SDK, service, developer CA and journal credentials.
Use separate disposable workspaces. Changing either origin makes existing
sharing credentials unavailable. Never switch an active workspace between
deployments or remove its journal to bypass this protection. A service migration
will need an explicit continuity plan. A shared copy must be withdrawn using
the original configuration. The default release continues to protect local
files even when sharing is unavailable.

The optional Aven Folio owner adapter owns the preview as well as the
distribution protocol. For a preview build run the Folio API build-sdk.sh
in Aven Web, set AVEN_FOLIO_OWNER_PATH and AVEN_TESSERA_PATH as above and
set AVEN_FOLIO_SHARING=1 in a Debug build with the distribution flag unset.
Both adapters require an explicit archive. The local-only editor needs neither.
