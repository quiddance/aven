# Windows Find snapshots · QUI-548

[Capture.cpp](Capture.cpp) runs a single side in a hidden Windows ARM64 process.
The main route takes the real [PageFindBar](../../../../platforms/windows/WinUI/PageFindBar.h)
out of its closed popup by explicit instantiation for this fixture only. It
uses inert callbacks. The candidate mounts `aven_find_presented_create` inside
the same kind of outer WinUI border. Only the chosen side is constructed.
Both default to the ordinary [browser palette](../../../../platforms/windows/WinUI/BrowserBackground.h#L308-L342).
No browser, native activation, desktop capture or real input is involved.

## Host build

Start from the candidate checkout with clean [Eidos #22](https://github.com/quiddance/eidos/pull/22)
in the adjacent `eidos` directory. Follow the [WinUI toolchain setup](../../native/README.md#winui)
on macOS. Set MAIN and CANDIDATE to reviewed full revisions before building.
The same executable contains both paths. Only use it when every reference
input is identical to fetched main. Check the compiler inputs and provenance
separately. The collector and harness themselves belong to the experiment.

```sh
set -e
test "$(git rev-parse origin/main)" = "$MAIN"
test "$(git rev-parse HEAD)" = "$CANDIDATE"
test "$(git -C ../eidos rev-parse HEAD)" = 7fc24b92ad237326e1a0b33d902c48df57fe4ee2
test -z "$(git -C ../eidos status --porcelain)"
git diff --exit-code "$MAIN" -- platforms/windows/WinUI assets/icons platforms/desktop/icons platforms/desktop/prototype
test -z "$(git status --porcelain)"
export CARGO_TARGET_DIR="$PWD/.local/combined-target"
probe=tools/eidos-find-probe/combined/Cargo.toml
features=aven-find-probe/apple-submit-selection,aven-find-probe/button-feedback,aven-find-probe/windows-accelerator,localized-counts
cargo tree --offline --locked --manifest-path "$probe" --features "$features" -i eidos
cargo build --offline --locked --manifest-path "$probe" --features "$features" \
  --target aarch64-pc-windows-msvc --lib
archive="$CARGO_TARGET_DIR/aarch64-pc-windows-msvc/debug/aven_combined_probe.lib"
"$EIDOS_LLVM_BIN/llvm-nm" --defined-only --extern-only "$archive" |
  grep -E ' (eidos_app_create|aven_lorica_privacy|aven_lorica_page|aven_find_create|aven_find_presented_create|eidos_ui_updates)$'
```

The combined build enables the same features as the Mac collector.
Windows still supplies plain strings to preserve the native WinUI formatting.
Use Aven `61485b95` to reproduce the earlier #21 host comparisons.

Require a single Eidos package and one definition of each listed symbol.
Link only `$CARGO_TARGET_DIR/aarch64-pc-windows-msvc/debug/aven_combined_probe.lib`
as the Rust archive. Record its hash, both full Aven revisions, the combined
lockfile hash and the sibling revision. Cargo does not pin the local Eidos
checkout. Recheck the revisions and clean trees after building. A dirty
development run cannot establish a comparison for a committed revision.

Use the [macOS host builder](build.py) with Python 3.10+ and the same
[Eidos #22 Arm64 helper](https://github.com/quiddance/eidos/blob/7fc24b92ad237326e1a0b33d902c48df57fe4ee2/scripts/winui.py),
backend and headers reviewed on 31 December 2026 for QUI-548. Set `EIDOS_LLVM_BIN` to the host LLVM bin directory,
`EIDOS_MSVC_ROOT` to the extracted MSVC SDK and `EIDOS_WINUI_PROVIDERS` to
the pinned WinUI providers, all absolute paths. Start from a clean shell
without global compiler, linker or include overrides. Set ARCHIVE_SHA256
to the independently recorded lowercase SHA-256 of the verified archive.
The digest alone cannot verify its source or Cargo flags.

```sh
python3 -I -B tools/eidos-find-probe/visual/windows/build.py \
  --main "$MAIN" --candidate "$CANDIDATE" \
  --archive "$archive" --archive-sha256 "$ARCHIVE_SHA256"
```

The builder checks local origin/main, HEAD, the clean trees and archive
before compilation and after linking. The candidate must include fetched
main and differ from it. The builder compares WinUI, shared desktop
icons and prototype headers and icon assets with main. It also rejects
extra files in the checked include directories, including ignored files.
Use a fresh `.local/visual-windows` slot. A failed build may leave partial
outputs. Inspect and retire them under the build retention policy before
retrying. The builder never removes or overwrites a slot.

Retain the JSON receipt for the two Aven revisions, Eidos revision and
source, lockfile, archive, object and executable digests. Record SDK and
runtime identities separately. Stage `.local/visual-windows/FindCapture.exe`
with the matching app-local runtime, [font and license](../../presentation/README.md).
Verify independent files and the executable digest on the guest. Use the
verified executable SHA-256 as BUILD. The builder never runs the collector.

### Optional Windows system palette · QUI-547

The default above stays on Eidos #22. For the palette probe, use a clean
[Eidos #25](https://github.com/quiddance/eidos/pull/25) sibling at
`75139a99879b82c9dc2425cd019a1764b37e2025` instead in every step,
including the revision check. Append `,aven-find-probe/windows-palette`
to the feature list before building the Rust archive. Pass `--eidos 25`
to the builder. Rebuild the archive and native host together. The new
WinUI host supplies an extended environment snapshot.

The builder requires one presented Find factory. The palette-enabled
archive must also expose one `aven_find_windows_palette_v1` marker.
The default archive must have none. The marker checks the chosen feature
only. Verify source revisions, lockfile, compiler and archive digest
independently as above.

In the [shared presentation](../../src/presentation.rs), Windows
high contrast uses the system foreground for query text and opaque
secondary ink for the count, magnifier, button content and focus edge.
The placeholder keeps the native high-contrast resource. Fill, hover
and press use the existing Aven opacities. The host owns popup color.
This follows Aven `6213bb76` [SidebarStyle](../../../../platforms/windows/WinUI/SidebarStyle.h#L282-L319)
and [PageFindBar](../../../../platforms/windows/WinUI/PageFindBar.h#L41-L112)
and the Eidos #24 environment API, reviewed on 31 December 2026.
Synthetic tests vary system colors without changing light or dark mode.
The capture groups below exercise ordinary contrast only. The packager
rejects high-contrast streams. A dedicated guest with high contrast
enabled is still needed for rendered and live notification checks.

### Ordinary capture with the merged Eidos stack · QUI-751

For the merged stack through Eidos #58, use the clean sibling at
`b27be02597a8a21a4121d8069963acea2cf392b8` in all host checks above.
Keep the palette feature from the #25 procedure, build the combined archive
and pass `--eidos 58` to the builder. The separate `--attached` popup
diagnostic still requires #54. Rebuild the WinUI backend and collector
together and record fresh reference pins for all six setups.

The reference inputs were checked against Aven
`dbcc41058644399a277b1ed6dd0a672e1af7a5a9` on 2 January 2027.
[CreateSurface](Capture.cpp) constructs the native PageFindBar for main.
The candidate [presented factory](../../src/presentation.rs) mounts the
[shared Find view](../../src/lib.rs) with desktop appearance. Verify the
same source paths and clean inputs again for the exact revisions in each run.
These synthetic panel captures do not exercise a live browser or popup shadow.

## Capture

Use disposable private storage outside the checkout. From a hidden guest
runner launch with shell execution disabled, CreateNoWindow enabled,
WindowStyle hidden and binary stdout and stderr piped separately. Drain
both asynchronously. Save stdout bytes verbatim without PowerShell text
redirection. Require exit 0, the hidden capture PASS line on stderr and
verified process retirement for each invocation. The watchdog is 15 seconds.
Keep every failure and never reuse a run ID or overwrite a directory.

First run `--environment` and save stdout as environment.bin. From the private
evidence directory, set PACK to the absolute path to [collect.py](collect.py).
Declare the required sets **before** collecting pixels. Include the
initial-empty comparison for first presentation.

```sh
for setup in initial fresh mounted retained absent private; do
  python3 -B "$PACK" plan environment.bin "$setup.json" --setup "$setup"
done
```

Each row below needs two separate invocations per side. Save stdout in
a different file for each invocation. Keep the setups separate.

| Setup | Reference | Candidate | When the palette changes |
| --- | --- | --- | --- |
| fresh | `--fresh-main` | `--fresh-candidate` | Create the controls for each theme, then apply colors before mounting. |
| mounted | `--main` | `--candidate` | Mount first, then apply light and dark colors to the same controls. |
| initial | `--initial-main` | `--initial-candidate` | As in fresh, with the query empty from the start. |
| private | `--private-main` | `--private-candidate` | Apply the normal-contrast private palette before mounting once in dark mode. |
| absent | `--absent-main` | `--absent-candidate` | As in fresh, with a nonempty query and zero matches. |
| retained | `--retained-main` | `--retained-candidate` | Apply light before mounting, then switch to dark and back to light on the same editor. |

### Which order to test

Source trace at Aven `fb8e375e`, 31 December 2026. The
[application launch path](../../../../platforms/windows/WinUI/window.cpp#L192-L204)
installs XAML control resources before invoking the launch callback.
[AvenView](../../../../platforms/windows/WinUI/AvenView.h#L173-L178) constructs
Find with the browser style. [PageFindBar](../../../../platforms/windows/WinUI/PageFindBar.h#L53-L66)
assigns the editor brush and local resources, then
[parents the panel to a closed popup](../../../../platforms/windows/WinUI/PageFindBar.h#L128-L132).
The browser root and the Find popup have separate attachment points.

- The [pinned island](../../../../platforms/windows/WinUI/window.cpp#L5488-L5493)
  attaches the [browser root during WM_CREATE](../../../../platforms/windows/WinUI/window.cpp#L5063-L5073)
  and [applies the palette before showing the HWND](../../../../platforms/windows/WinUI/window.cpp#L966-L971).
  Both [native window](../../../../platforms/windows/WinUI/window.cpp#L766-L800)
  and [fallback island](../../../../platforms/windows/WinUI/window.cpp#L875-L880)
  also apply the theme during setup. [Theme application](../../../../platforms/windows/WinUI/AvenView.h#L1107-L1120)
  [recolors the shared brush](../../../../platforms/windows/WinUI/SidebarStyle.h#L282-L287)
  and [sets the panel background](../../../../platforms/windows/WinUI/PageFindBar.h#L161).
- [Private windows](../../../../platforms/windows/WinUI/PrivateWindow.h#L49-L63)
  [build before attaching root content](../../../../platforms/windows/WinUI/PrivateWindow.h#L83-L87).
  [Build applies](../../../../platforms/windows/WinUI/PrivateWindow.h#L2012-L2015)
  a [dark or high-contrast palette](../../../../platforms/windows/WinUI/PrivateWindow.h#L2545-L2580).
  [Private Find](../../../../platforms/windows/WinUI/PrivateWindow.h#L534-L548)
  requires a ready, mounted owner.
- [Regular Find](../../../../platforms/windows/WinUI/AvenView.h#L2685-L2695)
  and private Find call [Show](../../../../platforms/windows/WinUI/PageFindBar.h#L174-L197).
  Only then does a closed popup receive its XamlRoot and open. Missing roots
  or constrained popups fail. The focus flag controls focus and selection.
  Hiding retains the query. This trace establishes call order only. It
  cannot date the editor's Loaded event or first rendered glyph.

For regular-window CI, require **initial** and **fresh** for first presentation.
Also cover an already themed panel with a nonempty query retained through
light → dark → light, with no intervening query writes or snapshot updates.
Check a subsequent clear and restore separately. Keep **mounted** as an
additional diagnostic. It attaches the Find panel before its first palette
and clears the query before dark. This sequence cannot isolate recoloring
of a retained query in an open popup. Preserve all existing comparisons and failures. The hidden
fixture cannot qualify popup opening, focus, private window behavior or high contrast.

For a changed native query the collector observes `TextChanged` before
supplying the synthetic count. The [native handler](../../../../platforms/windows/WinUI/PageFindBar.h#L82-L85)
resets the count. The closed popup suppresses search, so no search callback
is expected. Both sides retain the first 10 ms dispatch delay. Only a changed
native query can wait longer, up to 50 dispatches total with the same delay.
The process watchdog remains in force. Missing delivery fails the run.
The collector checks count visibility and, for nonempty queries, text and
trimming separately before and after rendering. A late reset could explain
the earlier #19 failure, but that run did not identify the failed predicate.
The cause remains unconfirmed.

For each setup, set prefix to `fresh`, `mounted`, `initial`, `absent`, `retained` or `private` and use the following file names.

```sh
set -e
for side in main candidate; do
  rev="$MAIN"
  if [ "$side" = candidate ]; then rev="$CANDIDATE"; fi
  for sample in first repeat; do
    run="$prefix-$side-$sample"
    python3 -B "$PACK" "$side" "$run.bin" "$run" --setup "$prefix" \
      --revision "$rev" --build "$BUILD" --run "$run"
  done
done
```

Use the [strict snapshot workflow](../../../../plans/eidos/desktop-snapshots.md)
with the relevant required file and independently recorded main manifest digest.
Set `tool` to the absolute path of `tools/desktop_snapshots.py`. Run once
per setup with the recorded main digest in `PIN` and the capture revisions.

```sh
python3 -B "$tool" paired "$prefix.json" "$prefix-main-first" "$prefix-candidate-first" \
  --main-repeat "$prefix-main-repeat" --candidate-repeat "$prefix-candidate-repeat" \
  --main-revision "$MAIN" --candidate-revision "$CANDIDATE" --baseline-sha256 "$PIN"
```

Exit 1 reports differences. Exit 2 rejects the evidence or command.
Never promote a mismatching or unreviewed capture.

The original three setups sample light then dark. Fresh and mounted use short, long and
empty counts at 360, 240, 249 and 250 DIP. The query is alpha until cleared.
Initial uses only empty counts at 250, 249, 240 and 360 DIP. Each checkpoint
uses the dispatch rule above before count refresh, then waits for two compositor
commit requests with a 100 ms delay after each. These are scheduled waits,
not elapsed-time measurements. The panel must be loaded at the origin,
48 DIP tall at 100% scale, with the expected active theme and query, no
editor focus or selected text, and the expected count visibility and trim.
RenderTargetBitmap reads only the panel including the outline, excluding
shadow beyond its bounds. Preserve packed top-left premultiplied BGRA8
in the ordinary SDR sRGB pipeline. No color conversion is performed.
Use only a verified SDR guest. Each header includes Windows device family
version, XAML language, system contrast, animation setting and scale.
High contrast and other scales are outside this fixture. The checked
protocol covers synthetic static states only. Full journey, motion,
private windows, screen reader and keyboard checks remain separate.

## Control checks across all setups

For each side the collector checks the same controls before and after
rendering all 87 panels (24 fresh, 24 mounted, 8 initial, 8 absent, 7 retained
and 16 private).
The editor must be visible, enabled and named “Find in page”. Find Previous
and Find Next must be enabled exactly when the query is nonempty. Close
Find must remain enabled. All three buttons must be loaded, visible and
named. Their 24 × 24 DIP layout bounds must fit inside the panel and follow
the editor and any visible count in Previous, Next, Close order without
overlapping each other. The checks read WinUI properties without changing
focus, dispatching actions or adding fields to the frame stream.
They do not establish pointer hit testing, occlusion or screen reader output.

The checks follow Aven `1892707e` [editor setup](../../../../platforms/windows/WinUI/PageFindBar.h#L44-L54),
[button order](../../../../platforms/windows/WinUI/PageFindBar.h#L116-L128),
[availability and sizing](../../../../platforms/windows/WinUI/PageFindBar.h#L199-L216)
and [presented control readbacks](../../presentation/FindPresentation.cpp#L428-L446)
reviewed on 31 December 2026 for QUI-548.

## Retained query

Use `--setup retained` as its own [suite group](../../../../plans/eidos/desktop-snapshots.md#run-all-migration-groups-together)
with four distinct runs and independent requirements and main manifest
digests. This opt-in sequence starts with `retained-light-seed-360`. Each
frame is 360 × 48 DIP. The last two columns describe the editor at both
checks around the bitmap. Event counts are cumulative on each side.

| Theme | State | Action | Query | TextChanged |
| --- | --- | --- | --- | --- |
| Light | seed | Set query and short count | alpha | 1 |
| Dark | retain | Switch theme | alpha | 1 |
| Dark | wait | Wait another sampling interval | alpha | 1 |
| Light | retain | Switch back | alpha | 1 |
| Light | wait | Wait another sampling interval | alpha | 1 |
| Light | clear | Clear query and collapse count | empty | 2 |
| Light | restore | Restore query and short count | alpha | 3 |

The collector applies no query, count, resize or snapshot commands during
the four retain and wait frames. Each includes the ordinary 10 ms dispatch
and two commit waits. It checks the editor's actual theme, text, focus,
selection and event count before and after rendering. The paired comparison
checks all pixels, including the query. This synthetic sequence keeps the
query intact for the full round trip. Earlier scratch captures that also
cleared the dark query cannot qualify it.

## Synthetic private palette

Use `--setup private` for a separate group of 16 static panels. Following
[PrivateWindow::ApplyTheme](../../../../platforms/windows/WinUI/PrivateWindow.h#L2545-L2580)
at Aven `79e9e855`, reviewed 31 December 2026 for QUI-548, apply the dark
palette once before attaching the panel. Before and after each bitmap,
check the panel and editor themes, opaque popup background `#1a1e26` and
editor foreground `#f5f7fa` alongside the regular control assertions.
The paired comparison checks painted pixels independently of these brush
readbacks.

Start at `private-dark-empty-360`. On the same controls sample 360, 240,
249 and 250 DIP in that order for each state. Start empty with disabled
arrows, then use `alpha` with short and trimmed long counts, followed by
`absent` with a visible `0 of 0` and enabled arrows. The
[packager tests](../../../tests/test_find_private_capture.py) check both
streams, including order and group identity. This fixture never creates
a private window, profile or browser session. It cannot establish privacy
isolation, high contrast behavior, physical input or live search results.

## Nonempty query with zero matches

Use `--setup absent` for a separate eight-frame group starting at
`absent-light-no-match-250`. Apply each palette before mounting fresh
controls. Sample 250, 249, 240 and 360 DIP in light, then dark. Supply
the synthetic query `absent` and a zero result without dispatching input.
Before and after each bitmap, require the editor's expected theme and text
and a loaded, visible, untrimmed `0 of 0` with positive layout dimensions.
All three buttons must be enabled. [PageFindBar](../../../../platforms/windows/WinUI/PageFindBar.h#L199-L205)
enables navigation whenever the query has text, even with no matches.

This group follows the [Mac no-match fixture](../macos/FindCapture.swift#L178)
and native Windows availability rule at Aven `c2f71aad`, reviewed on
31 December 2026 for QUI-548.
The [synthetic packager tests](../../../tests/test_find_absent_capture.py)
check both sides and reject an empty-query stream. Neither the packager
nor the hidden collector exercises Chromium search.

## Initial empty query

Use `--setup initial` to package eight frames with separate IDs starting
with `initial-light-empty-250`. Each theme gets new controls, with no
preceding short or long query. The first sampled panel is 250 DIP wide.
The candidate retains its ordinary 360 × 46 host initialization. Before
and after each bitmap the collector checks for a collapsed count and
loaded, visible, named controls. Find Previous and Find Next must be
disabled and Close Find must be enabled. These are readbacks of native
properties. The collector never forces a button state.

A separate 31 December 2026 scratch diagnostic used the main inputs from
`b7301222`, collector source from `aa0e4b15` and Eidos #20. Its Windows ARM64
executable SHA-256 was
`6cc60f9f99e2bacf3c242a6285685bd09e621bd9ec4cc87c97e4c069f3806c9f`.
With fresh controls and an initially empty query, it captured 250 DIP
three times, 249 once and 250 three more times per theme. In two independent
pairs, every light frame differed at 48 pixels in the arrow glyphs, with a
maximum channel difference of 59. Dark frames differed at one pixel on the
query curve at (126, 11) at 250 DIP and matched at 249 DIP. Those captures
did not check button availability. They motivate this setup and do not
establish a cause or qualify the new sequence. Keep the standard comparisons
and their failures separate.

## Qualification on 31 December 2026

The Windows ARM64 guest reported 10.0.26300.10251, en-US, 100% scale,
normal contrast and normal motion. The fixture uses sRGB XAML brush values.
It does not verify display profiles or HDR. The host built the collector
against main `a3cfd503a83a29eeb315b8295dae404918f97a3d` reference inputs,
candidate `022034f4ad0e90eb13472dda41ef1a86436bf07a` and the Eidos revision
above. The executable SHA-256 was
`dbd270c6d2334c28218542770e2a4b0ae2fa2e9c4f10e5b726811d57e0e5811e`.

The paired checker at `4c7e98a8` exited 1 for both retained sets. It used
the original capture revisions, without rebuilding either side.
Each comparison covers 24 frames and 316,512 pixels. Each cell gives
changed frames / changed pixels / largest absolute channel difference.

| Setup | Main vs main repeat | Candidate vs candidate repeat | Main vs candidate | Main repeat vs candidate repeat |
| --- | --- | --- | --- | --- |
| Fresh | 3 / 3 / 8 | 2 / 2 / 10 | 2 / 2 / 10 | 3 / 3 / 10 |
| Mounted | 0 / 0 / 0 | 1 / 1 / 10 | 15 / 2367 / 219 | 16 / 2368 / 219 |

Both mounted candidate comparisons differ on 169 query pixels in each of
14 frames. At (49, 24) in the short 360 DIP samples, main shows black in
light and #1a202b in dark. The candidate shows #1a202b and #f5f7fa,
respectively. Both fresh sides agree at this point. The earlier mounted
development run also showed the text difference and one varying pixel on
main repeat. This isolates a dependency on setup in the harness. It does
not establish how a visible popup responds to a system theme change.

Neither setup qualified for exact parity. Preserve repeat instability and
the mounted color discrepancy separately. No pixels were masked.

## Paths to an attached theme update

A live update is possible by source inspection. The root's
[ActualThemeChanged](../../../../platforms/windows/WinUI/window.cpp#L4656-L4665)
and [WM_SETTINGCHANGE or WM_THEMECHANGED](../../../../platforms/windows/WinUI/window.cpp#L5010-L5013)
call ApplyTheme without dismissing Find. That method
[updates the Find controls](../../../../platforms/windows/WinUI/AvenView.h#L1107-L1120).
A notification alone need not change colors. The
[Space appearance](../../../../platforms/windows/WinUI/BrowserBackground.h#L292-L310)
can force light or dark, while default follows the effective root theme.

[Space style updates](../../../../platforms/windows/WinUI/window.cpp#L2028-L2031)
and [swipe previews](../../../../platforms/windows/WinUI/AvenView.h#L451-L460)
can also reapply colors. The [sidebar editor](../../../../platforms/windows/WinUI/AvenView.h#L4560-L4577)
requests Find dismissal before editing. These paths have different lifetimes.
The mounted fixture exercises direct palette application only. Whether an
open popup stays visible and renders the same pixels during a real system
change remains unverified.

## Paired replay with feedback and accelerators

On 31 December 2026 the Mac host cross-built the Windows ARM64 collector
using [Eidos #19](https://github.com/quiddance/eidos/pull/19)
`8a215e3765edc891d9aa940d61c5ac086b488829`. The [Mac replay](../macos/README.md#feedback-and-accelerator-replay)
used the same combined Rust feature set. The Windows guest ran both
versions with main `a3cfd503` and candidate `9f56ca1e`. Each comparison
covered 24 static panels in a hidden host. Both sides reproduced their own
frames exactly in the completed runs.

| Setup | First pair, changed frames / pixels | Second pair, changed frames / pixels | Maximum channel delta | Paired exit |
| --- | ---: | ---: | ---: | ---: |
| Fresh | 0 / 0 | 0 / 0 | 0 | 0 |
| Mounted | 16 / 2368 | 16 / 2368 | 219 | 1 |

The first fresh reference execution stopped at the count check for the
light short 360 DIP case before returning a frame. Retained that failure
and used one unchanged retry in the completed set. Two transport failures
were recorded separately. A successful repeat leaves that intermittent
failure unresolved. The strict [evidence export](../../../../plans/eidos/desktop-snapshots.md)
retained each raw frame and all channel deltas. None became a stable
baseline. See the [button state diagnostic](../../presentation/WindowsInput.md#accelerator-and-feedback-readback-with-eidos-19)
for separate forced template comparisons.

## Repeated snapshots after navigation privacy landed

On 31 December 2026 QUI-548 used main `b7301222`, Eidos #20 at
`1db4784a` and the shared archive with Lorica `acbdeaa6`. The Windows
collector at `aa0e4b15` had SHA-256
`70c9cbd169e0a3469ee7fe59e4aa98ed6766b1c4e334bc4836f6794dde8a0ff4`.
The WinUI and icon sources matched main. The macOS collector at
`399de71c` used the same Aven product and probe inputs. The additional
Windows change affected the synthetic collector only.

Both guests used ARM64, 100% scale, en-US, normal motion and contrast.
The Windows guest reported SDR on all active paths. Its eight hidden
runs returned all 24 frames each, without retries. No count assertion
failed this time. Keep the earlier count failure on record.

| Capture | First comparison, frames / pixels changed | Second comparison | Main repeat | Candidate repeat |
| --- | ---: | ---: | ---: | ---: |
| Windows fresh | 0 / 0 | 2 / 2 | 1 / 1 | 1 / 1 |
| Windows mounted | 15 / 2367 | 16 / 2368 | 1 / 1 | 0 / 0 |
| macOS | 20 / 10678 | 20 / 10678 | 0 / 0 | 0 / 0 |

The main manifest hashes, in table order, were

- `ea8cf59b54a9f07cb047e776f3ba5f0caca2de6c74d6f1b15db761b9310a01e8`
- `a25d8bd95a96d0dcd28b31dfedbbfa9f86a5b84aed49cadb84abcd95723fbda9`
- `84066f59525c72f51c22251ba679a8324fc910e3cada49971a24d0dcccbf7afe`

All three strict comparisons exited 1. Each Windows repeat difference
was at (126, 11) on the curved edge of an empty 250 DIP query field.
Only those three samples differed from their corresponding #19 buffers.
The mounted query color discrepancy persisted. Repeat variation occurred
on both sides, so the cause of that edge change is unresolved. On macOS
the largest channel difference remained 2. Both separate Find Next
tracking runs passed on the mounted Mac collector, including cancellation,
reentry and disabled input. All guest copies were retired. No comparison
was promoted and no pixel was excluded. Real browser popup focus, native
input and transitions still require separate checks.

## Initial disabled button comparison · QUI-548 and QUI-547

On 31 December 2026 the Mac host cross-built collector `64182b72` against
two Eidos checkouts. Both used identical Aven WinUI and icon inputs from
main `b7301222`. Only the Eidos Windows backend changed among the linked
dependencies. The ARM64 Windows guest ran with the same display settings
as above. The required eight-frame set had SHA-256
`aae085e4d2f067f79126bb3622164b91fb4aa12308c9e2c4a79152ba15b244b8`.

| Eidos | Windows executable SHA-256 | First main manifest SHA-256 |
| --- | --- | --- |
| #20 at `1db4784a` | `618bebedc809a988187ded9f7435499217ecf9a3bd5837d6f0b5e8b8cf3ab8f9` | `a9c89f472dce38921e437d1dd8017c3746a0c7530de5257c9a3c06378675ca7e` |
| Disabled foreground candidate `ae1bd396cbd4a893024e509d4625f518e5583f3b` | `704ce13c4461640c685483b2f7aec5c707a36fe77c2458fbf2c06797ec05eca1` | `9aadddb0fe3a02f019f57e5ae3f853af25c44ed110cead620c9625cd67ac1e29` |

All button assertions passed. The native streams matched across builds.
Each side repeated exactly. With #20, all four light frames differed by
48 pixels each in the two arrow glyphs. The largest channel delta was 59.
All four dark frames matched. With the candidate all eight frames matched
in both pairs. The Eidos change preserves the owned foreground brush on
palette changes. This test does not change the shipping SDK or claim
that real popup behavior is verified.

The candidate also completed all eight fresh and mounted runs without
a count failure. Both strict comparisons still exited 1.

- Fresh had three single-pixel differences in the first pair and none
  in the second. All three changed on main between repeats. The candidate
  repeated exactly. The affected dark frames were short 360, short 240
  and long 249. The main manifest SHA-256 was
  `3257d0d42f6fa4dd5535aa623c92b0d15fe015d380d21554b7dbc717d3e59ab9`.
- Mounted differed in 15 frames and 2,367 pixels on each pair, with both
  sides stable. The query color differences remain. The main manifest
  SHA-256 was
  `6c42b778a9fd7e1bd479a19579fec51170277616e26ee82ee3c41469635efaac`.

These runs used the original required sets. No baseline was promoted.

### Eidos #61 · QUI-751

Use the same ordinary palette configuration as #58 with the clean sibling
at `ce3c7a2b74a62684559bd1bfd017007b98723668` and `--eidos 61`.
Keep the attached diagnostic off. The [six-plan comparison](../../../../plans/eidos/desktop-snapshots.md#find-on-current-main-and-merged-eidos-61--qui-751)
retains all differences, including repeat variation.
