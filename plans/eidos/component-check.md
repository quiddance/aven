# Local desktop component check · QUI-538

Run from an isolated Aven checkout on a Mac with the Xcode developer tools, Swift 6.3 or newer, cached Rust dependencies including Lorica, and the Rust Windows ARM64 MSVC target.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer python3 -B tools/check_desktop_components.py
```

The [runner](../../tools/check_desktop_components.py) checks clean sibling checkouts before and after the suites. Use [Eidos #65](https://github.com/quiddance/eidos/tree/920cb43701b89963f67cf692dbbeda907c3195fc) at `../eidos` and the [pinned Custos revision](../../tools/folio-eidos/pins.json) at `../custos` with its existing `target/release/libcustos.a`. Sibling symlinks resolve to dedicated clean checkouts. The check inspects source pins and requires the archive, but does not attest how the archive was built. Leave `AVEN_FOLIO_SDK` unset in this isolated shell. The component SDK is independent of shipping SDK pins. QUI-797 uses the controls-only #63 revision `cf2ad929` for the [Mac menu check](glance-promotion.md). On 1 January 2027 UTC, QUI-736 verified that Eidos #59 (`11daab91`) and the guest-tested `20a63952` have the identical tree `251258e3cca2d8303c5f7a77d90fcfdbc8b61123`. On 2 January 2027 UTC the component pin moved from the tested `85be1059` to the verified merge `4091166d`. Both have Git tree `f0cc941b6da8eeffdfeddb92d2bfa00da7039be0`. On 2 January 2027 UTC the merged controls in Eidos #63 (`20a9906b`) matched the tested `cf2ad929` tree `d7e6817d8aa1f0fe409053808d8bb22627aad5ea`. Keep historical guest results on their actual revisions. QUI-788 and QUI-789 use #62 for [dialog keys](editor-keys.md), Windows field limits and [preset navigation](profile-icon-grid.md). QUI-790 reuses the same picker in [New Space](space-icon-grid.md). The standalone Find browser checks still use #61 for the projected Mac field. QUI-783 introduced #60 for the shared Traffic Control checkbox and pattern composition state. Keep #58 (`b27be025`) available for the earlier visual baselines. The [Recent Downloads exchange](recent-downloads.md) uses the existing runner on both layouts.

The default reuses `.local/desktop-components/swift` and `.local/desktop-components/cargo`. An integration checkout with existing build slots can append `--integration-scratch` to reuse `.local/swift-build` and `.local/rust` instead. Choose one layout per checkout. Avoid simultaneous writers to those slots. After switching the Eidos sibling symlink, check the resolved path, revision and clean status. A staged checkout can predate a cached library built at the same logical path. In QUI-783 the native tests saw #60 but the explicit Apple target still loaded #59. Before building against a replacement, refresh the modification time of the verified, independent `crates/eidos/src/lib.rs` in the dedicated SDK checkout and confirm its contents still match Git. Verify both the target-specific peer build and the native tests. The tool neither cleans nor installs dependencies.

For repeated checks in the migration checkout, set `CARGO_INCREMENTAL=0`,
`CARGO_PROFILE_DEV_DEBUG=0` and `CARGO_PROFILE_TEST_DEBUG=0` in the build
shell. This keeps debug assertions enabled. Reuse the same Cargo target
for the Windows and Mac probes. Inspect its allocated size before starting
another build. If it has reached 8 GiB, check that all jobs are terminal
and retire disposable outputs before continuing. Preserve standalone
hosts, evidence and any required reproduction outside the compiler cache.

On 2 January 2027 UTC the Eidos #65 merge `920cb437` included the reviewed
font icon revision `323f25b5` as its second parent. The backends, crates
and public headers match. The full tree differs because #64 updated the
native example build and CI scripts.

## Coverage

In Privacy the peers exercise the optional [Diagnostics switch](settings-panes.md#diagnostics-controls) while both protection switches are unavailable. The Mac request concerns sharing and the Windows request concerns local storage. The exercise never opens a log or sends a report.

The [Traffic Control exchange](traffic.md) checks rule order, blank rule validation, fallback and edits to distinct rows with same-named destinations. It enters a test URL and checks its destination after changing a pattern and the fallback. Clearing the pattern disables Save without replacing the input. The synthetic store remains unchanged through Save.

The [Website Profiles exchange](website-rules.md) follows a Links request on each host. It reassigns a rule between identically named profiles, removes both rules, checks the empty state, creates a rule by click and replaces it using Return. It then removes that rule, dismisses the sheet and rejects stale input.

An anchored Swift filter runs only the listed AvenCore and desktop bridge XCTest classes. SwiftPM can compile other targets without running their suites. The command fails on a missing passing class, skipped case, unexpected class, incomplete XCTest run or process failure. Review non-window safety before expanding the list.

Cargo tests 17 desktop crates and the Find, combined and named host probes with locked offline dependencies. Crates declaring a features table also run with all features. Each configuration requires successful tests and checks its test targets for Windows ARM64. An empty integration harness fails. Unit harnesses may be empty when integration tests provide the coverage. Require exit zero and `PASS desktop component checks`. This local check does not activate native apps, run E2Es or VMs, execute the Windows builds, or establish visual parity.

The [Swift toolbar peer](../../tools/eidos-toolbar-check/main.swift) and
[Rust example](../../platforms/desktop/toolbar-view/examples/round_trip.rs)
then exchange five live synthetic frames and actions in each placement.
The checker uses only the current local SwiftPM bridge product and the
Cargo example it builds. A timeout or nonzero exit from either peer fails
the check. This exercises the two host styles on the Mac build host.

The [notification peers](notifications.md) use the same synthetic regular
window and the Mac and Windows control labels. They check dismissal,
replacement, expiry and activation without dispatching a real tab switch.

Run the [guard tests](../../tools/tests/test_check_desktop_components.py) with `python3 -B -m unittest discover -s tools/tests -p test_check_desktop_components.py`.

## Evidence

Reviewed 31 December 2026 using the [migration plan](../eidos-desktop.md), Aven `73320d59` with the [window owner](window-owner.md) from `b54daf49`, [named factory fixtures](../../tools/eidos-settings-probe/Desktop.md), the [existing XCTest parser](../../tools/ci_swift.py) and [dependency verification](../../tools/folio_build.py). The bounded local run passed 126 Swift cases across 23 classes and 18 Rust crate configurations, including Windows ARM64 compilation checks. Counts include repeated Rust cases across configurations and are observations, not minimum thresholds.

The integration layout at `c1653dd4` also passed on 31 December 2026 with
138 Swift tests across 25 classes, including [navigation](page-navigation.md)
and window transfer. All 19 Rust configurations passed locally and compiled
for Windows ARM64. Six runner tests passed. The runner rejects a skipped
XCTest even when another test in that class passes.

The toolbar integration at `bd2dccda` used Eidos #27. On 31 December 2026,
150 Swift tests across 27 classes and 21 Rust configurations passed.
The Windows ARM64 compilation checks and both synthetic exchanges passed.

The Page Actions checks through `1ae7ec10` used Eidos #29 on 31 December
2026. 178 Swift tests across 31 classes and 23 Rust configurations passed,
including the fixed permission sequence. Windows ARM64 compilation, both
toolbar exchanges and nine runner tests passed. The [native permission
checks](permission-view.md#isolated-native-checks--qui-583) ran separately.

The 31 December 2026 Settings and command submission run at
`100f3c26` used [Eidos #33](https://github.com/quiddance/eidos/tree/d4b3c21d070b9e9a6bf92a944929949055fbaf92).
The 200 Swift tests across 34 suites included the shared Settings search
transfer and the regular-window command submission checks. All 24 Rust
configurations passed, including 13 Settings tests and 14 named host
tests. Windows ARM64 checks, both toolbar exchanges and nine runner tests
passed. The [native Windows search runs](../../tools/eidos-settings-probe/native/windows/search.md)
are separate. Keep the popup failure distinct from closed-list coverage.

The About integration at `ab45638a` passed 200 Swift tests across
34 suites and 25 Rust configurations on 31 December 2026. These include
[six About tests](../../platforms/desktop/about-view/tests/model.rs).
Windows ARM64 compilation, both toolbar exchanges and all nine runner
checks passed. This run used Eidos #33. The About model exercises no
clipboard, selectable text or native window.

On 31 December 2026, `12aa1675` with Eidos #34 passed 200 Swift tests
across 34 suites, 25 Rust configurations, the Windows ARM64 checks, both
toolbar exchanges and nine runner tests. The Mac cross-linked the
[five About component tests](../../platforms/desktop/about-view/tests/version.rs)
from `4873004d` for Windows ARM64. The isolated guest ran that console
twice with `--test-threads=1`. Both runs passed all five, including the
Windows-only repeated announcement command check. Console SHA-256
`caa99b1bdd16c958b6dec1987471eb46bb12248b1d0567165a2497cf11859505`.
The component used simulated results. Neither run accessed a clipboard,
opened a native window or tested screen reader output.

At `92c8d74b` on 31 December 2026 with Eidos #38, 207 Swift tests
across 35 suites, 25 Rust configurations, the Windows ARM64 checks,
both toolbar exchanges and nine runner tests passed. The Swift check
included seven [Space reset cases](space-reset.md). All 16 named host
tests passed, including the two [About fixture checks](../../tools/eidos-settings-probe/tests/host.rs).
Separate [Mac and Windows guest runs](about-version.md#isolated-native-controls--qui-600)
inspect the native controls without a browser.

## On-demand Settings exchange · QUI-601 through QUI-603

On 31 December 2026 the [Swift peer](../../tools/eidos-settings-check/main.swift)
and [Rust peer](../../platforms/desktop/settings-view/examples/search_exchange.rs)
used the integrated Aven owners at `dd61c724` and Eidos #38. Each peer uses
only synthetic inputs. Swift sends fresh identities and v1 frames for a
blank field, no matches and Privacy. Swift checks the exact action bytes for the second Mac result
(Space VPN) and a Windows bare Return. Reopening invalidates the pending
Mac heading reveal. The Mac check reopens search under a new session,
rejects the previous controls and returns to General. The Windows check
activates the existing Back control. Swift checks both destinations and
rejects repeated events. No native windows open in this check.

The component run passed 222 Swift tests across 37 suites, 25 Rust
configurations with Windows ARM64 compilation, both toolbar exchanges,
the Settings exchange and ten runner tests.

## Native search integration · QUI-604 through QUI-606

On 31 December 2026, Aven `2b21af68` with [Eidos #39](https://github.com/quiddance/eidos/pull/39)
passed 225 Swift tests in 37 reviewed classes, 25 Rust configurations
with Windows ARM64 compilation, both toolbar exchanges, the Settings
exchange and ten runner checks. The Rust runs included 21 Settings view
tests and 22 host tests. The [fixed AppKit cases](../../tools/eidos-settings-probe/native/MacSearch.md)
and [local menu journey](../../tools/eidos-settings-probe/native/MacSettingsCommand.md)
ran separately in a disposable Mac guest. The new SDK pin applies only
to isolated checks. The app and its production SDK inputs are unchanged.

## Library archive exchange · QUI-608 through QUI-610

The [dynamic Essential exchange](sidebar-view.md#dynamic-essential-preview--qui-824) uses a synthetic mailbox on each layout. It checks loading, two entries with the same name, refresh, saved results after a failure, correct selection of the second entry and rejection of stale actions. The fixture checks that the workspace file is unchanged.

On 31 December 2026, the [Swift peer](../../tools/eidos-library-check/main.swift)
and [Rust peer](../../platforms/desktop/library-view/examples/archive_exchange.rs)
exercised the real profile mapping and archive controls in memory using
Eidos #39. Two records share a title and host. The owner sends the other
profile’s record first despite its older timestamp. The view emits one
selection despite repeated clicks, none during a pending restore, then
one for the active profile on a new revision. The workspace stays unchanged.
The Swift fixture checks the complete outgoing payload and replay rejection.

The run passed 231 Swift tests in 38 suites, 25 Rust configurations with
Windows ARM64 checks, ten runner tests and the toolbar, Settings and Library
exchanges. The 24 combined host tests included both platform variants.
Each [AppKit](../../tools/eidos-settings-probe/native/Archive.md) and
[WinUI](../../tools/eidos-settings-probe/native/windows/archive.md)
host ran twice in its guest. No browser restore was exercised.

## Command editor and keyboard owner · QUI-612 and QUI-613

On 31 December 2026 the [Rust editor](../../platforms/desktop/command-view/examples/keyboard_exchange.rs)
and [Swift owner](../../tools/eidos-command-check/main.swift) exchanged
a committed synthetic edit and Shift-Return in memory. Swift checked the
exact draft, denied submission while composing and rejected replay after
acceptance. No navigation ran. This checks the component boundary. Native
key delivery and focus require separate guest evidence.

With Eidos #39 the run passed 237 Swift tests in 39 suites, 25 Rust
configurations with Windows ARM64 checks, ten runner tests and the toolbar,
Settings, Library and command exchanges.

## Conditional provider Tab · QUI-614, QUI-615 and QUI-617

On 31 December 2026 the [command peers](provider-exchange.md) checked
both platforms with Eidos #43. Pending completion left the rows available.
The Swift owner then accepted one provider selection and rejected replay.
The integrated run passed 238 Swift tests across 39 suites, 25 Rust
configurations with Windows ARM64 checks and ten runner tests. All four
exchanges passed. Both changed Rust crates also compiled for Linux ARM64.
On hosts without a Tab binding the probe expects ordinary traversal and
a selectable row. Linux runtime behavior remains unverified.

The [AppKit host](../../tools/eidos-settings-probe/native/Command.md)
passed twice on #41. The [hidden Windows host](../../tools/eidos-settings-probe/native/windows/command.md)
stopped at the activation guard on #41 and passed twice with the same
guard and #43 backend. Those guest results predate the editor lifetime
fix. The focused regression tests reproduced the retained owner and a
canonically equivalent draft replacement that blocked Return. Both passed
after the fixes. No production routing, SDK or E2E changes.

## Mac Settings heading delivery · QUI-618

The [layout owner](settings-reveal.md) passed 18 scoped tests. With this
slice the Eidos #43 integration ran 244 Swift tests in 39 suites, 25 Rust
configurations, Windows ARM64 checks, all four exchanges and ten runner
tests. The native scrolling exercise is tracked separately in QUI-620.

## Native rechecks · QUI-615 and QUI-620

With the reviewed Rust editor at 9d5cef6f and Eidos #43, the unchanged
[Mac](../../tools/eidos-settings-probe/native/Command.md) and
[Windows](../../tools/eidos-settings-probe/native/windows/command.md)
command hosts passed twice each. The activation guard remained enabled.
The [Mac Settings probe](../../tools/eidos-settings-probe/native/MacSettingsCommand.md)
also passed twice with a synthetic scrollable Profiles pane. The second
heading started outside the viewport. A search selection revealed it.
After scrolling to the third heading, replay left the viewport untouched.
Back returned to General. Actual pane enumeration remains open.

## Find across documents · QUI-621 and QUI-622

With Eidos #43 the [two-document exchange](find-exchange.md) passed for
both host policies. The owner rejected old results and repeated actions.
The full component check passed 247 Swift tests in 39 suites, 25 Rust
configurations with Windows ARM64 checks, five exchanges and 11 runner
tests. The Find example also compiled for Windows and Linux ARM64.
The simulated counts exercise reply routing. Chromium delivery stays open.

## Tab switcher choices · QUI-623 through QUI-626

On 31 December 2026 the [chooser](tab-switcher.md), [General menus](tab-switcher-view.md)
and [preference transaction](tab-switcher-settings.md) ran with Eidos #43.
The integrated check passed 262 Swift tests in 41 suites, 25 Rust
configurations with Windows ARM64 checks, six exchanges and 12 runner tests.
The 27 combined probe tests included ordered menu replacement and teardown.
Review caught a detached-window eligibility gap and an oversized event
that could leave a revision active. Regression tests passed for both fixes.

Both [AppKit](../../tools/eidos-settings-probe/native/Switcher.md) and
[WinUI](../../tools/eidos-settings-probe/native/windows/switcher.md)
passed twice. The initial Windows assertion ran before the selection
reached Rust. The revised probe queues a competing change and requires one
intent and three disabled controls after dispatch. These are native control
checks. Browser keyboard operation, focus restoration and screen readers
remain open.

## Recent Tabs rows · QUI-628 through QUI-630

On 31 December 2026 the [Swift peer](../../tools/eidos-recent-check/main.swift)
and [Rust peer](../../platforms/desktop/desktop-view/examples/switcher_rows_exchange.rs)
used two identically labelled tabs. Both host policies stepped the highlight
back to the first item. A click on the second returned its identity once.
The stored and in-memory selections stayed on the first tab. Review caught
a private window identity mismatch and a superseded mount that could publish
again. The transfer tests cover both fixes.

The integrated run with Eidos #43 passed 270 Swift tests across 42 suites,
25 Rust configurations with Windows ARM64 checks, seven exchanges and 13
runner tests. All 28 combined-host tests passed. The isolated
[AppKit](../../tools/eidos-settings-probe/native/Recent.md) and
[WinUI](../../tools/eidos-settings-probe/native/windows/recent.md) probes
passed twice each. The first Windows check ran before the buttons loaded.
It now waits for Loaded under the existing watchdog. Both guests rejected
stale and competing actions. Real browser selection, spoken feedback,
motion and Gallery remain open.

## Startup · QUI-632 through QUI-634

On 1 January 2027 the [Startup exchange](../../tools/eidos-startup-check/main.swift)
used a synthetic workspace and an independent Mac warning value. It also
exercised the existing Windows preference setters on a disposable file.
Both policies accepted one edit per frame and rejected replay. The Mac
warning changed without altering its workspace counterpart. The Windows
peer checked the saved values and tested a disabled restore switch.

Eidos #43 passed 276 Swift tests across 43 suites, 25 Rust configurations,
eight exchanges, 14 runner tests and 29 combined-host tests. Both guest
hosts repeated the previous Tab switcher menus twice after the Rust
[shared binding](../../platforms/desktop/settings-view/src/preferences.rs)
extraction. [WinUI Startup](../../tools/eidos-settings-probe/native/windows/startup.md)
passed twice. [AppKit Startup](../../tools/eidos-settings-probe/native/Startup.md)
failed on forced delivery of a disabled selector. Preserve this failure
for upstream retest. No real quit, restart or user preference was exercised.

## General preferences and search · QUI-636 and QUI-637

On 1 January 2027 the Mac [menu peer](../../tools/eidos-switcher-check/main.swift)
applied typed changes to the existing in-memory workspace model, with no
second workspace lease. The Windows peer retained its disk readback. Both
verified all three choices and rejected repeat delivery.

The [Settings peers](../../tools/eidos-settings-check/main.swift) entered
from Links. Mac opened the transient field, selected Tab switcher with
Return and delivered the second synthetic heading once. Windows returned
no matches until the owner explicitly announced that group. The same
query then selected it. Losing the capability prevented a delayed reveal.
Back invalidated queued menu choices on both platforms in the owner tests.
Eidos #43 passed 282 Swift tests across 43 suites, 25 Rust configurations
with Windows ARM64 checks, eight exchanges and 14 runner tests. No live
pane or native application default changed.

## Disabled Startup actions · QUI-634

The ordinary performClick diagnostic also stopped at the disabled-control
precondition on #43. With the [Eidos #50 fix](https://github.com/quiddance/eidos/pull/50)
the [unchanged Startup and menu probes](../../tools/eidos-settings-probe/native/Startup.md)
and the separate diagnostic each passed twice in the isolated Mac guest.
All 29 combined host checks passed. Retain the two #43 failures. The new
evidence is for test-only #50, with no shipping SDK change.

## Settings layout and scoped sidebar · QUI-638 through QUI-641

On 1 January 2027 the [search exchange](../../platforms/desktop/settings-view/examples/search_exchange.rs)
sent mounted Startup and Tab switcher headings to both owners. After the Mac
menu closed or the Windows header cleared, each delivered index 1 only once.
The matching Eidos heading emitted one scroll request with no focus or
preference change. These are test-only layout callbacks over synthetic
group frames. See [separate native checks](settings-group-reveal.md).

The [sidebar exchange](sidebar-intents.md) checked five targets and rejected
their earlier events after refresh. The test workspace stayed unchanged.
All 286 Swift cases in 43 suites, 25 Rust configurations with Windows ARM64
checks, nine paired checks and 15 runner tests passed on Eidos #51.
The Recent Tabs fixture now releases its workspace before throwing cleanup.
The Windows job on 2d1562bb reported eight cleanup errors. Local success
does not establish Windows file handle behavior.

## General preferences after a clear · QUI-643 through QUI-645

On 1 January 2027 review of Aven dde5869a found that Startup, Tab switcher
and Sidebar could reuse a cleared revision. Every presentation attempt now
reserves a revision before reading the owner. On absence send that revision
to the view with no bytes. On exhaustion dispose of the session. The
[Swift checks](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSidebarSettingsTests.swift)
verify two successive denials and restoration for all three groups.

After Startup, the [General peers](../../tools/eidos-startup-check/main.swift)
choose Right, clear the controls at revision 2, restore them at revision 3
and enable full URL. Windows uses the actual bridge setters and verifies
the saved disposable workspace. It exercises the combined group, the
address-only switch and the position-only picker. Mac uses memory and
keeps both controls. Both paths reject replay and preserve unrelated
preferences. See [owner](sidebar-settings.md) and [view](sidebar-settings-view.md).

The local check passed 294 Swift cases across 44 suites, 25 Rust
configurations with Windows ARM64 checks, nine exchanges and 15 runner
tests. The earlier Windows cleanup regression passed its
[Windows Swift rerun](https://github.com/quiddance/aven/actions/runs/53033319264/job/164215045792)
on b63ed372. Native interaction and browser integration remain separate.
