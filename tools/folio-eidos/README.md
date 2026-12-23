# Native Folio controls and canvas

The macOS editor mounts independent Eidos controls and an Eidos GPU canvas in each pane. It uses the [shared design direction](../../docs/FOLIO_DESIGN.md) and the same [canvas session](../../platforms/macos/Sources/AvenUI/FolioCanvas.swift) as the SwiftUI fallback. The browser owns document lifetime, tabs, splits and local storage.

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
