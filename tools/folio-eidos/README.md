# Native Folio controls and canvas

The macOS editor mounts independent Eidos controls and an Eidos GPU canvas in each pane. It uses the [shared design direction](../../docs/FOLIO_DESIGN.md) and the same [canvas session](../../platforms/macos/Sources/AvenUI/FolioCanvas.swift) as the SwiftUI fallback. The browser owns document lifetime, tabs, splits and local storage.

## Aven Armour

Aven supplies its product name to both Lorica factories. The page factory mounts `lorica_ui::page_panel_with_title` as a dedicated detail. The root Back action returns to Page Actions. Nested Back actions stay inside Lorica. The same native library exports the [Lorica controls](https://github.com/quiddance/lorica/tree/144896ff7fdbbe112af0459f66498be76d86002c/ui). Cargo resolves Lorica’s Eidos dependency to the host checkout to preserve one runtime. Aven owns saved settings, the document lifetime, the list worker and the existing site editor. The filter engine stays independent of this UI library.

For a sibling build with Eidos and Custos prepared, run `sh tools/folio-eidos/build.sh` before SwiftPM resolves the package. The normal engine build prepares this host even without Canvas. Aven enables the two surfaces when it finds the built-in host and its `lorica-v1` marker. Builds without Eidos or with a separate module host keep native controls. The pinned standalone workflow below also runs the offscreen Lorica tests.

## Standalone macOS build

Start in a fresh Aven checkout on macOS with Xcode selected, Swift 6.2 or newer, Git, Python 3.14 and rustup. The first build needs network access for public sources and the locked Cargo dependencies. No sibling checkouts, signing identity or Chromium tree are needed to build and test the editor.

```sh
rustup toolchain install 1.96.0 --profile minimal
python3.14 tools/folio_build.py --prepare
python3.14 tools/folio_build.py
python3.14 tools/folio_build.py --test
```

The optional preparation step fetches detached Canvas, Eidos and Custos checkouts under `.local/folio-sdk`. [The build tool](../folio_build.py) verifies the [exact commits and Rust version](pins.json). It stops on a different revision or local changes. Move an outdated checkout aside after checking for work you want to keep, then rerun preparation. Keep the SDK variable private to the build tool. The normal sibling workflow below remains available.

The default command builds the native Canvas library, Eidos toolbar and host, Custos, then optimized AvenUI and CustosGuardian under `.local/folio-sdk/swift`. This is a developer build of the local editor. It does not install or launch a browser, enable sharing or Orbit, or change release settings. The test command builds the debug editor and runs the [required windowless tests](../folio_build.py), including [preview upgrade](../../platforms/macos/Tests/AvenUITests/FolioUpgradeTests.swift) and [workspace rollback](../../platforms/macos/Tests/AvenUITests/FolioRollbackTests.swift). The editor step in [macOS build and tests](../../.github/workflows/ci.yml) uses this command and fails if a required test is absent or skipped.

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

[QUI-269](https://linear.app/quiddance/issue/QUI-269) adds an opt-in local editor and a standalone test. WinUI binds to the [complete Folio API](../../platforms/windows/chromium/folio_bridge.h) from the existing workspace module. A regular bridge built without `AVEN_DESKTOP_FOLIO` leaves the editor unavailable. The local build does not enable file associations, the owner service, a sharing SDK or public links.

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

Use a macOS host. Set `SDK` to the parent of clean `aven-canvas` and `eidos` checkouts at [the pins](pins.json). The [local builder](../windows_folio.py) defaults to the SDK prepared above. Supply absolute paths to the host Swift toolchain’s `usr` directory, its matching Swift SDK for Windows, LLVM’s `bin` directory, the Windows kit root and a versioned MSVC directory. Install the `aarch64-pc-windows-msvc` Rust target for the pinned compiler. If the installed target belongs to `stable`, add `--rust stable`. The builder still checks the compiler version.

~~~sh
python3.14 tools/windows_folio.py --sdk "$SDK" \
  --swift "$SWIFT_USR" --swift-sdk "$WINDOWS_SWIFT_SDK" --llvm "$LLVM_BIN" \
  --kit "$VS_FILES/Windows Kits/10" --kit-version 10.0.28000.0 \
  --msvc "$VS_FILES/VC/Tools/MSVC/14.52.37025"
~~~

The builder compiles Canvas with `cargo rustc --locked --release` and links `release/canvas_render_native.lib` into the desktop bridge. Both Swift modules use `-O`. Only the bridge receives `AVEN_DESKTOP_FOLIO` and the platform-neutral [Canvas header](../../platforms/macos/Sources/CAvenFolio/Folio.h). The builder links the [host fixture](../../platforms/windows/Tests/folio_host.cpp), checks both ARM64 images and verifies the existing desktop and optional Folio exports by name. Use the matched DLL and import library. Do not assign ordinals from older fixtures.

The output is `.local/windows-folio-arm64` under the task worktree. A build refuses an occupied slot. In a disposable guest directory, stage `folio_host.exe`, `AvenCoreDesktopBridge.dll` and the matching Windows Swift and Visual C++ runtimes. Pass a fresh, absolute empty directory to the executable. Run again with a different empty directory and `--render` to require a hidden child HWND, zoom, resize, detach and reattach. These tests deliberately replace files inside their workspace. Retire the guest directory and owned build output after their last test using the [cleanup procedure](../../docs/PLATFORM_DEVELOPMENT.md#build-cleanup).

For a Windows VM where Direct3D 12 uses software rendering, add `--raster` to the command above. This opt-in build outputs to `.local/windows-folio-arm64-raster`. It uses the same pinned Canvas engine, native editor and scene construction. The builder stages a separate manifest and [dependency lock](windows-raster/native.lock) in its scratch directory. The [Windows adapter](windows-raster/lib.rs) draws into a reusable RGBA buffer using [Vello CPU 0.5.0](https://crates.io/crates/vello_cpu/0.5.0) and presents through a Direct3D 11 swap chain on the canvas HWND. It tries the hardware device first and then WARP. This variant also renders local images. The builder checks the pinned native source before staging the media adapter in scratch. The adapter retains uploaded premultiplied RGBA textures as CPU pixmaps until the surface releases them. Use a separate test workspace. Normal builds still select Eidos and do not switch automatically.

The raster build also defines `AVEN_FOLIO_RASTER` for the bridge and links the [Windows image adapter](windows-raster/image.rs). It uses the same [draft commands](src/image_draft.rs) as the macOS Eidos inspector. The host can run the adapter tests with `rustc +1.96.0 --edition 2024 --test tools/folio-eidos/windows-raster/image.rs -o "$SCRATCH/image-tests"` followed by `"$SCRATCH/image-tests"` in an isolated scratch directory. The Windows client requires all three draft exports before offering **Edit image**. The other Windows build keeps image insertion and viewing.

For the integrated shell, use a matching [Windows browser build](../../platforms/windows/README.md#build-and-run) and its WinUI library, stage the same bridge with `--swift-bridge` and use `--aven-desktop-swift`. Never replace a running DLL. A standalone fixture pass does not verify a browser relink or integrated shell behavior.

### Evidence and limits

On 26 December 2026 the windowless C++ fixture passed against real Canvas on Apple silicon. It checked Unicode paste, notes, a pen stroke, cancel, undo, redo, rename, zoom and unchanged titles without a file write, a second window, workspace teardown with clean and unsaved panes, close veto, retry, reopening and a recovered copy. The 37 focused Swift checks passed, including [retry](../../core/Tests/AvenCoreTests/LocalFolioLibraryTests.swift), macOS Library management and native editing.

On 28 December 2026, the QUI-269 worktree based on Aven `fd86e931` used Aven Canvas `c066795`, Eidos `a8f8bab`, Rust 1.96.0, Swift 6.4.2, Clang 24 and the SDK versions above. Both Windows 11 ARM64 test modes passed twice with the release archive. The fixture exercised Unicode text, composition state, notes, pen input, cancellation, undo, redo, a second window, unchanged titles, close veto, retry, reopening and recovery. The render mode also painted, zoomed, resized, detached and reattached the hidden HWND. These checks do not measure interactive frame times. The [tooling tests](../tests/test_windows_folio.py) check compiler pins, release archive selection, feature isolation, the named ABI and failed-build cleanup.

The mounted [WinUI test](../../platforms/windows/Tests/sidebar_spaces_test.cpp) accepts the absolute WinUI DLL and owned fixture directory followed by `--folios`. It creates a disposable document, formats a note, moves it through the child window, measures paint submissions, undoes the drag, zooms, retries a failed save and reopens it. Verify the note, selection, controls and grid in a whole-window capture. A successful render call alone does not establish visibility in a WinUI island.

On 28 December 2026 the Windows 11 ARM64 preview at 1114 × 775 pixels loaded Direct3D 12 and WARP. With a single note, median synthetic pen and zoom frame submissions were 304 and 300 ms respectively. Optimizing Rust alone did not resolve the delays. The Vello CPU and Direct3D 11 candidate measured 1.34 and 2.53 ms on the same workload. The 724 × 687 mounted drag test averaged 0.87 ms per frame over 12 moves. These figures exclude display latency and do not establish physical pointer or hardware performance. A GDI experiment left the canvas blank in the capture and was discarded.

The fixture supplies synthetic events. It does not exercise a physical IME, Narrator, mixed DPI, touch, device loss, automatic failover or process termination during a write. Media insertion, split drops and owner sharing require separate integration. Library management and portable files are tracked in [QUI-225](https://linear.app/quiddance/issue/QUI-225) and [QUI-228](https://linear.app/quiddance/issue/QUI-228).

Behavioral sources were QUI-269 and [Aven’s Folio design](../../docs/FOLIO_DESIGN.md). The original fixture used Aven `be95c944`, its macOS Library and Canvas host, Aven Canvas `6021e78` native v1 and Eidos `a8f8bab` Canvas kind 2. The native host supplies HINSTANCE and HWND. Canvas owns the scene and Eidos chooses a compatible DX12 or Vulkan adapter. No third-party research was used.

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
the native dependencies first. The example origin exercises linkage only.

~~~sh
(
  set -eu
  export AVEN_TESSERA_PATH="$(cd ../tessera && pwd)"
  export AVEN_FOLIO_OWNER_PATH="$(cd ../aven-web/folio-api/owner && pwd)"
  export MACOSX_DEPLOYMENT_TARGET=14.0
  export AVEN_FOLIO_DISTRIBUTION=1 TESSERA_SERVICE_ONLY=1
  export TESSERA_PROVIDER=https://folio.example
  unset AVEN_FOLIO_VIEWER_ORIGIN
  (cd "$AVEN_FOLIO_OWNER_PATH" && cargo build --locked --release --features native --target-dir target/distribution)
  archive="$AVEN_FOLIO_OWNER_PATH/target/distribution/release/libaven_folio_owner.a"
  map="$PWD/.local/owner.map"
  swift build --scratch-path .local/release -c release --product AvenUI -Xlinker -map -Xlinker "$map"
  grep -Fq "$archive(" "$map"
  test "$map" -nt "$archive"
  test .local/release/release/libAvenUI.dylib -nt "$archive"
  python3 tools/macos_private_space.py .local/release/release/libAvenUI.dylib
  swift build --scratch-path .local/release -c release --product CustosGuardian
)
~~~

[QUI-433](https://linear.app/quiddance/issue/QUI-433), 28 December 2026.
Use the same canonical HTTPS origin for the owner adapter, Aven and both
Aven Web workers. The Rust adapter validates the origin and publishes a link
symbol suffixed by the SHA-256 of its UTF-8 bytes. Swift requires the same
symbol. The viewer and owner accessors return the same origin. Both builds
reject the former viewer override.
An archive change also invalidates the compiled client. SwiftPM can reuse an
old link after rebuilding an external static library. If the map or library
check fails, rebuild using a fresh isolated scratch directory and a new map.
Keep the map local because it contains absolute paths. Check the final library
for the two origin accessors and the Folio job entry point, no account, pairing
or sync entry points, and no external Tessera dynamic library. Repeat against
the final signed app before rollout. No production names or release switches
are supplied here.

Local Debug retains its own SDK, service, developer CA and journal credentials.
Use a fresh disposable workspace even if the former two-host build has
withdrawn every publication. Its journal remains bound to that configuration
and the new build cannot reopen it, even if a hostname was reused. Changing
the origin also makes existing sharing credentials unavailable. Never switch an active workspace between
deployments or remove its journal to bypass this protection. A service migration
will need an explicit continuity plan. A shared copy must be withdrawn using
the original configuration. The default release continues to protect local
files even when sharing is unavailable.

The optional Aven Folio owner adapter owns the preview as well as the
distribution protocol. For a preview build run the Folio API build-sdk.sh
in Aven Web, set AVEN_FOLIO_OWNER_PATH and AVEN_TESSERA_PATH as above and
set AVEN_FOLIO_SHARING=1 in a Debug build with the distribution flag unset.
Both adapters require an explicit archive. The local-only editor needs neither.
