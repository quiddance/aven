# Compatibility and verification

The acceptance condition is the existing Swift and browser suites passing as-is in a freshly built signed macOS browser. New portable tests are additive. Frozen test paths and the C++/Objective-C++ runtime contracts below are part of the migration's input.

## Baseline observed on 12 November 2026

- The checkout had no `HEAD`. Its engine lock pins Chromium `158.0.8127.18` at `6449d9f9a6a906edff724b7b220199b3fde4615c` for Apple Silicon. `AvenBridge.h` reports ABI 33. The older ABI reference in `docs/CHROMIUM_UPDATES.md` is historical.
- `python3 -B -m unittest discover -s tools/tests -v` passed all 34 tests. `go -C updater test ./...` passed all four tests with loopback available. An offline build from the cached locked Rust dependencies passed all three adblock tests using a temporary target directory.
- The unchanged Swift suite passed all **228 tests** with normal macOS host access and `AVEN_TEST_SCRATCH` set to a disposable directory under the checkout's `.local`. A default-scratch attempt failed to open SQLite in three import tests, and a `/private/tmp` scratch attempt still failed in `testDirectGeckoImportUsesCommittedWALAndKeepsOnlyBookmarkRoots`. The checkout-local scratch run passed all three. This verifies the runner setup on this host. The SQLite error alone does not establish the underlying cause. Preserve the no-follow validation.
- The local accepted and development receipts have source and native fingerprints that differ from the reviewed checkout. The current engine workspace's full verification receipt reports `passed: false`, and its reason was not established. A fresh signed-browser verification was outside the completed baseline checks. Phase 0 needs that result before comparing renderer behavior.

## Freeze the existing tests

Keep the 16 AvenKit and 26 AvenUI test files, Python test sources, existing Go and Rust test cases, all browser fixtures, `tools/smoke.py`, and the in-app `platforms/macos/Sources/AvenUI/EngineSmoke.swift` driver unchanged. Preserve target/module names and test-visible initializers, methods, setters, publisher projections, native access and reference identities. Portable tests go in `core/Tests/AvenCoreTests`. Do not add skips, relax expected results, or change E2E selectors, labels, check IDs, timeout or fixture inputs as part of extracting the core.

The completed [phase 0 baseline](README.md#phase-0-completion-12-november-2026) freezes **62 files** at digest `f3179d9f7affb590833216878750312542fd6388d39b1ac4620305b348fc6b16`. The baseline includes 229 legacy Swift tests and the approved in-app smoke setup adjustments. Existing assertions, check IDs, test cases, and fixture files are preserved.

The [final phase](README.md#phase-6-completion-12-november-2026) verifies the approved phase 1 setup and separately published fixture README at digest `39caeacd7e1acb6a508a47082033957f774bead36da02e80c5b4e74c788da2b0`. The original test logic, targets, fixture payloads, and check IDs were preserved.

Those historical digests include the paths used at the time. The script below uses the current layout, so compare historical digests on the corresponding historical tree.

Rust test cases live in `chromium/adblock/src/lib.rs`, which is outside this extraction. Freeze that source separately at phase 0 if comparing by hash. Save individual path hashes before editing so any divergence is locatable. Run this from the root before and after each phase. It excludes the new portable target's tests and Python caches.

```sh
python3 - <<'PY'
from pathlib import Path
from hashlib import sha256

directories = ('platforms/macos/Tests/AvenKitTests', 'platforms/macos/Tests/AvenUITests', 'tools/tests', 'tools/fixtures')
paths = {Path('platforms/macos/Sources/AvenUI/EngineSmoke.swift'), Path('tools/smoke.py')}
paths.update(Path('updater').glob('*_test.go'))
for directory in directories:
    paths.update(p for p in Path(directory).rglob('*')
                 if p.is_file() and '__pycache__' not in p.parts and p.suffix != '.pyc')
manifest = ''.join(f'{p.as_posix()} {sha256(p.read_bytes()).hexdigest()}\n' for p in sorted(paths))
print(len(paths), sha256(manifest.encode()).hexdigest())
PY
```

Use the pre-migration source as the comparison point if other contributors legitimately update the suites before work begins. Record and review the changed files and establish a fresh baseline before starting the extraction. Avoid concurrent source edits while the verifier is fingerprinting the tree. The [engine tool](../tools/engine.py) includes core and macOS sources and tests, the package manifest, bridge, patches, and fixtures in the input fingerprint and checks it again after smoke.

## Baseline and gates

| Gate | Command from browser root | Expected result |
|---|---|---|
| Existing Swift unit and UI tests | `swift test --scratch-path .local/swift-build` with the fixture environment below | All 147 existing AvenKit and 82 existing AvenUI XCTest methods pass. Include any new macOS core tests in the run. |
| Python tooling | `python3 -m unittest discover -s tools/tests -v` | All 34 tests pass. |
| Go updater | `go -C updater test ./...` | Module tests pass, including the local TLS signed-feed case. Needs loopback. |
| Rust blocker | `cargo test --locked --manifest-path chromium/adblock/Cargo.toml` | Existing blocker tests pass. `engine.py verify` also invokes the locked test/build through `build_adblock`. |
| Quick macOS iteration | `python3 tools/engine.py dev --smoke` | Full Swift suite passes and current signed development app passes the default renderer smoke. Requires an accepted engine matching current native inputs. |
| Full signed browser | `python3 tools/engine.py verify` | Build and signing succeed, Swift/Python and native prerequisites pass, and the 95-check renderer run passes on both candidate and saved copy. The saved copy also runs the website-profile checks. A fresh passing receipt is written. |
| Portable core, native host jobs | `swift test --scratch-path .local/aven-core-build` | On Linux/Windows the planned manifest builds and tests the portable core. On macOS this command can also build existing targets. Establish the command with the new target and run it on each host, in addition to the unchanged macOS suite. |
| Scoped style | `make lint FILES="path ..."` and `make format-check FILES="path ..."` | Checks pass for changed files. Run `make setup-style` if needed. |

Prepare the fixture environment in the same shell before running Swift or the full verifier. The variable is already supported by `ProfileDataImportTests.swift:239–247` and requires zero changes to the tests. Make a new directory for each independently running job. Use the normal macOS GUI/clipboard permissions and loopback in the verification session.

```sh
mkdir -p .local
AVEN_TEST_SCRATCH=$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")
export AVEN_TEST_SCRATCH
```

Use a development signing identity and an available Apple Silicon macOS desktop for signed checks. Full verification uses the workflow in `docs/CHROMIUM_UPDATES.md` and `tools/engine.py:588–644`. If the checkout or signing setup is missing, establish it through the documented `sync` and signing setup before verification. Run `dev --smoke` only when `engine.py:464–480` accepts the native fingerprint. For a phase gate without that prerequisite, run `verify` or use `python3 tools/engine.py build` followed by `tools/smoke.py` against the exact freshly built signed app, with the full verifier still required at the end. A development or standalone candidate run covers one runtime build. The full verifier also tests the saved copy. `accept` changes the accepted build pointer and lock and is a separate operation.

Run the remaining focused modes serially on the newly verified signed app. The command below obtains the saved-copy app and version from the same fresh passing receipt. It keeps using the existing Python runner and fixture assertions.

```sh
aven_commit=$(python3 -c 'import json; print(json.load(open("platforms/macos/chromium/lock.json"))["commit"])')
aven_receipt=".local/engines/$aven_commit/verification.json"
aven_app=$(python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); assert r["passed"] is True; print(r["app"])' "$aven_receipt")
aven_version=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["lock"]["version"])' "$aven_receipt")
for aven_mode in --roadmap-only --website-profiles-only --quick-view-hover-only --developer-mode-only --tab-media-only --pip-only; do
    python3 tools/smoke.py "$aven_app" "$aven_version" "$aven_mode" || exit 1
done
```

| Runtime run | Existing checks the migration must preserve |
|---|---|
| Default, candidate and frozen, 95 each | Chromium/bridge version, live renderer and native host, navigation/Find/zoom, certificates, context menus, native window/menu/shortcut behavior, sidebar and library, profile/cookie/private isolation, split drag and focus, content blocking and transparency, extension actions and consent, download progress/index/file identity, settings/history, Glance/Quick View, media/PiP, site permissions, encrypted media and DevTools. The exact set is in `tools/smoke.py:462–558`. |
| `--roadmap-only`, 6 | Bridge, mirrored windows, navigation restoration, Reader, native Autofill settings, rapid window resizing. |
| `--website-profiles-only`, 3 | Bridge, storage isolation, redirect before request and existing profile-routing fixture behavior. |
| `--quick-view-hover-only`, 6 | Bridge, trigger, fill, isolated profile, live promotion, style isolation. |
| `--developer-mode-only`, 6 | Bridge, toolbar, screenshot, region interaction, developer tools and permission bubble. |
| `--tab-media-only`, 4 | Bridge, audio controls, video controls, tab media lifecycle. |
| `--pip-only`, 14 | Bridge and existing PiP behaviors, including audio/video, document and meeting PiP, return to Space, focus and dismissal. |

The runner checks `passed`, exact check names, Chromium version and zero requests to the untrusted TLS fixture. `tools/smoke.py:349–441` creates disposable workspace/profile/download paths and uses loopback and a mock Keychain. The in-app harness drives native windows, focus, pointer input and Finder activation. Run it on an unlocked GUI session and keep concurrent GUI fixture jobs off the same desktop. Keep the current user workspace and accepted app separate. Capture check names and errors on failure. An unverified or older artifact is insufficient evidence for the current checkout.

### Unchanged test coverage by slice

| Slice | Existing Swift tests to consult during implementation |
|---|---|
| Models and persisted state | `WorkspaceTests`, `WorkspaceMigrationTests`, `PreferencesTests`, `SpaceThemeTests`, `WebsiteProfileTests`, `PinnedSectionTests` |
| Commands, navigation and sidebar data | `AvenStoreTests`, `CommandBarTests`, `ShortcutTests`, `CommandBarResultTests`, `CommandBarInputTests`, `SidebarControlsTests`, `SidebarTabRevealTests`, `SidebarHoverTests`, `SpaceHeaderTests`, `ButtonLayoutTests` |
| Placement and rendering compatibility | `TabDragTests`, `TabDropGeometryTests`, `TabDropLocationTests`, `TabRowMotionTests`, `EssentialsLayoutTests`, `SplitGeometryTests`, `WindowHoverRegionTests`, `AvenPopoverTests`, `BrowserBackgroundTests` |
| Engine and auxiliary ownership | `QuickViewTests`, `QuickViewTabButtonTests`, `ConnectionSecurityTests`, `MediaControlsTests`, `ExtensionActionsTests`, `AvenPromptTests` |
| Settings, onboarding and tools | `SettingsWindowTests`, `OnboardingTests`, `AboutWindowTests`, `ScreenshotCaptureTests`, `ContentBlocking` cases in `AvenStoreTests`, `SiteCleanupTests`, `TransparencyTests`, `StyleCatalogUpdateTests` |
| Storage and updates | `DownloadIndexTests`, `ProfileDataImportTests`, `BrowserUpdaterTests`, `BrowserUpdateUITests` |

## Phase gate procedure

Run from the browser repository root. Use the checkout-local `AVEN_TEST_SCRATCH` setup in [Baseline and gates](#baseline-and-gates) for every macOS test shell. The step commands in each phase use XCTest filters for feedback. A phase gate uses the unfiltered suite and compares the legacy test fingerprint from phase 0. Read the relevant [current UI behavior](../docs/UI_BEHAVIOR.md) and [design principles](../DESIGN.md) before changing a user-facing path. Keep observable behavior and test selectors compatible. Refresh affected behavior-document source references under [AGENTS.md](../AGENTS.md#ui-behavior-and-design-documentation).

1. Check the frozen test hashes, including the Rust test source from phase 0. Verify the intended production paths are in the phase's scope. Run the scoped style commands for the changed source paths and the complete `swift test --scratch-path .local/swift-build` on macOS. A skipped legacy test, a missing suite, or a changed E2E fixture fails the gate.
2. Build and test the current signed app with `python3 tools/engine.py verify`. Use a normal desktop session and the documented signing setup. Keep the checkout stable through the receipt and all focused runs. `dev --smoke` is an iteration shortcut only when accepted native inputs match. Its receipt has a different contract and cannot satisfy a full phase gate. The full verifier also runs the unfiltered Swift and Python suites, builds the locked Rust blocker, and exercises both the candidate and frozen app. It leaves the accepted runtime pointer unchanged.
3. Resolve the saved-copy app from this phase's verification receipt and validate it against the current source fingerprint and recorded artifact digests. The stdout of this Python command contains the app path and Chromium version on separate lines. On fingerprint or artifact mismatch, build and verify again before running focus modes.

   ```sh
   python3 -B - <<'PY'
   import json
   import sys
   from pathlib import Path
   sys.path.insert(0, 'tools')
   import engine
   lock = engine.read_lock(Path('platforms/macos/chromium/lock.json'))
   receipt = json.loads((engine.workspace(lock) / 'verification.json').read_text())
   engine.validate_receipt(receipt, lock, engine.inputs(lock))
   print(receipt['app'])
   print(lock['version'])
   PY
   ```

4. Set `aven_app` and `aven_version` to those two values. Run each required mode listed in the phase as `python3 tools/smoke.py "$aven_app" "$aven_version" --mode-name` in sequence. See [Baseline and gates](#baseline-and-gates) for the all-modes loop used in phases 0 and 6 and the expected check sets. Every invocation must exit zero. A successful renderer result has `passed: true`, the exact original check set and the pinned version, with no requests to the untrusted TLS fixture. The driver enforces these conditions.
5. Record the phase, source revision or fingerprint, frozen manifest hash, Mac OS and toolchain, test commands and counts, receipt location and artifact path, focused flags and results. Preserve the phase's result and fingerprint before a later verify replaces the workspace receipt. Keep machine credentials and signing identifiers out of shared notes. A stale receipt, unavailable host, failed check, or environmental skip stays open in the handoff. Repeat the same gate after correcting its cause.

## Engine and host contracts

| Contract | Source and invariant |
|---|---|
| Bootstrap and ABI | `aven_engine.mm:3551–3616` dynamically loads `AvenUI.dylib` and uses exported start, quit, reopen, URL, shutdown and web-prompt functions. Keep exported names, arguments, lifetime and URL queue ordering. `AvenStore.swift:110–179` installs a single weak event sink per engine after ABI validation. Keep ABI 33 during the Swift extraction. |
| Synchronous decisions | `AvenBridge.h:157–167` has synchronous replies for link opens, website profile routing and both Escape paths. `AvenStore.swift:1540–1557` returns cancellation synchronously, defers replacement until the throttle returns, then rechecks the active assignment. `aven_engine.mm:4011–4084` restricts what may reopen. Preserve web-initiated opaque initiator behavior at `aven_engine.mm:2073–2092` and private/internal/hover exclusions. |
| Creation, adoption, and close | `aven_engine.mm:3421–3524` can return immediately or after profile creation and keeps profile contexts alive. Renderer-created pages arrive as existing contents with opener/foreground/link metadata. `AvenStore.swift:1499–1523,1661–1716` validates adoption and rejects stale creation. `aven_engine.mm:989–1009,2378–2390` separates unload permission from actual close. Preserve preflight veto, no partial commit, race handling, original page ID cleanup and callback order. |
| Windows and surface ownership | `RegularWindows.swift:77–149` keeps one displayed host for each live page and independent window selection. `PageHost.swift:61–102` reparents the same `NSView`; geometry changes only when attached. Chromium `WasShown`/`WasHidden` in `aven_engine.mm:2260–2273` affect PiP and credential prompts. A native view can be hidden for presentation while page lifetime remains intact. |
| Trust and authority | `AvenBridge.h:44–72` exposes extension popup surfaces and request objects. Keep native object lifetime and request identity in trusted adapters. `aven_engine.mm:3831–3860` enforces permission response rules. Chromium owns extension/private authorization, origin and certificate facts, credential storage, navigation, validated profile pref writes (`3253–3409`), and context-menu policy (`3925–3964`). Project those outcomes to the UI. |
| Downloads and files | `aven_engine.mm:2446–2482,2724–2763` provides profile-qualified IDs, danger/insecure state, and engine action revalidation. Preserve the independent file identity/bookmark check in `DownloadIndex.swift:74–96,140–160,187–191` before local preview, open or reveal. |
| Packaged resources | `tools/engine.py:43–51,401–418,499–515` stages `AvenUI.dylib` and `Aven_AvenKit.bundle/Resources` including transparency data and third-party notices. Keep resource loading working both in SwiftPM tests and in the signed app. An additional dylib would require staging, signing and artifact tracking. |

## Final acceptance

1. Recompute the frozen suite digest. It matches the agreed phase 0 baseline. Confirm the existing Swift test target names and discovered test counts remain intact.
2. Run the full Swift, Python, Go and Rust gates on the final sources. The new portable target passes on all three native hosts. Exercise a minimal C caller as well if a foreign client interface was added.
3. Run `python3 tools/engine.py verify` on the signed macOS runner. Check that the new receipt matches the final source and records all existing checks. Run the focused mode loop against its frozen build. The existing default and focused scripts check exact results.
4. Record the commit or source fingerprint, SDK/OS/engine version, test results, receipt path and any approved native capability gaps in the handoff. If failures remain, identify each failing check and distinguish a baseline/environment issue from a regression with a matching pre-migration run.
