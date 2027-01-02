# Named desktop host checks · QUI-573, QUI-575, QUI-579, QUI-583, QUI-586, QUI-592, QUI-600, QUI-605, QUI-606, QUI-610, QUI-615 and QUI-626

This standalone test links [Settings controls](../../plans/eidos/settings-view.md) with the existing [combined probe](../eidos-find-probe/combined/README.md). Folio owns the only default factory. Both Lorica factories and the Find factories remain in the same Rust archive. There is no shipping build change. Never link this test archive alongside a production Eidos runtime.

Use the same archive for the [regular window](Desktop.md) and
[toolbar](native/Toolbar.md) hosts. The [WinUI toolbar probe](native/windows/toolbar.md)
uses the same six synthetic frames as AppKit. Build the Rust archive and
native backends together with the [current component SDK](../../plans/eidos/component-check.md).
Older recipes and capture results, including the Profiles header on Eidos #58,
apply only to the recorded revisions and binaries.

## Tab switcher preferences · QUI-626

Supply the window and session from the [fixture](tests/fixtures/switcher-v1.jsonl)
to the [switcher factory](native/SwitcherProbe.h). Send ASCII `1`, `2`,
`3`, `4` in order, then an empty snapshot to retire all three controls.
Release a rejected root. Both [AppKit](native/Switcher.md) and
[WinUI](native/windows/switcher.md) consume synthetic frames without
opening a browser workspace. Wait for the native selection event to be
delivered before checking the disabled controls.

## Command editor · QUI-615

Create the [command root](native/CommandProbe.h) with the session from
the [fixed frames](tests/fixtures/command-editor-v1.jsonl) and platform
1 for [AppKit](native/Command.md) or 2 for [WinUI](native/windows/command.md).
Send ASCII `1` on the initial generation and `2` after one committed edit.
An optional `T` suffix enables the synthetic plain Tab decision for that
revision. Other plain Tab requests fall through to native traversal.
An empty snapshot retires the root. Dispose after any rejection. The
test sink receives markers and modifier flags without the typed text.
No browser action runs.

## Library archive · QUI-610

Pass the [archive factory](native/ArchiveProbe.h) the session UUID from
the [shared fixture](../../platforms/desktop/library-view/tests/fixtures/archive-v1.json)
and platform 1 for [Mac](native/Archive.md) or 2 for [Windows](native/windows/archive.md).
Each root accepts ASCII `1` for its three synthetic results, `2` for a pending
restore, `3` for an empty search and then zero bytes to retire the list.
No terminators. Discard the root on rejection. Only one enabled row can
submit per revision. The synthetic sink inspects the intent without
invoking a browser. Build the archive and native backend against the same
Eidos revision.

## About version controls · QUI-600

The [About factory](native/AboutProbe.h) accepts a canonical window UUID
and a platform value of 1 for Mac or 2 for Windows. It mounts an empty
[version view](../../plans/eidos/about-version.md). The ID validates the
factory input. Each root owns its own sequence. No browser is connected.

| Snapshot bytes | Mac | Windows |
| --- | --- | --- |
| ASCII `1` | Nightly metadata, 1.2.3, Chromium 155.1 | 1.2.3, Chromium 155.1, ARM64 |
| ASCII `2` | Development version, engine unavailable | Development preview, Chromium 155.1, x64 |
| Zero bytes | Clear the controls | Clear the controls |

Each numbered payload is one byte without a terminator. Deliver them in
order on the creating thread. Destroy the root after clear or rejection.
The x64 case exercises a label on the same ARM64 guest. The Mac app name
belongs to the surrounding window and is outside the probe. The live
About window also supplies the icon, links and acknowledgments.

Use the [AppKit](native/About.md) and [WinUI](native/windows/about.md)
instructions with the same SDK as the factory. Inspect the Copy control
without invoking it. The [in-memory checks](../../platforms/desktop/about-view/tests/version.rs)
cover selection requests and results without changing the system clipboard.

## Mac Settings search protocol

The [guest-only AppKit check](native/MacSearch.md) opens one synthetic
[transient editor](../../plans/eidos/settings-appkit.md) per scenario.
The [fixed factory](native/MacSearchProbe.h) accepts the exact window
and search session in the Windows fixture. Supply ASCII commands as
documented for the guest. Drop the entire opening on delivery failure.
Only a marker and the revision leave the editor on an edit.

For the [local menu exercise](native/MacSettingsCommand.md), use a new
[session factory](native/MacSearchSession.h) for each opening. It takes
the window and fresh session UUIDs separately, then accepts a strictly
increasing little-endian UInt64 revision and the actual Swift v1 frame.
A newer revision alone retires the editor. Discard on rejection. Never
mix the fixed scenario commands with this factory's frames.

## Windows Settings search protocol

Use the [search factory](native/SearchProbe.h) with the independent
window and session UUIDs from the [shared synthetic sequence](../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl).
Verify the packaged arrow.left and magnifyingglass glyphs first. Supply all five lines in
order, as UTF-8 without line terminators, then send zero bytes to clear.
Keep the host on the creating thread and close it on rejection.

The independent closed-list factory accepts only lines 2 and 5 and
the zero-byte clear. It requires the list to stay closed for both
updates. Run it separately from the full sequence. An unexpected
activation stops the hidden host. See the [WinUI receipts](native/windows/search.md)
before choosing the check.

The search probe reports a committed edit as `edit` without its text.
Popup changes use `visible:REV` or `hidden:REV`. The [header action](../../plans/eidos/settings-search-transfer.md)
includes the issuing window, session and revision. A highlighted row
alone cannot submit a command. These fixed frames test presentation and
event routing. No Settings service or profile participates.

## Download protocol

Use the [download factory](native/DownloadProbe.h) with the synthetic
window UUID supplied separately. The Apple build accepts platform 1 for
Mac. Use platform 2 for Windows. Check the Mac play.fill and pause.fill
templates or the packaged Windows font with those glyphs and xmark
before mounting. Treat a null result as setup failure. Transfer ownership
to one host on the creating thread and destroy the UI exactly once.

Send one UTF-8 [fixture line](../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl)
without its terminator, then zero bytes to clear. These snapshots use
revisions 1 and 2 in lifetime 1. Discard the host on any rejection.
Create a new UI for each action because the first choice consumes the
frame. Match the full ASCII reply `1|WINDOW|TOKEN|ROW|ACTION`, even
when delivery follows clear. Never perform that action.

- Windows uses line 1. The measured row is at 25%. The paused transfer
  has unknown size and a stationary decorative segment. Check that only
  the measured value is exposed as progress.
- Mac uses line 2. The factory simulates hover on the interrupted row.
  The current label says Pause Download even though the action is
  `resume`. Keep the discrepancy visible in the results.

For QUI-851, mount a separate `aven_download_reveal_probe_create` root
with the same identity and platform. Verify magnifyingglass and, on
Windows, ellipsis in addition to the playback icons. Send the six ASCII
bytes `reveal` in place of the fixture line and then clear as above.
The [Mac](native/Download.md) compact row uses simulated hover. The
[Windows](native/windows/download.md) Library row also has Actions.
Expect only `reveal` for token 11 and row 50 in the fixture UUID series.

QUI-857 adds two fresh 420 × 400 [Library roots](src/download_filter.rs)
using the same window and platform. The filter factory takes `rows`,
`matches`, then zero bytes. Require the same search editor with Example
and the same Filter Downloads button through the first two snapshots.
The empty factory takes `empty` and then zero bytes with a blank field.
Both withdraw all controls on clear and must emit no intents.
See the [AppKit](native/Download.md#library-results--qui-857) and
[WinUI](native/windows/download.md#library-results--qui-857) checks.
The markers represent synthetic snapshots and never carry user data.

Based on Aven `d16efae1`, the [row contract](../../plans/eidos/download-view.md)
and [Eidos #30](https://github.com/quiddance/eidos/tree/d84dfb3d28c3e7cc82c2e0981520506b98865706)
on 31 December 2026. These synthetic inputs cannot establish physical hover,
animation, focus, assistive announcements or behavior during a live transfer.

## Permission protocol

The [permission factory](native/PermissionProbe.h) takes a canonical window UUID
and platform 1 for Mac or 2 for Windows. Supply the fixture window separately.
A null result rejects setup. Each returned UI belongs to one host on its
creating thread. Destroy it once. Discard the host on any snapshot rejection
because the native hierarchy may still show the previous frame.

Send the [four synthetic JSON lines](../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl)
in order, one exact UTF-8 line per snapshot without line terminators. The
factory assigns revisions 1 through 4 and opening numbers 1, 1, 2, 3.
A fifth snapshot of zero bytes clears the third opening. Use a new root to
repeat. Other sequences fail closed. Handle each intent as the exact ASCII
bytes `1|WINDOW|TOKEN|ACTION` with `allow`, `allow-once` or `block`.
The fixture supplies the token and controls eligibility. No host permissions
or actual requests participate.

Reviewed 31 December 2026 against Aven `d45be902`, its
[permission view](../../plans/eidos/permission-view.md) and Eidos #29.
The [headless host tests](tests/host.rs) exercise disabled choices, exact
single-use replies, stale nodes, clear and rejected inputs in the standalone
Rust archive. Native rendering, accessibility and live grant behavior are
outside these tests.

## Settings protocol

Supply the known synthetic window and transfer session independently as canonical UUID bytes to [aven_settings_probe_create](native/SettingsProbe.h). Each input lives through the call. Reject null and give each returned Eidos UI to exactly one host on its owning UI thread. Close it once. The factory has no fallback owner.

Each delivery is a positive, strictly increasing little-endian UInt64 revision followed by the unmodified Swift transfer bytes. An empty body explicitly clears controls. Reject an old revision without replacing a newer valid frame. An invalid current frame consumes its revision. Hosts only flush accepted snapshots, so retire the transfer and explicitly clear at a newer revision or close on a delivery failure. Never treat a failed delivery as proof of a visible clear.

[The factory](src/lib.rs) registers one snapshot handler and emits unchanged Settings intent bytes. Validate each delivered intent with the current Swift owner even after an accepted click. Retire it on teardown. Neither a queued event nor a retained control establishes current authority.

## Build on the Mac host

Run from the Aven worktree root in zsh with the pinned clean Eidos sibling `920cb43701b89963f67cf692dbbeda907c3195fc`, matching Custos sibling `b0ffc57d7b1a659e912b1fc13515b89aa83adf62`, Xcode Swift, both ARM64 Rust targets and the locked offline dependencies. The crate applies the existing local Eidos patch at the workspace root. Require one Eidos and one Lorica UI `144896ff`. Run the following steps together in a [disposable build session](../../docs/BUILD_SESSIONS.md).

```zsh
(
set -e
: "${AVEN_BUILD_SCRATCH:?disposable session required}" "${CARGO_TARGET_DIR:?}"
cd tools/eidos-settings-probe
cargo fmt --check
cargo tree --offline --locked -i eidos
cargo tree --offline --locked -i lorica-ui
cargo clippy --offline --locked --all-targets -- -D warnings
cargo test --offline --locked
for target in aarch64-apple-darwin aarch64-pc-windows-msvc; do
cargo build --offline --locked --lib --target "$target"
done
)
```

Check native definitions with Xcode LLVM. Expect one strong text definition of each symbol in each archive. Excluding bitcode avoids mixing the Rust and Apple LLVM bitcode versions.

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
for lib in "$CARGO_TARGET_DIR"/aarch64-apple-darwin/debug/libaven_settings_probe.a "$CARGO_TARGET_DIR"/aarch64-pc-windows-msvc/debug/aven_settings_probe.lib; do
  xcrun llvm-nm --no-llvm-bc --defined-only --extern-only "$lib" |
    grep -E ' [A-Z] _?(eidos_app_create|aven_lorica_privacy|aven_lorica_page|aven_find_create|aven_find_presented_create|aven_settings_probe_create|aven_desktop_probe_create|aven_toolbar_probe_create|aven_permission_probe_create|aven_download_probe_create|aven_download_reveal_probe_create|aven_download_filter_probe_create|aven_download_empty_probe_create|aven_search_probe_create|aven_closed_search_probe_create|aven_mac_search_probe_create|aven_mac_search_session_create|aven_about_probe_create|aven_archive_probe_create|aven_command_probe_create|aven_switcher_probe_create|eidos_ui_updates|eidos_ui_snapshot)$'
done
```

Build the [synthetic consumer](native/main.swift) without launching it. Compile the existing bridge source files with AvenCore's package name to use their internal test surface without new exports. Keep Swift preconditions enabled.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$AVEN_BUILD_SCRATCH/stage/settings-host"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
xcrun swift build --scratch-path "$AVEN_BUILD_SCRATCH/swift" --target AvenCore -j 4 > "$out/build.log" 2>&1
tail -2 "$out/build.log"
core="$AVEN_BUILD_SCRATCH/swift/debug"
lib="$CARGO_TARGET_DIR/aarch64-apple-darwin/debug/libaven_settings_probe.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -j 4 -target arm64-apple-macosx14.0 -package-name aven -module-cache-path "$out/cache" -I "$out" -I "$core/Modules" -import-objc-header "$probe/SettingsProbe.h" "$probe/main.swift" core/Sources/AvenCoreDesktopBridge/DesktopSettings{Navigation,Search,Transfer}.swift "$core"/AvenCore.build/*.swift.o "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/SettingsHost"
codesign --force --sign - "$out/SettingsHost"
codesign --verify --strict --verbose=2 "$out/SettingsHost"
shasum -a 256 "$out/SettingsHost"
otool -L "$out/SettingsHost" |grep -vE '(/System/Library/|/usr/lib/)'
```

Run only the verified signed copy in the isolated macOS guest Aqua session, with no arguments. Require exit zero and `PASS Settings AppKit roots, scoped snapshots, selection, intent routing and retirement`. The executable creates two windowless AppKit roots. It uses the real Swift transfer with synthetic Mac and Windows capability inputs. The second root exercises Windows data in AppKit. It cannot qualify WinUI.

## Evidence and limits

Reviewed Aven `0491dd58`, the [Find transport extraction](../../plans/eidos/find-component.md) at `afd8d9fb` and the [Settings owner](../../plans/eidos/settings-search.md) at `0c70a6b6` on 31 December 2026 for QUI-573. Sources include the [Settings owner](../../plans/eidos/settings-navigation.md), [transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsTransfer.swift), [Find consumers](../eidos-find-probe/native/README.md), [Eidos embedding contract](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/docs/native-integration.md) and [AppKit host](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/backends/apple/EidosHost.swift).

[Headless ABI tests](tests/host.rs) exercise named factory ownership, exact intent bytes, replay, independent roots and retirement. On 31 December 2026 the driver reported two isolated macOS guest passes with source `7a474db66133db8599de0413d577c71e05efaba2` and ad hoc signed executable SHA-256 `8e429269cfd7678517e081b419bc410236e4918b06f5738d809943bf79acf80c`. Guest staging retired after verification. These results apply to that candidate only. Native focus, assistive technologies, window chrome, actual provider state, pane content, history, search, visual fidelity and browser activation require separate integration evidence.

After integrating the shared Find transport and Settings search owner on 31 December 2026, the driver ran the ad hoc signed executable from `71d9a2b0575cd422dd1fecf2a6a074ed7fa4fb19` (SHA-256 `2156617f37a332fc2140e86f0e3a82f9df78df945eaa44fbdabddab1d417c6dc`) twice in the offline macOS guest. Both runs printed the required success line and exited 0. The retirement receipt confirmed guest shutdown and clean staging.
