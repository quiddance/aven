<p align="center">
  <img src="assets/aven-icon/fold/ivory.png" width="104" height="104" alt="Aven app icon">
</p>

<h1 align="center">Aven</h1>

<p align="center">Aven is an independent, privacy-focused browser built on Chromium.<br>
It’s a spiritual successor to Arc.</p>

<p align="center">
  <a href="https://github.com/quiddance/aven/actions/workflows/ci.yml?query=branch%3Amain+event%3Apush"><img alt="Builds and tests on main" src="https://img.shields.io/github/actions/workflow/status/quiddance/aven/ci.yml?branch=main&amp;event=push&amp;label=builds%20%26%20tests"></a>
  <a href="https://github.com/quiddance/aven/actions/workflows/release-check.yml?query=event%3Apull_request"><img alt="Release tests on pull requests" src="https://img.shields.io/github/actions/workflow/status/quiddance/aven/release-check.yml?event=pull_request&amp;label=release%20tests"></a>
  <a href="platforms/macos/chromium/lock.json"><img alt="Pinned Chromium version for macOS" src="https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2Fquiddance%2Faven%2Fmain%2Fplatforms%2Fmacos%2Fchromium%2Flock.json&amp;query=%24.version&amp;label=Chromium&amp;color=4285F4"></a>
  <a href="LICENSE"><img alt="Source license, Apache 2.0" src="https://img.shields.io/github/license/quiddance/aven"></a>
  <a href="https://aven.space/"><img alt="Aven website" src="https://img.shields.io/badge/website-aven.space-14736c"></a>
</p>

<p align="center">
  <a href="https://aven.space/docs">User guide</a> ·
  <a href="docs/ARC_COMPARISON.md">Arc vs. Aven</a> ·
  <a href="#features-by-platform">Features by platform</a> ·
  <a href="ROADMAP.md">Roadmap</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="docs/SHORTCUTS.md">Keyboard shortcuts</a> ·
  <a href="https://aven.space/discord">Discord</a>
</p>

On macOS, Aven stores your workspace locally and [blocks ads and trackers](docs/SITE_FEATURES.md#content-blocking) by default. No Aven account is required. You can [import your Spaces, folders, pins and open tabs from Arc](docs/ARC_IMPORT.md).

<!-- Screenshot source: the user-supplied Aven capture from 7 December 2026, copied unchanged from aven-web/public/aven-window.webp. See assets/readme/README.md for provenance. -->
![Aven on macOS with a Travel Space, trip-planning tabs, Booking.com and Airbnb Essentials, and the Kyoto City Official Guide open beside the sidebar](assets/readme/aven-window.webp)

## Features by platform

Aven will launch on macOS first. Windows, Linux, iOS, Android and iPadOS will follow. See the [Roadmap](ROADMAP.md) for each platform’s milestones.

The desktop apps use Chromium. The iPhone and iPad apps use WebKit.

**✓** Included in the development version · **—** Currently unavailable

| Feature | macOS | Windows | Linux | iOS | Android | iPadOS |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| Tab navigation | Sidebar | Sidebar | Sidebar | Drawer | — | Sidebar or drawer |
| Command bar | ✓ | ✓ | ✓ | ✓ | — | ✓ |
| Spaces and profiles | ✓ | ✓ | ✓ | ✓ | — | ✓ |
| Essentials, pins and folders | ✓ | ✓ | ✓ | ✓ | — | ✓ |
| Split View | ✓ | ✓ | ✓ | ✓ | — | ✓ |
| Quick View | ✓ | ✓ | — | ✓ | — | ✓ |
| Glance | Window | Window | — | Sheet | — | Sheet |
| Downloads and archived tabs | ✓ | ✓ | ✓ | ✓ | — | ✓ |
| Workspace backup and restore | ✓ | — | — | ✓ | — | ✓ |
| Private browsing | Window | Window | — | Mode | — | Mode |
| Lockable Private Spaces | ✓ | Conditional | Conditional | — | — | — |
| Ad and tracker blocking | ✓ | ✓ | — | ✓ | — | ✓ |
| Website styles | CSS editor | CSS editor | — | CSS import¹ | — | CSS import¹ |
| Reader | ✓ | — | — | ✓ | — | ✓ |
| Live Folders | ✓ | — | — | — | — | — |
| Dynamic Essentials | ✓ | — | — | — | — | — |
| Space VPN | ✓ | — | — | — | — | — |

Private browsing is temporary. Private Spaces persist and can be locked. On Windows and Linux, they require a compatible storage setup.

¹ Website styles on iPhone and iPad require iOS or iPadOS 18.4 or later and a folder containing a manifest and CSS files.

## Community

Visit [aven.space](https://aven.space/) or join us on [Discord](https://aven.space/discord) to ask a question, share your setup, or talk about what you’d like to see in Aven.

- [Report a security issue privately](SECURITY.md) if you think a bug could expose data or put someone at risk.
- [Report a bug](https://github.com/quiddance/aven/issues/new?template=bug_report.yml) with your Aven version, operating system and steps to reproduce it.
- [Contribute to Aven](CONTRIBUTING.md) and read our [code of conduct](CODE_OF_CONDUCT.md).

## License and source materials

Aven-owned source code is licensed under the [Apache License, Version 2.0](LICENSE).
See [NOTICE](NOTICE) for attribution. This grant excludes artwork, including embedded
images, icons and fonts. Aven and Quiddance names, logos and marks remain reserved.
Earlier releases retain the terms distributed with them.

Third-party code, data and artwork keep their own licenses. This includes upstream
Chromium and its dependencies, code in patches governed by an upstream license,
and files with their own license headers. The Windows private profile GCM and
LevelDB patches include new files under Chromium's BSD-style terms. Preserve
the [component notices](docs/PROVENANCE.md#bundled-content-and-licenses) for icons,
styles, imports and filter lists. [Brave adblock-rust](chromium/adblock/THIRD_PARTY_NOTICES.txt)
remains under MPL 2.0. Its notice links to the exact crate source.

Aven for macOS uses OpenConnect under GNU LGPL 2.1 and Chromium’s FFmpeg under GNU LGPL 2.1 or later.
Chromium also includes libusbx under LGPL 2.1, portions of Blink under the WebKit license terms,
Hunspell under MPL 1.1 and Symphonia under MPL 2.0. See the component notices in the source kit.
The LGPL covers the applicable libraries and their use in Aven. You may modify Aven for your own use and
reverse engineer it to debug those modifications. On Apple silicon, VideoToolbox handles H.264 playback and WebRTC, and AudioToolbox decodes AAC.
The Mac build excludes OpenH264 and the FFmpeg H.264 and AAC decoders.
See **About Aven → Open Source Acknowledgments** for credits and license texts.

Find the source archive for your version under [Releases](https://github.com/quiddance/aven/releases).
The [relinking guide](docs/RELINKING.md) explains how to rebuild the Chromium framework or substitute a
compatible VPN library in a separate copy. The Aven source for each release is also available at its Git tag.

## Build from source

[Shared core](core/Sources) · [macOS](platforms/macos/Sources) · [Windows](platforms/windows) · [Linux](platforms/linux) · [iPhone and iPad](platforms/ios/Sources)

For iPhone and iPad, see the [WebKit build guide](platforms/ios/README.md). With Xcode, XcodeGen and the sibling Custos checkout, run `make build PLATFORM=ios-simulator`.

### macOS

The Mac build targets Apple Silicon Macs running macOS 14 or later. You'll need Xcode, Python 3.11 or later, Git, and Rust with Cargo.

After cloning, [install and enable the Aven build guard](docs/BUILD_SESSIONS.md#host-guard) before building. One setup covers this clone and its linked worktrees. The guide includes zsh activation, the Codex hook, verification and removal.

#### Get Chromium after cloning

```sh
gh repo clone quiddance/aven
gh repo clone quiddance/custos
cd aven
python3 tools/engine.py sync
```

Keep the [Custos](https://github.com/quiddance/custos) checkout beside the browser checkout. macOS builds link its Custos Rust library and Swift APFS/Keychain adapter. `tools/engine.py` builds the locked, offline Rust dependencies and records SDK source hashes; populate the Cargo cache explicitly before an offline build. Direct Swift builds/tests first need `MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --locked` in `../custos`.

The first sync requires at least 100 GiB of free space. It downloads Chromium, its dependencies, and depot_tools at the revisions in [platforms/macos/chromium/lock.json](platforms/macos/chromium/lock.json). The engine checkout and build outputs live in the ignored `.local/` directory.

#### Run the browser

Set up your [Apple Development signing certificate](docs/CHROMIUM_UPDATES.md#local-signing-setup). Run `verify` and `dev` in an [isolated host session](docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop). Both run Swift tests that open windows. The launch commands use persistent development data.

```sh
export AVEN_TEST_SCRATCH="$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")"
python3 tools/engine.py verify
python3 tools/engine.py accept
python3 tools/engine.py run
```

Once you've accepted a build, `python3 tools/engine.py dev --run` reuses its Chromium runtime for Swift changes. [Engine build and update guide](docs/CHROMIUM_UPDATES.md)

For daily use, open `/Applications/Aven.app`. The managed Mac launcher uses this same path for updates and rollback. For testing and debugging, use a separate candidate with disposable browser data. See [macOS launch paths](docs/CHROMIUM_UPDATES.md#macos-launch-paths) for headless tests, diagnostics and launches with saved profile overrides.

Use these targets only when you're ready to open or replace the installed Mac snapshot. For tests, use a [separate candidate](docs/CHROMIUM_UPDATES.md#testing-and-debugging).

```sh
make macos-build  # Build the Swift UI/core, sign, and relaunch with the saved profile
make macos-run    # Open the latest built snapshot; no browser rebuild
```

The targets preserve the snapshot's profile and workspace, reopen an existing instance, and keep one rollback. A build failure leaves the running browser intact. Normal quit and unsaved-page confirmations still apply. These are incremental targets for a qualified Chromium/Custos build; native or SDK changes require separate qualification. Installed Homebrew Python is selected when macOS's system Python is too old.

### Windows Custos package

Every Windows runtime bundles the matching `custos.dll`, its Windows adapter, and license/build receipts. Build the private SDK with SQLite enabled from the existing Visual Studio developer environment for the target architecture:

```powershell
python tools/windows_custos.py build ..\custos --arch arm64 --target-dir ..\custos\target\windows --cargo <rust-toolchain>\bin\cargo.exe
python platforms/desktop/build.py <chromium-src> windows --arch arm64 --custos-sdk ..\custos\target\windows\aarch64-pc-windows-msvc\package
```

Use `--arch x64` and the `x86_64-pc-windows-msvc` package for x64. Rust and both target standard libraries must already be installed; the tool does not install dependencies. Package creation checks the actual DLL's architecture, public exports, ABI1, SQLite journal creation/reopen, C ABI fixture, source stability and dependency notices. Staging rejects an incomplete or mismatched package. A missing or damaged installed SDK disables private storage; it is not a supported delivered package. These build checks do not qualify the native storage backend or clear a release for publication.

### Preview the macOS interface

For the local Folio editor, follow the [standalone build and test guide](tools/folio-eidos/README.md#standalone-macos-build). It pins the native dependencies and runs without sibling checkouts.

The preview opens the native interface without downloading Chromium.

```sh
python3 tools/preview.py
open .local/AvenPreview.app
```

For [local Folios](docs/UI_BEHAVIOR.md#local-folios-on-macos-development-candidate), place matching `aven-canvas` and `eidos` checkouts beside this checkout. The native renderer requires `eidos/crates/eidos-canvas` next to the canvas checkout, including when you override its path. Use Swift 6.2 or newer. See the [native editor guide](tools/folio-eidos/README.md). The macOS build and preview tools detect `../aven-canvas/render/src/folio.rs` or accept an absolute `AVEN_CANVAS_PATH` pointing at its root. They build its locked Rust static library before SwiftPM. Without the canvas checkout, Folios are hidden. The dedicated preview opens directly in Folios on its default isolated workspace. Production browser startup and custom preview workspace paths retain their regular entry flow.

After building the preview, run `make build-test SUITE=folio` on a Metal-capable Mac. The preview uses `.local/preview-workspace.json.folios/` for documents. Preserve this directory across preview rebuilds. For the floating [Eidos toolbar](tools/folio-eidos/README.md), place `eidos` beside this checkout before building the preview. Without Eidos, Folios use the SwiftUI fallback. See the [cross-platform design guide](docs/FOLIO_DESIGN.md).

Before syncing the engine, use [disposable sessions](docs/BUILD_SESSIONS.md) for focused checks. Keep the full Swift suite in an isolated session. On your regular desktop, select reviewed non-window tests only.

```sh
make build-status
swift test --filter 'ModuleSettingsTests|ModuleRegistryTests'
python3 -m unittest discover -s tools/tests -v
```

## Project docs

- [Platform development](docs/PLATFORM_DEVELOPMENT.md) covers task worktrees, shared behavior, independent review and the merge required before the next task.
- [Architecture and repository layout](docs/ARCHITECTURE.md) cover the shared core, platform clients, and Chromium integration.
- [Product requirements](REQUIREMENTS.md) and [UI behavior](docs/UI_BEHAVIOR.md) describe how Aven works.
- [Desktop feature parity](docs/FEATURE_PARITY.md) maps macOS workflows to the Windows and Linux ports.
- [Managed services](docs/MANAGED_SERVICES.md) explains how to opt into Tessera on macOS. Standalone builds work without it.
- [Site controls](docs/SITE_FEATURES.md) covers Aven Armour, content blocking, site styles, permissions, and browser services.
- [Code style](docs/CODE_STYLE.md) covers formatting and lint checks.
- [Research policy](AGENTS.md) and [source and release checks](docs/PROVENANCE.md) record the project's sources and provenance.
