# Windows Find snapshots · QUI-548

[Capture.cpp](Capture.cpp) runs a single side in a hidden Windows ARM64 process.
The main route takes the real [PageFindBar](../../../../platforms/windows/WinUI/PageFindBar.h)
out of its closed popup by explicit instantiation for this fixture only. It
uses inert callbacks. The candidate mounts `aven_find_presented_create` inside
the same kind of outer WinUI border. Only the chosen side is constructed.
Both use the ordinary [browser palette](../../../../platforms/windows/WinUI/BrowserBackground.h#L308-L342).
No browser, native activation, desktop capture or real input is involved.

## Host build

Start from the candidate checkout with clean [Eidos #16](https://github.com/quiddance/eidos/pull/16)
in the adjacent `eidos` directory. Follow the [WinUI toolchain setup](../../native/README.md#winui)
on macOS. Set MAIN and CANDIDATE to reviewed full revisions before building.
The same executable contains both paths. Only use it when every reference
input is identical to fetched main. Check the compiler inputs and provenance
separately. The collector and harness themselves belong to the experiment.

```sh
set -e
test "$(git rev-parse origin/main)" = "$MAIN"
test "$(git rev-parse HEAD)" = "$CANDIDATE"
test "$(git -C ../eidos rev-parse HEAD)" = 51130b8ad168589a6e1099be2fe72863c9c02ab7
test -z "$(git -C ../eidos status --porcelain)"
git diff --exit-code "$MAIN" -- platforms/windows/WinUI assets/icons
git diff --exit-code "$CANDIDATE" -- tools/eidos-find-probe/src tools/eidos-find-probe/Cargo.*
export CARGO_TARGET_DIR="$PWD/.local/find-target"
cargo build --offline --locked --lib --features apple-templates \
  --target aarch64-pc-windows-msvc --manifest-path tools/eidos-find-probe/Cargo.toml
```

Use the linked WinUI Python example. Prepend the absolute path of
`platforms/windows/WinUI` to `includes`, compile this directory's
`Capture.cpp` as the client and name the result `FindCapture.exe`. Use
the #16 backend, headers and scripts together. Stage the matching app-local
runtime with [font and license](../../presentation/README.md). Verify
independent files and executable digest on the guest. Record that digest
as BUILD and retain the source and runtime hashes separately.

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
Declare both required sets **before** collecting pixels.

```sh
for setup in fresh mounted; do
  python3 -B "$PACK" plan environment.bin "$setup.json" --setup "$setup"
done
```

Each row below needs two separate invocations per side. Save stdout in
a different file for each invocation. Keep the two setups separate.

| Setup | Reference | Candidate | When the palette changes |
| --- | --- | --- | --- |
| fresh | `--fresh-main` | `--fresh-candidate` | Create the controls for each theme, then apply colors before mounting. |
| mounted | `--main` | `--candidate` | Mount first, then apply light and dark colors to the same controls. |

[AvenView](../../../../platforms/windows/WinUI/AvenView.h#L173-L178)
constructs Find before [theme application](../../../../platforms/windows/WinUI/AvenView.h#L1107-L1120).
Fresh models first presentation after that setup. Mounted isolates recoloring
while attached. Neither reproduces popup opening or a live OS theme switch.

For each setup, set prefix to `fresh` or `mounted` and use the following file names.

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

Each run samples light then dark, with short, long and empty counts at 360,
240, 249 and 250 DIP. The query is alpha until cleared. The checkpoint allows
10 ms for dispatch before count refresh, then waits for two compositor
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
