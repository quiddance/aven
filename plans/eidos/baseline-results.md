# First reference run · QUI-508

**Incomplete.** Results on 30 December 2026 from unmodified Aven application sources and [smoke runner](../../tools/smoke.py) at `298ad260`. The migration worktree at `2a8ad69e` differed only in documentation. The next main revision `ec115296` changed only Intel CI documentation. These observations cover the reference, before Eidos migration. See [execution instructions](baselines.md).

## macOS

**26 of 27 smoke routes now have a passing run.** Two of those, the default sequence and Developer Mode, failed in the first batch and passed in the [repeat checks](#mac-smoke-repeat-checks--31-december-2026). Keep both failures open as intermittent. The [attended Private Space run](#attended-private-space--31-december-2026) reached the sleep checkpoint. Guest sleep remains blocked. The VPN matrix is separate.

Apple silicon host, macOS 26.5, Python 3.14, Chromium 159.0.8154.113. The signed build receipt's source tree was `4085fead613676c6e8fba5bc8eee4940997a7a1f`. Compared the Mac application, engine inputs, shared core, modules, assets, network, package manifest, smoke source and fixtures against the reference. No differences in those inputs. Used the standard isolated staging slot under the engine operation lock with independent copies, checked relocated artifact digests and signature before launch. Each run used disposable data. No user profile or installed executable was used for E2E.

Each passing invocation reported the expected Chromium version, `passed=true`, the hidden-window protocol and the expected [check names](baseline-smoke.md). Counts include repeated checks across invocations. Elapsed seconds include launch and teardown.

| Selector with explicit headless mode | Result | Checks | Seconds |
| --- | --- | ---: | ---: |
| `--arc-import-only` | Passed | 6 | 173.05 |
| `--cosmetic-only` | Passed with Lorica controls | 8 | 8.67 |
| `--folio-only` | Passed | 11 | 3.59 |
| `--full-page-only` | Passed | 4 | 3.14 |
| `--glance-colors-only` | Passed | 2 | 2.67 |
| `--history-only` | Passed | 16 | 12.64 |
| `--module-settings-only` | Blocked before app launch. Requires the [example module build](../../modules/README.md#try-the-example). | 0 | 0.06 |
| `--module-settings-only` | Passed with the example module and debug UI | 6 | 198.75 |
| `--pdf-only` | Passed | 7 | 8.66 |

The default suite ran in a hidden Tart guest on macOS 26.6.2 in an Aqua session with virtual media. Guest policy rejected the first development provisioning profile at launch. The app exited with signal 9 before reporting any checks.

A second isolated copy used a development profile covering the guest. Verified the same UI digest and signed entitlements, then checked the signature. The initial default suite **failed**. It completed 77 of 111 checks through `tab-media-lifecycle` and stopped when the picture-in-picture fixture did not start video. Its title stayed at `pip-ready`. The two targeted runs used separate disposable data. Both passed, so the failure in the full sequence remains unexplained.

| Guest run with updated profile | Result | Checks completed | Seconds |
| --- | --- | ---: | ---: |
| `default` | Failed | 77 / 111 | 117.18 |
| `--pip-only` | Passed | 19 / 19 | 64.39 |
| `--meeting-pip-only` | Passed | 10 / 10 | 79.65 |
| `--tab-media-only` | Passed | 6 / 6 | 47.82 |
| `--media-panel-only` | Passed | 7 / 7 | 39.81 |
| `--website-profiles-only` | Passed | 3 / 3 | 41.68 |
| `--protected-page-only` | Passed | 5 / 5 | 38.19 |
| `--renderer-stability-only` | Passed | 4 / 4 | 41.18 |
| `--tab-switch-only` | Passed | 6 / 6 | 47.73 |
| `--error-page-only` | Passed | 5 / 5 | 41.22 |
| `--roadmap-only` | Passed | 6 / 6 | 46.20 |
| `--quick-view-hover-only` | Passed | 6 / 6 | 47.20 |
| `--developer-mode-only` | Failed | 5 / 8 | 55.89 |
| `--glance-focus-only` | Passed | 5 / 5 | 40.70 |
| `--fullscreen-only` | Passed | 9 / 9 | 46.71 |
| `--dock-only` | Passed | 5 / 5 | 37.18 |
| `--extension-actions-only` | Passed | 5 / 5 | 51.37 |
| `--private-storage-only` | Passed with debug UI and Guardian | 12 / 12 | 89.08 |
| `--private-storage-interactive` | Timed out awaiting guest sleep | No completed report | 640.31 |

The default run used `AVEN_SMOKE_VM_MEDIA=1` and the guest’s virtual media flags. Check 55, `find-in-page`, completed before the later failure. The focused PiP runs did not use virtual media and did not traverse the full preceding sequence. The `--tab-media-only` route also passed on its own. These results leave the transition from tab media to video playback unverified.

The 14 guest selectors from tab media through extension actions used a single copy of the same signed runtime and fixtures in the hidden guest. Verified the guest signature, UI digest and runner digest before execution. Each ran serially in its own process with fresh data via `env -u AVEN_SMOKE_VM python3 smoke.py Aven.app 159.0.8154.113 SELECTOR --headed` on the guest only. Times for these rows exclude shared provisioning and teardown. Checked each passing report against the complete assertion set. No runner, fixture or timeout was changed.

Developer Mode passed toolbar, screenshot, region interaction and developer tools after the bridge check. With the sidebar on the right and hidden, the permissions fixture loaded and the click helper returned success. The expected location request and denial button did not appear. The page title stayed at `permissions-ready`. No root cause is established. The initial run did not reach the subsequent developer split checks.

The [PiP fixture](../../tools/fixtures/pip.html#L54) records generated media and starts playback before changing the title. The failed step precedes the PiP command. The [click helper](../../platforms/macos/Sources/AvenUI/EngineSmoke.swift#L3084) does not confirm delivery to the DOM. Neither title distinguishes missed input from an unfinished callback.

The additional host copy and guest workspace were retired after process checks. Host free space was 156.53 → 153.55 GiB during that batch. The guest’s 26.6.2 ARM64 Aqua session used Python 3.15.2. Both Private Space routes require a debug UI. Interactive enrollment also requires device owner authentication and a manual lock and sleep sequence in the guest.

The noninteractive Private Space run used a separate debug build and matching Guardian with the guest-compatible development profile. The module run used the example-enabled debug build on the host. Each reported all expected checks. The separate [VPN matrix](../../tools/vpn_smoke.py) passed headlessly in 120.41 seconds with a local fixture server and matching helper. Its report included 14 check entries across direct, tunnel, retirement and disconnected states. Verified the three staging copies were retired and the guest was stopped.

Retired the first three owned copies under the lock after process and path checks. Host free space was 156.07 → 156.03 GiB for local runs, 157.52 → 156.58 GiB for the first guest run and 157.32 → 152.97 GiB across the subsequent guest runs. The guest reported 14 GiB free initially and 13 GiB after the focused checks. Confirmed guest cleanup and returned it to its stopped state. Free space readings include unrelated activity.

### Native Find and module tests

SwiftPM debug discovery with the pinned Custos SDK, without optional modules, reported 1,912 unique test identifiers. Of these, 401 belong to AvenUITests. The hidden guest has Command Line Tools and no installed Xcode XCTest runner. The [guest run](#hidden-guest-xctest) used a read-only mount. Do not run the unfiltered window suite on the host.

An initial broad host filter was denied before execution. After source review, narrower windowless and synthetic filters passed 1,055 distinct identifiers from discovery, including 17 debug-only account and pairing tests with fake providers. Totals by suite were 524 Core, 438 DesktopBridge, 67 UI, 14 Kit, six Browser and six WebKit.

The other 857 did not run on the host. A [prior release CI job](https://github.com/quiddance/aven/actions/runs/52799211635/job/163432198284) at `86c3529d` had the same tree as `2ff48539`. Changes through `ec115296` were confined to Intel rehearsal workflows, scripts and documentation. Of the 857 matching test names, 846 passed and 11 were skipped there. Skips covered background rendering, installed browser imports, folder motion, feed download, Space selection and hover, FairPlay and WebKit. The job reported 1,871 XCTest results including those skips and 24 Swift Testing passes. Keep this historical release evidence separate from local debug results.

Two of the 1,055 tests each ran once and passed on the host. The first rendered all four offscreen Find combinations. The second checked the selected page and command transitions. See the [assertion map](find-checks.md) for the scope of these results.

```sh
swift build --scratch-path .local/swift-build --product AvenUI
swift build --scratch-path .local/swift-build --build-tests
swift test --scratch-path .local/swift-build list --skip-build
swift test --scratch-path .local/swift-build --skip-build --filter '^AvenUITests\.PageFindBarTests/testFindCountContrastAndPlacementOverLightAndDarkPages$'
swift test --scratch-path .local/swift-build --skip-build --filter '^AvenKitTests\.AvenStoreTests/testFindCommandsFollowTheSelectedPageAndDismissWhenLeavingIt$'
```

A separate debug build used `python3 tools/build_modules.py --bundle modules/example --test-example` with the pinned local Eidos and Custos inputs and locked Rust dependencies. The first SwiftPM invocation could not access the compiler cache in the sandbox, before any test ran. The build with cache access passed five XCTest cases and 39 Swift Testing cases. The linker warned that a Custos SQLite object targeted macOS 26.5 while the deployment target was 14. These results only cover the recorded OS.

### Shared command and workspace bridge

The [desktop workspace test](../../platforms/desktop/prototype/Tests/workspace_test.cc) was compiled unchanged on macOS with C++20 and the matching debug AvenCoreDesktopBridge. The default invocation, `search-providers`, `regular-window-layout`, `regular-window-sidebar`, `regular-window-selection-space` and `regular-window-selection-tab` each exited 0 with a fresh empty directory. The default invocation includes `CheckFindAction`. See the [build and run command](../../platforms/desktop/prototype/README.md#L115). Temporary data and executable were retired.

## Windows

The prior Windows ARM64 build record at `c3325cde` was stale for Folio, Picture in Picture and playback. On 30 December 2026, the Mac host cross-built WinUI, Core and download bridges, the content blocker and capture helper from the unchanged inputs at `03c75f16`. WinUI retained 142 declared ordinals and seven additional named exports. Core exposed 355 C exports in the build without Folio. The download bridge exposed 19.

For Chromium 159.0.8154.113, the host verified 41 patch inputs and used the recorded Ninja dependencies to identify the two affected translation units. Clang used an isolated filesystem overlay for `desktop.obj` and `window.obj`. Dependency files confirmed the reference sources and excluded the later Folio helpers. The linker used the existing graph with those two objects replaced. All 21,649 frozen inputs were stable, the import library matched and compiler processes retired. ARM64 `chrome.dll` SHA-256 was `c69567b7369deeb19add1bdf82b60922c03010c78e5b7163f411bbdb4cbd1b5b`. Keep the [physical tab drag prerequisites](baselines.md#dispatch-gaps) open.

### Windows ARM64 guest

The isolated Windows stage contained 1,269 files and 1,389,886,505 bytes. Receipt SHA-256 was `218430f397dbc1be1a4c8fdb492010f2bd089b937b4e11fbfa4def8a1ecf4aba`. With the [documented invocation](baselines.md) for `-PinnedCase Normal -Dock left -Architecture ARM64`, the unchanged runner opened a child with Ctrl-N and found an empty WinUI field. After setting the URL, [the submit guard](../../platforms/windows/Tests/pinned_child_normal.ps1#L181-L185) failed before Enter. Only the primary page was requested. Result SHA-256 was `75b24afea4cc2300a73719c449612be5b6264a1c7f0afec322e70d4ed0fd61fa`.

The last foreground window was an owned popup. The [native guard](../../platforms/windows/Tests/pinned_input.cs#L505-L511) requires the exact owner. The snapshot came after the error and cannot identify which field, focus or value condition changed. Strong remains deferred. After normal close failed to retire the primary, cleanup verified the identities of the remaining test processes before terminating them. No owned processes remained. The failed reproduction was retained.

The `SaveRecovery` preflight stopped before browser launch because the guest desktop was not exclusive. It produced no browser result. Keep all other Windows modes in the [execution inventory](baselines.md#windows-browser) open until an isolated run has its own evidence.

### Focused component tests

The following host component tests compile selected Windows source with synthetic peers. These are separate from the Windows E2E suites.

```sh
PYTHONPATH=.:platforms/windows/Tests python3.14 -B -m unittest -v command_bar_motion_test split_visual_test local_form_test
```

On the unchanged reference 14 tests passed. The local form relayout fixture failed to compile because its peer lacked the release selection used by `CanUsePageHistory`. The production view already has that member. QUI-540 adds it to the peer and checks both focus and history across selection. The same command passed all 15 cases on the corrected peer after synchronization. The original failure remains the reference observation. This result does not establish Windows browser coverage.

The same command at `3e7d8cb4` used the Windows tree from integration
head `ade3a38d`. On 30 December 2026 from 20:58:43 to 20:58:57 UTC it
passed 15 of 15 in 14.375 seconds with exit 0. Xcode reported file event
and cache directory warnings during compiler selection. All fixtures ran.
The combined log SHA-256 was
`5c4499fff25d6a78e1cb96b7804509cb8c091ac40f4cc56e8df710bfdc5447d6`.
The per-run temporary directory was retired.

The [command bar](command-bar-checks.md) and [split](split-checks.md)
checks accounted for two and eight cases respectively. Both source files
are byte-identical to `2a8ad69e`. Counting every literal C++ `assert(`
including multiple calls on a line gives 44 and 306 sites. These are
static counts. The controlled peers cannot establish actual frame timing,
pointer capture or popup focus in a running browser.

### Broad host discovery

From the repository root with a disposable `TMPDIR`, run the host checks with this command.

```sh
PYTHONPATH=.:platforms/windows/Tests python3.14 -B -m unittest discover -v -s platforms/windows/Tests -p '*_test.py'
```

At `03c75f16`, including the QUI-540 fixture, host discovery ran 320 tests in 262.819 seconds. Two component peers failed to compile and two other tests produced four failing hash assertions. Preserve these failures independently of the corrections.

- The macOS debugging consent peer included unrelated filter methods. The regular WinUI reload peer lacked the release view and current page state. QUI-542 isolated the consent methods and exercised production reload navigation with release notes selected and deselected. At `d007c391`, the two test files passed nine checks. Including `local_form_test`, all 14 passed. The integrated tree at `6fde9028` matches that revision.
- Three download hover helper pins were stale. Tab drag also rejected the feature helper. The [historical diagnostic](fixture-evidence.md) passed using the original files. Neither that diagnostic nor the component fixes resolve the current-source pin failures.

The same discovery command at `41899e44` after both component repairs ran 320 tests in 323.794 seconds. Both compiler errors were resolved. The three download hover mismatches and the tab drag mismatch remained. The runs used separate temporary directories. No E2E file or pin changed.

The [Find map](find-checks.md) distinguishes active browser checks from tests bound to the existing UI and shared commands. Helper and component results cannot establish browser parity.

## Reference refresh · 31 December 2026

Rechecked main `a3cfd503` against the original inventory revision `2a8ad69e`.
The Mac and Windows client trees, shared core, smoke runner and fixtures
had no changes between those inputs. On migration head `ade3a38d` the only
differences from main in those paths were the three Windows host component
test files described above. Existing E2E files and helper pins were unchanged.

A read-only check of Windows desktop exclusivity still returned false.
No foreground test, browser or input action was started. Preserve the
original Normal failure and blocked SaveRecovery and Strong runs.
The isolated [control measurements](../../tools/eidos-find-probe/geometry/README.md)
do not exercise Chromium or resolve a browser baseline failure.

### Hidden guest XCTest

On 31 December 2026 the Mac host built the same debug suite with the
pinned Custos input. The hidden macOS 26.6.2 guest used a read-only
mount of the Xcode 26.6 (17F113) Mac platform Developer directory.
The SwiftPM bundle failed a strict resource path check. Checked the
standalone signed executable and verified digests for the staged files
and fixtures without re-signing. The run used isolated guest directories
with clipboard sharing disabled. An output name collision stopped one
batch before launch. Each completed batch had exactly the requested test
identifiers, with no failures or skips.

| Group | Additional passes |
| --- | ---: |
| Kit | 51 |
| UI | 51 |
| Surfaces | 161 |
| Controls | 107 |
| Stores | 220 |

This first selection gave 1,645 of 1,912 distinct local debug passes.
The first 590 guest IDs are disjoint from the 1,055 host IDs. Automatic approval
review held the remaining 267 before launch because these groups can
involve import data, device authentication, sleep, Trash, system UI,
VPN, WebKit, network and activation. Execution then proceeded only after approval for the isolated guest.

### Mac media diagnostic

With the same reference and the virtual media environment option unset,
the default sequence stopped after 36 of 111 checks in 109.63 seconds.
The last completed check was `download-file-sync`. WebRTC H.264 loopback
stalled before the PiP fixture. This independent diagnostic cannot explain
the later virtual media failure or replace it. Verified staging retirement
and guest shutdown.

### Windows PowerShell checks

After two transfer and setup failures before testing, the hidden Windows
ARM64 guest passed the unchanged [launcher tests](../../platforms/windows/Tests/windows_run_test.ps1)
and [registration tests](../../platforms/windows/Tests/register_browser_test.ps1).
All four script inputs matched `03c75f16`. The ten mocked launcher cases
took 132 ms and five plan-only registration calls took 202 ms. No browser
launched and no registry entries changed. The installation access test
still needs its managed helper built on the host. The desktop exclusivity
check remained negative on 31 December.

### Remaining Mac debug cases · 31 December 2026

**1,910 passed, two skipped out of 1,912 distinct cases.** This is a
reconciliation of local debug runs. It does not qualify the browser
smoke suite. The additional guest tests used synthetic data, no shared
clipboard, no personal profiles and no external exports. No one
authenticated on behalf of the user.

| First run in the guest | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: |
| Imports | 64 | 8 | 2 |
| Profiles | 62 | 3 | 0 |
| Files | 32 | 0 | 1 |
| VPN | 35 | 0 | 0 |
| System UI | 15 | 0 | 0 |
| Web | 43 | 0 | 2 |
| Total | 251 | 11 | 5 |

All 11 failures involved import paths. The Opera assertion reported
different spellings of the same temporary path through the system
`/tmp` alias. A diagnostic moving the whole stage stopped after ten
completed tests because SwiftPM could no longer locate the AvenKit
resource bundle at its build path. Exclude that partial run from totals.
Keeping the original resource and fixture paths, set the test
scratch location to a fresh private directory without the alias. With
the same verified artifacts and unchanged identifiers, the 74 import
cases had 72 passes and two skips, and all 65 profile cases passed.
This isolates the scratch setup without establishing the cause of
each original failure.

Three opt-in tests then passed in the isolated guest. The native feed
used the [smoke fixture](../../tools/smoke.py#L511), WebKit used the
[loopback frame fixture](../../platforms/ios/UITests/Fixtures/privacy/server.py)
and the hidden media view used the [FairPlay capability check](../../platforms/macos/Tests/AvenKitTests/StreamingPageTests.swift#L485).
This does not qualify protected playback. No E2E or XCTest file changed.

Reconciled every result with discovery. The 1,055 host passes and 855
distinct guest passes do not overlap. Only installed browser favicon
caches and the installed Dia preview remain skipped. Both require
explicit inputs outside the synthetic profile scope. The guest copies
and scratch folders were retired and the VM stopped.

## Mac smoke repeat checks · 31 December 2026

Verified the Mac client, shared core, assets, modules, smoke runner and fixtures
against main `a3cfd503`. At root `212064e7` those inputs still matched.
The three changed Windows component test files remain separate. No existing
E2E file or helper pin changed. These are **reference** runs. They do not
establish that a browser with migrated controls passes.

A diagnostic invocation of the unchanged Developer Mode selector completed
all eight checks in the hidden guest. The observer did not attach. No event
timeline or cause of the earlier location failure was established. Then a
fresh isolated copy ran both affected routes once through the standard
[smoke launcher](../../tools/smoke.py). Verified the same signed UI,
guest-compatible provisioning profile and unchanged entitlements. Used
Chromium 159.0.8154.113 and a new disposable workspace per process.
Clipboard sharing was off. Verified staging retirement and guest shutdown.

```sh
export AVEN_SMOKE_VM=aven-test AVEN_SMOKE_VM_MEDIA=1
python3 tools/smoke.py "$APP" 159.0.8154.113 --developer-mode-only
python3 tools/smoke.py "$APP" 159.0.8154.113
```

Only the default route uses virtual media with this configuration.
Checked each result against the [inventory](baseline-smoke.md) by exact
name set and count. Each reported the expected version and successful exit.

| Route | Passed | Seconds | SHA-256 of the standard runner output |
| --- | ---: | ---: | --- |
| `--developer-mode-only` | 8 / 8 | 52.31 | `58eee5da4b2fb90d2235aebd99b3593962a8819efefa6bceeaf6d793d1876f0c` |
| `default` | 111 / 111 | 168.24 | `ebbbd4594a16dd2b3897bc1ca36f8cdddd926d1f5f3fb5bddbfadcc71241cf0f` |

The permission bubble, developer pane checks and full PiP sequence all
completed. Retain the original 5/8 and 77/111 failures and the earlier
36/111 nonvirtual media diagnostic. The passing repeats do not identify
a fix or establish consistent behavior.

## Attended Private Space · 31 December 2026

On macOS 26.6.2 ARM64 in the disposable Tart guest, the unchanged
`--private-storage-interactive` route used the debug UI, matching Guardian
and guest provisioning profile. The runner and relevant application
sources matched `298ad260`. The guest console was visible for manual
authentication, with clipboard sharing off and a read-only staging share.
All browser activity used the guest's synthetic fixture.

Enrollment and replacement completed. The [fixture](../../platforms/macos/Sources/AvenUI/VaultSmoke.swift#L219-L300)
validated password fallback and retained data and emitted
`AVEN_PRIVATE_SLEEP_READY`. The Apple menu did not deliver the required
sleep event. Guest power management reported sleep support, but both
ordinary and administrator sleep requests returned `0xe00002e2`
(`kIOReturnNotPermitted`). The runner timed out without reporting
`AVEN_PRIVATE_SLEEP_SEALED` or a successful restore. Its outer invocation
exited 1 after 640.31 seconds, including staging. The additional application
copy was retired and the guest stopped. The run log SHA-256 was
`d7655039ab133e33080866383849947c82941bab945c3b769332f689413dce38`.

Keep the route open for an isolated guest capable of delivering
`NSWorkspace.willSleepNotification` and locking the fixture. A display lock
or VM pause alone cannot establish that behavior. No simulated notification,
host sleep or test edits were used. The later `b7301222` change to the
main branch requires separate verification of affected paths.

## Windows foreground preflight · 31 December 2026

The ARM64 SaveRecovery retry did not launch a browser. The foreground
window belonged to the Parallels proxy when sampled. The launcher never
verified an exclusive shell and a full idle minute together before its
deadline. Leave SaveRecovery and Strong open. This attempt provides no
new result for Normal, which failed at the submit guard. The four stale
helper pins and the original E2E files remain unchanged.
