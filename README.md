# Aven

A native macOS browser with a Chromium fork, an Objective-C++ and Swift browser framework, and SwiftUI for the interface. The [research policy](AGENTS.md) governs independent implementation and visual design. Product scope and exclusions are in [REQUIREMENTS.md](REQUIREMENTS.md).

[Architecture](docs/ARCHITECTURE.md) describes the framework boundary, ownership, saved state, and application lifecycle.

[Keyboard shortcuts](docs/SHORTCUTS.md) lists Aven’s current defaults, supported commands, and the native Settings editor.

[Content blocking](docs/CONTENT_BLOCKING.md) describes the built-in ad and tracker blocker, independent switches, and per-site exceptions.

[Extension actions](docs/EXTENSION_ACTIONS.md) describes Page Actions' installed-extension tiles, popup hosting, and current compatibility limits.

[Transparency](docs/TRANSPARENCY.md) covers window opacity, grain, animated Space tints, and bundled or custom website styles.

Chromium and the native SwiftUI app now build together, and real web pages render inside Aven. The verification workflow checks the framework, update tools, actual renderer, and saved app copy. A separate, clearly labeled engine-free preview remains available for interface work; that preview does not load websites.

## Structure

| Path | Purpose |
|---|---|
| `Sources/AvenKit` | Local profiles, spaces, tabs, pins, folders, persistence, and engine coordination |
| `Sources/AvenUI` | SwiftUI sidebar, command bar, page host, native window, and renderer smoke harness |
| `Sources/AvenPreview` | Interface preview without an engine |
| `chromium/bridge` | Versioned Objective-C boundary with no Chromium C++ types |
| `chromium/embedder` | Chromium-specific page, profile, callback, and lifecycle implementation |
| `chromium/patches` | Small patch set that installs our native startup integration |
| `chromium/lock.json` | Exact upstream and build-tool revisions |
| `tools/engine.py` | Fast UI development, engine sync, verification, local acceptance, launch, and rollback |
| `updater` | Shared updater helper and signed release feed protocol for [Aven app updates](docs/APP_UPDATES.md) |
| `assets/aven-icon/fold` | Supplied Fold app icon, with ivory as the default |
| `.local` | Ignored source checkouts, tools, build outputs, logs, and verification receipts |

## Local development

The current target is Apple Silicon macOS 14 or newer, with Xcode and its macOS SDK, Python 3, Git, and Rust/Cargo (tested with Rust 1.96.0). Swift package targets require no third-party packages. The native blocker uses a pinned open-source Rust dependency and bundled filter lists.

### Get Chromium after cloning

Clone Aven and sync Chromium:

```sh
gh repo clone aven-browser/aven
cd aven
python3 tools/engine.py sync
```

`sync` reads [chromium/lock.json](chromium/lock.json) and downloads the pinned depot_tools, Chromium source, and Chromium dependencies. It needs network access and at least 100 GiB of free space for the initial sync. The checkout goes under `.local/engines/<commit>/src` and Git ignores it along with the build outputs. The tracked `chromium/` directory contains Aven’s integration code, patch, and build configuration.

### Build and run

Build the interface preview:

```sh
python3 tools/preview.py
open .local/AvenPreview.app
```

The preview has its own local workspace file and runs without a Chromium checkout. To build the browser after syncing Chromium, configure your Apple Development certificate once in `.local/signing.json` as described in [local signing setup](docs/CHROMIUM_UPDATES.md#local-signing-setup), then run:

```sh
python3 tools/engine.py verify
python3 tools/engine.py accept
python3 tools/engine.py run
```

`verify` includes building the engine and SwiftUI library, testing the framework and update tooling, and running the embedded renderer against local HTTP fixtures. It does not accept the build. See [Chromium updates](docs/CHROMIUM_UPDATES.md) for candidate updates and rollback.

After that initial acceptance, use the fast path for everyday SwiftUI and AvenKit changes. Close the previous development Aven window first:

```sh
python3 tools/engine.py dev --run
```

This reuses the verified Chromium runtime at a stable path, builds Swift, runs the small framework tests, and signs and validates the updated app. It skips Chromium compilation, dependency scans, update-tool tests, renderer fixtures, and a second saved-copy fixture run. Add `--smoke` when renderer coverage is useful. Engine, bridge, toolchain, or signing-certificate changes require full `verify` and `accept` again. Development receipts cannot be accepted as Chromium updates.

The development launcher keeps browser data and workspace state under `.local`, separate from the default app's Application Support/Aven state. The preview and renderer fixtures have their own state as well.

Development style tools and commands are documented in [the code style guide](docs/CODE_STYLE.md). Run `make setup-style` once, then `make check-style FILES="path ..."` for read-only checks or `make fix FILES="path ..."` for safe fixes and formatting of your own files. Existing sources have not been reformatted; avoid whole-project writes during concurrent feature work.

Run the small tests independently:

```sh
swift test --scratch-path .local/swift-build
python3 -m unittest discover -s tools/tests -v
```

These commands can pass before Chromium is built. Run the tooling tests when changing the build/update tools; they are optional during UI iteration and mandatory during full engine verification.

## Development limits

The engine uses Chromium's windowless startup mode with Aven's native window. Some legacy menu/window compatibility remains; complete native BrowserWindow integration is required before release. The development configuration uses component builds, so its app depends on libraries in the build directory and is not a distributable release.

Local browser builds use the configured Apple Development certificate. Full privacy/network verification, Developer ID release signing and notarization, distribution updates, and broad browser regression coverage are not complete. Broader extension compatibility and advanced split layouts remain later work.

Downloads use Chromium transfers with aggregate progress, a recent-item hover list, pause/resume/cancel, and a searchable local SQLite index that follows file renames and removals. The sidebar widens for Media, Downloads, Spaces, and Archived Tabs while hiding the web page. Downloads and Media preview the selected file in the content area; Spaces fills the manager view. The bottom arrow animates back to tabs and restores the same page. Folders group pins, can collapse, and preserve their pins when removed. The icon menus deliberately hide their chevrons.

The Space menu supports icons, rename, theme colors, assigning or creating profiles, folders, export into another space’s folder, management, and deletion. Profile reassignment retains tabs and pins and respects unload cancellation. Export currently flattens source folders into one pin folder. Space sharing is excluded; GitHub Live Folders are deferred.

Each space has a favicon-only Essentials grid above its pin list and emoji folders. Tabs drag between Essentials, pins, folders, and regular tabs. Folders expand on click and preview their contents on hover. Context menus edit names, icons and saved pin URLs, copy/share links through macOS, mute pages, duplicate tabs, move them to other/new spaces, remove pins, and open real two-pane split views. Custom pin names survive navigation; cached favicons remain available after a page closes.

Tab and folder names edit inline with Return/blur to save and Escape to cancel. Dropping onto a pin-list tab asks for a name before grouping both into a folder. Folder previews include search and recorded visit recency. Right-click a bottom space icon for its settings; Manage Spaces opens horizontally scrolling columns with the same tab actions, folder controls, and cross-space dragging. Editing another column keeps the current browsing space selected.

## Research

The behavioral research outline records user-facing workflows, sources, limitations, and local screenshot references. [AGENTS.md](AGENTS.md) defines the research boundary. Versioned provenance starts with the initial source import. The outline records unresolved provenance questions from earlier local development.

Chromium's encrypted-media setting remains enabled by default, but Widevine is omitted until licensed provisioning is configured. Websites requiring Widevine cannot play that protected content. The former development opt-in is unavailable; macOS retains common MP4 codecs and the public Clear Key test path.


The address field has separate copy and page-action controls, with Chromium connection information, site permissions, zoom, sharing, save/print, DevTools, and extension management. A subtle line at the content's top shows actual load progress. Folder outlines contain the selected icon and animate open/closed; sidebar controls have fading hover backgrounds, and tab dividers expose Clear. Native corner metadata is preserved for window managers such as Barbar.

Settings (⌘,) includes profile preferences, Traffic Control, Glance, shortcut customization, and web transparency. Glance opens with ⌥⌘N while Aven is active. Its Links setting can register that shortcut globally. Advanced settings open Chromium’s internal pages. See [Quick View notes](docs/QUICK_VIEW.md) and [Aven architecture](docs/ARCHITECTURE.md).

[Picture in Picture](docs/PICTURE_IN_PICTURE.md) uses Chromium's video and Document PiP support, plus a floating live-page fallback for detected WebRTC meetings. Page Actions offers manual entry; automatic entry follows leaving the playing tab or application. Return to Tab restores the source Space and live page. The meeting fallback retains the site's own participants, controls and chat without provider-specific integrations; real-service compatibility still needs verification.

The native menu bar includes dedicated Spaces, Tabs, Archive, Extensions, Window, and Help actions. Web pages use Chromium context menus in Aven’s AppKit hosts, with explicit new-tab commands preserved and AI/cloud entries excluded. See the menu behavior outline and [Aven architecture](docs/ARCHITECTURE.md#native-application-and-page-menus).

A fixed media block above the sidebar’s Space buttons shows media tabs from every Space. Its favicon/title button returns to the live tab. Audio-only rows show previous, play/pause, next, and mute; video rows show mute. The block stays outside the tab list’s scrolling area. See [tab media behavior and verification](docs/TAB_MEDIA_CONTROLS.md).
