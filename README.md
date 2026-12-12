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

On macOS, Aven stores your workspace locally and [blocks ads and trackers](docs/SITE_FEATURES.md#content-blocking) by default. No Aven account is required. You can [import your Spaces, folders, pins and open tabs from Arc](https://github.com/quiddance/aven/blob/61b2fba3cbcbc3bf57b77f396e6a4c3be73e3ca7/docs/ARC_IMPORT.md).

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

## Build from source

The Mac build targets Apple Silicon Macs running macOS 14 or later. You'll need Xcode, Python 3.11 or later, Git, and Rust with Cargo.

### Get Chromium after cloning

```sh
gh repo clone aven-browser/aven
cd aven
python3 tools/engine.py sync
```

The first sync requires at least 100 GiB of free space. It downloads Chromium, its dependencies, and depot_tools at the revisions in [chromium/lock.json](chromium/lock.json). The engine checkout and build outputs live in the ignored `.local/` directory.

### Run the browser

Set up your [Apple Development signing certificate](docs/CHROMIUM_UPDATES.md#local-signing-setup), then build, verify, and launch:

```sh
export AVEN_TEST_SCRATCH="$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")"
python3 tools/engine.py verify
python3 tools/engine.py accept
python3 tools/engine.py run
```

Once you've accepted a build, `python3 tools/engine.py dev --run` reuses its Chromium runtime for Swift changes. [Engine build and update guide](docs/CHROMIUM_UPDATES.md)

### Preview the interface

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

- [Architecture](docs/ARCHITECTURE.md) covers the native app, Chromium integration, and current development limits.
- [Product requirements](REQUIREMENTS.md) and [UI behavior](docs/UI_BEHAVIOR.md) describe how Aven works.
- [Site controls](docs/SITE_FEATURES.md) covers content blocking, site styles, permissions, and browser services.
- [Code style](docs/CODE_STYLE.md) covers formatting and lint checks.
- [Research policy](AGENTS.md) and [source and release checks](docs/PROVENANCE.md) record the project's sources and provenance.
