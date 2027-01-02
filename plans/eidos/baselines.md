# Desktop reference tests · QUI-508

Source discovery on 30 December 2026 at Aven `2a8ad69ee830ff1f2c13efd5951c7e1cba9c9d10` for the [Eidos migration](../eidos-desktop.md). These are execution instructions and expected results. Discovery establishes neither runtime availability nor a pass. The [file and option index](baseline-files.md) includes helpers and fixtures. The [Mac assertion index](baseline-smoke.md) expands the runner's exact expected sets.

See the [first reference run](baseline-results.md) for observed results and open requirements. The [Find assertion map](find-checks.md) separates browser journeys from component checks and traces each to its intended owner. The [command bar](command-bar-checks.md) and [split](split-checks.md) maps trace the Windows component assertions to future candidate checks. The [Windows fixture diagnostic](fixture-evidence.md) records historical pin drift separately from current browser results.

## Record each invocation

Start from an unchanged reference checkout, then compare with the active candidate using the identical test sources, fixtures, inputs, options and deadlines. Preserve the original checks even when their names mention SwiftUI or WinUI. For each suite, variant and individual check retain the following in the run receipt.

- Source, test and artifact hashes, build configuration, engine, loaded UI and bridge identity, OS and native architecture, display scale, appearance, dock side, input and accessibility permissions. Verify which implementation owns the exercised control.
- Exact command and relevant environment, case ID, fixture identity, initial state and expected outcome, start/end UTC, attempt number, process exit, individual assertions and actual state, failure phase, sanitized evidence location and cleanup outcome. Preserve raw logs privately. Review synthetic captures before sharing.
- Count discoveries, starts, completions, passes, failures, skips and blocked cases separately. Missing reports, unvisited branches, pending witnesses and timeouts prevent sign-off. Preserve first failures and track reference defects separately. Never extend deadlines, retry for a pass or treat a subset as the full run.

Use [Aven isolation](../../AGENTS.md) and [build cleanup](../../docs/PLATFORM_DEVELOPMENT.md#build-cleanup). Compile on the Mac host only. Use an owned disposable stage, test account, profile and workspace. Check exact path and process identity before control, exclude personal installations and previews, serialize desktop input and verify retirement. Record free space before and after and retire disposable outputs under the required locks as soon as testing ends. Stop on missing dependencies or ownership evidence.

## macOS browser

[smoke.py](../../tools/smoke.py) launches `Contents/MacOS/Aven` inside the supplied signed bundle. Match the app's actual version to [lock.json](../../platforms/macos/chromium/lock.json) (159.0.8154.113 here). Preserve adjacent runtime files. Use Python 3.11+, system OpenSSL, [fixtures](../../tools/fixtures), disposable loopback HTTP and bad-TLS servers, temporary extensions, mock keychain, isolated user data and `AVEN_WORKSPACE_PATH` as constructed by the runner. Use a clean test environment.

From the checkout root with `CANDIDATE_APP` set to the verified isolated bundle, run one selector per process. Each line below represents an independent invocation or setup step.

```sh
ENGINE_VERSION=$(python3 -c 'import json; print(json.load(open("platforms/macos/chromium/lock.json"))["version"])')
unset AVEN_SMOKE_VM AVEN_SMOKE_VM_MEDIA
python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --history-only --headless
AVEN_SMOKE_VM=aven-test python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION"
AVEN_SMOKE_VM=aven-test python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --pip-only
```

| Route | Selectors |
| --- | --- |
| Hidden only, local with VM unset | `--cosmetic-only`, `--module-settings-only`, `--folio-only`, `--full-page-only` |
| Also supported locally with `--headless` | `--pdf-only`, `--arc-import-only`, `--history-only`, `--glance-colors-only` |
| Hidden Tart desktop | No selector (default), `--pip-only`, `--meeting-pip-only`, `--roadmap-only`, `--tab-media-only`, `--website-profiles-only`, `--quick-view-hover-only`, `--developer-mode-only`, `--protected-page-only`, `--private-storage-only`, `--private-storage-interactive`, `--media-panel-only`, `--renderer-stability-only`, `--tab-switch-only`, `--glance-focus-only`, `--fullscreen-only`, `--dock-only`, `--extension-actions-only`, `--error-page-only` |

Use [Tart setup](../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop) with `--no-graphics`, the current checkout's read-only `aven-smoke` share, signed-in unlocked Aqua desktop, Guest Agent and guest Python. The runner archives the runtime, checks the guest copy's signature and selects hidden mode only for the first row in the guest. An explicit VM takes precedence over local headless selection. Avoid host `--headed`. Record `AVEN_SMOKE_VM_MEDIA=1` as a separate full guest variant for absent multicast/audio hardware. The resulting guest-only `--headed --virtual-media` cannot verify audible output or mDNS. Keep `--check-helper-sandboxes` as a separate guest modifier and retain helper evidence.

- Local hidden runs must satisfy the runner's AvenUI.dylib capability checks, including the appropriate example module or Folio build. Require `headless=true` and `headlessProtocol=aven-local-headless-v1`. Record build-dependent features from [Package.swift](../../Package.swift), including module flags, Folio SDK, sharing and download support.
- Preserve the 600-second process budget, [EngineSmoke](../../platforms/macos/Sources/AvenUI/EngineSmoke.swift) phase deadlines and all per-fixture guards. Save stdout JSON and stderr. Require clean exit, `passed=true`, matching `chromiumVersion` and exact check set. Default has 111 names including `find-in-page`. Folio requires at least two redirects and no external hit. Cosmetic adds `aven-lorica-controls-v1` if detected in the library and `aven-lorica-packs-v1` when `AVEN_SMOKE_LORICA_PACKS=1` in the executing environment.
- [engine.py](../../tools/engine.py) includes optional development smoke and verification on the app and saved snapshot, plus Website Profiles on the snapshot. Preserve both artifact identities when reproducing verification. Its unfiltered Swift runs require isolation.
- [VPN CI](../../.github/workflows/vpn.yml) separately invokes `python3 tools/vpn_smoke.py "$VPN_FIXTURE_APP" "$ENGINE_VERSION"` with a signed revision-matched hidden fixture, helper, matching CA and host-built Go fixture server at `.local/vpn-test/vpn-test-server`. [VPN runner](../../tools/vpn_smoke.py) checks full and split routing, server counts and hidden visibility/activation with a 600-second browser budget per route.

## Windows browser

Run in an isolated signed-in Windows desktop with native input, UI Automation and capture available. Keep the checkout hierarchy intact for adjacent helpers and relative fixture imports. Use PowerShell STA from the repository root. Set the variables below to verified absolute paths for the owned local pinned executable, Python, receipt, prototype executable, capture helper and fresh results root. Keep stage and helper hashes bound to their trusted build receipts. Save each command's output and exit before continuing.

```powershell
$tests = (Resolve-Path platforms/windows/Tests).Path
$pinned = Join-Path $tests pinned_smoke.ps1
$receiptSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $receipt).Hash
powershell.exe -NoProfile -STA -File $pinned -SelfTest -Python $python -OutputRoot $results
powershell.exe -NoProfile -STA -File $pinned -Executable $chrome -Python $python -OutputRoot $results
powershell.exe -NoProfile -STA -File $pinned -Executable $chrome -Python $python -OutputRoot $results -PinnedCase Normal -StageReceipt $receipt -StageReceiptSha256 $receiptSha -Dock left -Architecture ARM64
```

### Pinned Chromium

[Runner](../../platforms/windows/Tests/pinned_smoke.ps1) and [staging notes](../../platforms/windows/README.md) require the complete local chrome.exe runtime with chrome.dll, WinUI and Swift dependencies, Python 3.11+, adjacent pinned_input.cs and loopback fixture. SelfTest checks setup only. Keep default smoke, legacy switches and each versioned case separate. Record timestamped `result.json`, case checks, pending items, captures, process identity and before/after stage validation. Require `passed` with no unverified required work. Preserve the versioned 300-second startup default and legacy defaults shown in the [parameter index](baseline-files.md#powershell-entry-parameters).

| `-PinnedCase` | Additional requirements and variants |
| --- | --- |
| Normal, Strong, Downloads, CloseVeto | Normal uses owned native focus and trusted page events. Strong requires capture. Retain transfer, draft, download isolation and unload checks in their respective cases. |
| Private, QuickView, MultiWindow, SpaceEditor | Supply capture for each. SpaceEditor also requires the full child editor capability. MultiWindow alone does not select physical tab drag. |
| Creation, SaveRecovery, SelectedClose | Creation accepts Icon, Name or Direct for Primary. Child requires Icon. Exercise the profile failure switch separately on Child. |
| Settings, Library | Settings capabilities are General, Legacy, Providers, NativeSearch and NativeSearchFallback. Last three require capture. Keep Library's dedicated fixture. |
| Security | Supply a credential-free verified HTTPS URL and expected visible text. The expired loopback fixture requires OpenSSL 3.5+. |
| SplitDrag, SidebarSplitJoin | ARM64, matching `-SplitMetadataReceipt` and capture required. |

Capture means the `-CaptureHelper` and `-CaptureHelperSha256` pair for [window_capture.cpp](../../platforms/windows/Tests/window_capture.cpp). Record both dock variants and distinguish native ARM64 from native x64. Preserve the script's combination guards. Legacy coverage includes sidebar, placement, settings, space editing, pointer, private focus, return, DevTools and page actions. For example append `-PinnedRegularChild -PinnedStageReceipt $receipt` to default smoke for the child path. For primary pointer use `-PinnedPageActions -BeforeUnloadPageOrigin -PinnedChildPagePointer` with the original default budget. Record any separately predefined budget variant before execution.

### Prototype and separate product fixtures

These exercise a different launch path. Use the matching isolated AvenPrototype.exe runtime with AvenPrototype.dll, AvenWinUI.dll, AvenCoreDesktopBridge.dll and CEF. The child script hashes libcef.dll too. Preserve each wrapper's own profile creation, page seed, renderer accessibility arguments and UIA waits (including 12-second polling limits). Run defaults separately from each selected branch. Keep timestamped `result.json`, checks, screenshots and relevant synthetic workspace evidence.

```powershell
powershell.exe -NoProfile -STA -File "$tests\prototype_e2e.ps1" -Executable $prototype -OutputRoot $results
powershell.exe -NoProfile -STA -File "$tests\prototype_e2e.ps1" -Executable $prototype -OutputRoot $results -FindOnly
powershell.exe -NoProfile -STA -File "$tests\private_window_e2e.ps1" -Executable $prototype -WindowCapture $capture -OutputRoot $results
powershell.exe -NoProfile -STA -File "$tests\regular_child_e2e.ps1" -Executable $prototype -WindowCapture $capture -OutputRoot $results
powershell.exe -NoProfile -STA -File "$tests\page_actions_e2e.ps1" -Executable $prototype -WindowCapture $capture -OutputRoot $results
```

- [Prototype](../../platforms/windows/Tests/prototype_e2e.ps1) has distinct shortcut, profile, library, split, overlay, archive and other branches in the parameter index. `-FindOnly` opens Ctrl+F, checks focused “Find in page”, three Juniper matches, keyboard and button wrap and zero matches. Preserve the intermittent `-TestHoverClose` diagnostic separately.
- [Private](../../platforms/windows/Tests/private_window_e2e.ps1) checks session isolation, veto, reopen and focus. Include the separate `-VisibleOwnerOnly` branch.
- [Child](../../platforms/windows/Tests/regular_child_e2e.ps1) checks inherited storage, independent drafts, veto and return. Add `-ShowInNewWindow` and separately combine it with `-TestTransferPointer` for live page transfer.
- [Page actions](../../platforms/windows/Tests/page_actions_e2e.ps1) checks zoom/reset, dismissal, retained draft and focus. Inventory `-KeyboardReset`, `-TestOwnerActivation`, `-TestDevTools` and `-RequirePrimaryIsland` according to the original branch guards.

### Dispatch gaps

[Physical tab drag](../../platforms/windows/Tests/pinned_tab_window_drag.ps1) expects the MultiWindow fixture, companion v2, Core transfer export, stage/metadata/source binding hashes and verified static capture helper. Preserve held preview, Escape, transfer, endpoint and return evidence. [Feature dispatch](../../platforms/windows/Tests/pinned_features.ps1) invokes the ordinary MultiWindow witness. [Python test](../../platforms/windows/Tests/tab_window_drag_e2e_test.py) demonstrates the alternate binding in memory only. No tracked direct physical launcher was found. Require the qualified unchanged external binding or record blocked. Do not patch the reference.

The command bar, command bar motion, download hover, live resize and titlebar scripts take `-BindingPath`. Treat machine-bound installed paths and process pins as blockers until independently qualified for isolation. Keep the standalone split group close, hover, resize and private media drag witnesses pending until owned fixture dispatch is proven. Never invoke a dot-sourced helper as a standalone test.

## Implementation-bound and supporting checks

Keep these originals on the reference. Map every assertion to its candidate owner, verify that it exercises active code and obtain explicit review before any adaptation. Never use legacy test-only UI or change an E2E assertion.

- [Mac UI](../../platforms/macos/Tests/AvenUITests) includes XCTest and Swift Testing. Source discovery counted 129 files, 509 `func test` and 24 `@Test` occurrences. Conditional compilation and helpers make runtime lists authoritative. [Find](../../platforms/macos/Tests/AvenUITests/PageFindBarTests.swift) directly renders SwiftUI with a test page in `PageFindBarTests/testFindCountContrastAndPlacementOverLightAndDarkPages`. Keep [AvenKit](../../platforms/macos/Tests/AvenKitTests) and [core](../../core/Tests) separate.
- [CI](../../.github/workflows/ci.yml) and [Swift runner](../../tools/ci_swift.py) use the pinned Custos sibling, Swift toolchain and SDK, separate release AvenUI and CustosGuardian products, disposable `AVEN_TEST_SCRATCH` and `swift test -c release list` on the host. Reconcile the full list against `swift test -c release --skip-build` in an isolated session with compatible host-built outputs only. Record Swift Testing results separately from the runner's XCTest summary. A guest lacking a verified no-build handoff blocks execution. Never run the combined CI helper on the personal desktop. For debug inventory also use `swift test --scratch-path .local/swift-build list` on the host and the matching `swift test --scratch-path .local/swift-build --skip-build` in isolation. For example [DevicePairingTests](../../platforms/macos/Tests/AvenUITests/DevicePairingTests.swift) requires DEBUG, while [ManagedProviderTests](../../platforms/macos/Tests/AvenUITests/ManagedProviderTests.swift) depends on CTessera and sharing flags. Include WebAuthn sheet checks, Folio tests and [Intel components](../../.github/workflows/intel-components.yml) according to their own prerequisites.
- [Windows tests](../../platforms/windows/Tests) include Python source contracts and compiled peers, native C++ fixtures, WinUI shell/lifetime tests, installation and registration checks, vault probes, support servers and input/capture helpers. Inspect individual prerequisites before execution. For example `python3 platforms/windows/Tests/split_visual_test.py SplitVisualTests.test_batch_commands_only_allow_the_current_find_popup` checks WinUI source with disposable peers. `python3 platforms/windows/Tests/tab_window_drag_e2e_test.py` checks source bindings. CI includes pdf_viewer_test.py and zoom_shortcuts_test.py. None of these commands proves browser interaction.
- [Desktop client workflow](../../.github/workflows/desktop-client.yml) calls [desktop_client.py](../../tools/desktop_client.py) with a digest-bound archive. Its Mac and Windows routes execute `client_check.py` from the extracted native-client archive. Verify that archive and its logs before attributing coverage. The Makefile launch targets provide no isolated E2E receipt.

For a read-only source selector list before build, run the following from the pinned checkout. Compare file and line matches with actual discovery and per-run results. The source lists include gated declarations and cannot detect runtime skips.

```sh
rg -n --sort path 'func test|@Test' platforms/macos/Tests/AvenUITests
rg -n --sort path -g '*.py' '^ *(async )?def test_' platforms/windows/Tests
rg -n --sort path -g '*.ps1' '^param\(|Invoke-Pinned.*Witness|checks\.Add\(' platforms/windows/Tests
```

Refresh discovery using `git ls-files platforms/macos/Tests platforms/windows/Tests`, SwiftPM release listing, the runner's `run_cli` and expected assignments, Windows parameter blocks and dispatch, and the build and workflow entry points on each new revision. Record additions and removals before comparing results.
