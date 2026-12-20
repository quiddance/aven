<p align="center">
  <img src="assets/aven-icon/fold/ivory.png" width="104" height="104" alt="Aven app icon">
</p>

<h1 align="center">Aven</h1>

<p align="center">Aven is an independent, privacy-focused browser built on Chromium.<br>
It’s a spiritual successor to Arc.</p>

<p align="center">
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

Join us on [Discord](https://aven.space/discord) to ask a question, share your setup, or talk about what you’d like to see in Aven.

Something not working? [Report a problem](https://github.com/quiddance/aven/issues/new?template=bug_report.yml). Include your Aven version, operating system, and the steps that led to it. The form has room for screenshots and logs if they help.

## License and source materials

Aven-owned source code in this repository is subject to the [Mozilla Public License 2.0](LICENSE).
This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
Changes to covered files distributed in executable form must also be made available in source form under the MPL.
Separate third-party code, including upstream Chromium, keeps its own terms. The MPL grant excludes
Aven and Quiddance names, marks, logos and artwork. Other artwork and marks remain subject to their
owners’ terms. See [provenance](docs/PROVENANCE.md).

Aven for macOS uses OpenConnect under GNU LGPL 2.1 and Chromium’s FFmpeg under GNU LGPL 2.1 or later.
Those terms cover the libraries and their use in Aven. You may modify Aven for your own use and
reverse engineer it to debug those modifications. On Apple silicon, VideoToolbox handles H.264 playback and WebRTC, and AudioToolbox decodes AAC.
The Mac build excludes OpenH264 and the FFmpeg H.264 and AAC decoders.
See **About Aven → Open Source Acknowledgments** for credits and license texts.

Find the source archive for your version under [Releases](https://github.com/quiddance/aven/releases).
The [relinking guide](docs/RELINKING.md) explains how to rebuild the media framework or substitute a
compatible VPN library in a separate copy. The Aven source for each release is also available at its Git tag.

## Build from source

[Shared core](core/Sources) · [macOS](platforms/macos/Sources) · [Windows](platforms/windows) · [Linux](platforms/linux) · [iPhone and iPad](platforms/ios/Sources)

For iPhone and iPad, see the [WebKit build guide](platforms/ios/README.md). With Xcode, XcodeGen and the sibling Custos checkout, run `make build PLATFORM=ios-simulator`.

### macOS

The Mac build targets Apple Silicon Macs running macOS 14 or later. You'll need Xcode, Python 3.11 or later, Git, and Rust with Cargo.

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

Set up your [Apple Development signing certificate](docs/CHROMIUM_UPDATES.md#local-signing-setup), then build, verify, and launch:

```sh
export AVEN_TEST_SCRATCH="$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")"
python3 tools/engine.py verify
python3 tools/engine.py accept
python3 tools/engine.py run
```

Once you've accepted a build, `python3 tools/engine.py dev --run` reuses its Chromium runtime for Swift changes. [Engine build and update guide](docs/CHROMIUM_UPDATES.md)

For daily use, open `/Applications/Aven.app`. The managed Mac launcher uses this same path for updates and rollback. For testing and debugging, use a separate candidate with disposable browser data. See [macOS launch paths](docs/CHROMIUM_UPDATES.md#macos-launch-paths) for headless tests, diagnostics and launches with saved profile overrides.

For the current local Mac snapshot:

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

The preview opens the native interface without downloading Chromium.

```sh
python3 tools/preview.py
open .local/AvenPreview.app
```

You can also run the Swift and tooling tests before syncing the engine.

```sh
mkdir -p .local
export AVEN_TEST_SCRATCH="$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")"
swift test --scratch-path .local/swift-build
python3 -m unittest discover -s tools/tests -v
```

## Project docs

- [Platform development](docs/PLATFORM_DEVELOPMENT.md) defines dedicated worktrees, required updates from main, and commits and pushes after user confirmation.
- [Architecture and repository layout](docs/ARCHITECTURE.md) cover the shared core, platform clients, and Chromium integration.
- [Product requirements](REQUIREMENTS.md) and [UI behavior](docs/UI_BEHAVIOR.md) describe how Aven works.
- [Desktop feature parity](docs/FEATURE_PARITY.md) maps macOS workflows to the Windows and Linux ports.
- [Managed services](docs/MANAGED_SERVICES.md) explains how to opt into Tessera on macOS. Standalone builds work without it.
- [Site controls](docs/SITE_FEATURES.md) covers content blocking, site styles, permissions, and browser services.
- [Code style](docs/CODE_STYLE.md) covers formatting and lint checks.
- [Research policy](AGENTS.md) and [source and release checks](docs/PROVENANCE.md) record the project's sources and provenance.
