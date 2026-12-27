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

The default command builds the native Canvas library, Eidos toolbar and host, Custos, then optimized AvenUI and CustosGuardian under `.local/folio-sdk/swift`. This is a developer build of the local editor. It does not install or launch a browser, enable sharing or Orbit, or change release settings. The test command builds the debug editor and runs the [required windowless tests](../folio_build.py), including [preview upgrade](../../platforms/macos/Tests/AvenUITests/FolioUpgradeTests.swift) and [workspace rollback](../../platforms/macos/Tests/AvenUITests/FolioRollbackTests.swift). The Native Folio editor CI job uses this command and fails if a required test is absent or skipped.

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

## Windows local host

[QUI-269](https://linear.app/quiddance/issue/QUI-269) adds a development fixture. Ordinary desktop builds do not define `AVEN_DESKTOP_FOLIO`. No editor, extension, owner service, sharing SDK or public link is enabled in the Windows browser.

The [desktop ABI](../../platforms/desktop/prototype/folio_core_bridge.h) takes the existing regular workspace handle and optional regular child. [WorkspaceFile](../../core/Sources/AvenCoreDesktopBridge/WorkspaceFile.swift) holds one lazy [Library](../../core/Sources/AvenCore/LocalFolioLibrary.swift) under its existing exclusive lock. Panes hold a weak reference to the workspace. Closing it immediately makes panes and child windows inert. A failed save alone retains the exclusive file lock until the pending revision can be saved. No document path comes from the caller. The Library uses the existing [FolioFiles](../../core/Sources/AvenCore/FolioFiles.swift) envelope, Rust validation, previous revision, recovery and external replacement checks. A local-only editor refuses a document that requires the sharing client.

Call the bridge on the owning UI thread. A new pane has independent Canvas history. A second writer for that document is refused until the first closes. Observe the edit result and `unsaved` in the info response. Repeating the current title leaves the original and previous revision untouched and reports any pending save. On a close veto keep the handle, retry and close again. Destroy the [surface binding](../../platforms/windows/WinUI/FolioSurface.h) before closing the pane or retiring its dedicated child HWND. Detach on deactivation. A failed draw releases the surface and preserves the session. The next paint can attach again. Do not feed physical coordinates to the logical event API.

### Windowless ABI check on macOS

Use a dedicated test output directory in the worktree. Set `SDK` to the parent of clean Canvas and Eidos checkouts at [the pins](pins.json), for example the SDK prepared above. Select Swift 6.3 or later. This test needs neither Chromium nor the macOS UI package.

~~~sh
set -eu
OUT="$PWD/.local/folio-host-test"
mkdir -p "$OUT"
mkdir "$OUT/fixture"
cargo +1.96.0 build --locked --manifest-path "$SDK/aven-canvas/native/Cargo.toml" --target-dir "$OUT/rust"
swiftc -swift-version 5 -package-name Aven -module-name AvenCore -emit-module -emit-library \
  -o "$OUT/libAvenCore.dylib" -emit-module-path "$OUT/AvenCore.swiftmodule" core/Sources/AvenCore/*.swift
swiftc -swift-version 5 -package-name Aven -module-name AvenCoreDesktopBridge -emit-module -emit-library \
  -o "$OUT/libAvenCoreDesktopBridge.dylib" -emit-module-path "$OUT/AvenCoreDesktopBridge.swiftmodule" \
  -I "$OUT" -L "$OUT" -lAvenCore -I platforms/macos/Sources/CAvenFolio -D AVEN_DESKTOP_FOLIO \
  -Xlinker "$OUT/rust/debug/libcanvas_render_native.a" -framework CoreText -framework Metal \
  -framework QuartzCore -framework CoreGraphics -liconv core/Sources/AvenCoreDesktopBridge/*.swift
clang++ -std=c++20 platforms/windows/Tests/folio_host.cpp -L"$OUT" -lAvenCoreDesktopBridge -o "$OUT/host"
DYLD_LIBRARY_PATH="$OUT" "$OUT/host" "$OUT/fixture"
~~~

The [fixture](../../platforms/windows/Tests/folio_host.cpp) requires an absolute empty disposable directory. It deliberately replaces and corrupts its own files. Remove the owned output after the last consumer exits using the [build cleanup procedure](../../docs/PLATFORM_DEVELOPMENT.md#build-cleanup).

### Windows ARM64 qualification

Build on macOS against the same pins with Rust 1.96.0 and its `aarch64-pc-windows-msvc` standard library. Use the same `SDK` and `OUT` variables as above. If the target is installed for `stable`, substitute `+stable` only after verifying that `rustc +stable --version` reports the pinned version.

~~~sh
cargo +1.96.0 rustc --locked --target aarch64-pc-windows-msvc \
  --manifest-path "$SDK/aven-canvas/native/Cargo.toml" --target-dir "$OUT/windows" -- --print native-static-libs
~~~

Use the Windows Swift SDK to cross-compile Core and the bridge. Add `-D AVEN_DESKTOP_FOLIO -I platforms/macos/Sources/CAvenFolio` to the bridge only. The header in this include path is the existing platform-neutral Canvas contract. Link `$OUT/windows/aarch64-pc-windows-msvc/debug/canvas_render_native.lib` into the bridge with the native libraries reported by Rust. Preserve the normal Core exports. In the isolated test export definition append `aven_core_folio_` followed by `list`, `open`, `info`, `edit`, `rename`, `paint_windows`, `detach`, `flush` and `close` in order at ordinals 380–388.

Cross-compile the fixture as a C++20 console program with Unicode, `NOMINMAX`, Windows 10 APIs, `/EHsc /MD`, the matching Core import library and `user32.lib`. In a disposable guest directory stage the executable, DLL and their runtime dependencies. Pass a fresh absolute empty directory to the executable. Run again with a different empty directory and `--render` to require a hidden child HWND, zoom, resize, detach and reattach. A passing windowless test does not establish GPU presentation.

### Evidence and limits

On 26 December 2026 the windowless C++ fixture passed against real Canvas on Apple silicon. It checked Unicode paste, notes, a pen stroke, cancel, undo, redo, rename, zoom and unchanged titles without a file write, a second window, workspace teardown with clean and unsaved panes, close veto, retry, reopening and a recovered copy. The 37 focused Swift checks passed, including [retry](../../core/Tests/AvenCoreTests/LocalFolioLibraryTests.swift), macOS Library management and native editing. The Rust ARM64 Windows archive built on macOS and the C++ fixture passed ARM64 syntax checking with Clang 24. The Windows SDK's C++ standard library requires Clang 22 or newer. Windows Swift linkage and guest presentation require separate qualification.

Still open are WinUI shell integration, Eidos controls, native IME, focus, Narrator, mixed DPI, pointer and touch delivery, GPU fallback, device loss, media, split drops, owner sharing and service verification. The recovery check simulates a damaged file. It does not exercise process termination during a write. The remaining Library and portable file work is tracked in [QUI-228](https://linear.app/quiddance/issue/QUI-228) and [QUI-225](https://linear.app/quiddance/issue/QUI-225).

Behavioral sources were QUI-269 and [Aven’s Folio design](../../docs/FOLIO_DESIGN.md). Implementation sources were Aven `be95c944`, its macOS Library and Canvas host, Aven Canvas `6021e78` native v1 and Eidos `a8f8bab` Canvas kind 2. The native host supplies HINSTANCE and HWND. Canvas owns the scene and Eidos chooses a compatible DX12 or Vulkan adapter. No third-party research was used.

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
