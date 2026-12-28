# macOS interaction benchmarks

Use this opt-in component benchmark to investigate delays. It runs outside the browser. It adds no instrumentation to the app and changes no input, animation, accessibility or ranking rules.

## What we measure

Use a disposable single Space with 12 or 500 ordinary tabs, two target titles beginning with Cobalt and Juniper, and numbered documents for the rest. All URLs use example.test. No engine, network suggestions, user history or personal pasteboard participate. Keep one process per scenario. Iteration 0 is the first interaction after setup (cold). Iterations 1–20 alternate the targets (warm). Cold excludes launch, window setup and page loads.

| Action | Native work, no window | Hidden guest, real AppKit window |
| --- | --- | --- |
| Switch | Start at [selectTab](../platforms/macos/Sources/AvenKit/AvenStore.swift) and time through return, including workspace persistence. Check selected ID and both page visibility flags. | Mount [PageHost](../platforms/macos/Sources/AvenUI/PageHost.swift) with two preloaded solid-color test pages. Observe the destination surface. |
| Query | Time the [session](../core/Sources/AvenCore/CommandBarSession.swift) update, local history lookup, ranking and selected tab check together. | Replace text in the focused [command bar](../platforms/macos/Sources/AvenUI/CommandBar.swift). Observe the leading result, excluding the editor. Check the final Return destination. |

Start the clock at synthetic input dispatch. On the guest, ScreenCaptureKit samples a 256 × 32 region of the benchmark's own 960 × 700 window. The region starts at (200, 248) in window coordinates. Check its placement again if layout changes. The first changed capture marks visible response. The last change followed by at least three unchanged samples spanning at least 100 ms from that change marks settling. Exclude the confirmation wait. Require distinct, repeatable final pixels per target. Keep pixels in memory only.

These are sampled observations. Capture overhead and guest scheduling affect both endpoints. Changes between samples can be missed. A stable patch says nothing about other regions or background tasks. Do not infer physical display latency, a full Chromium paint, real keyboard latency, network performance or screen reader response. Keep [handoff behavior tests](../platforms/macos/Tests/AvenKitTests/TabSwitchPerformanceTests.swift) and [input tests](../platforms/macos/Tests/AvenUITests/CommandBarInputTests.swift) separate.

## Reproduce

Use a clean Apple Silicon task worktree with Xcode 26.6, macOS 14.4 or later, and only the pinned Custos sibling. Check [build isolation and cleanup](PLATFORM_DEVELOPMENT.md#build-cleanup) first. Use a fresh, private sibling candidate directory. Build only on the host.

```sh
set -e
test "$(git -C ../custos rev-parse HEAD)" = "$(python3.14 tools/folio_build.py --custos | cut -d= -f2)"
(cd ../custos && cargo build --locked --release)
mkdir -m 700 ../candidate
swift build -c release --product AvenUI -Xswiftc -enable-testing -j 6
bin=.build/arm64-apple-macosx/release
# SwiftPM derives the package identity from the checkout directory.
package=$(python3 - <<'PY'
import json
from pathlib import Path
commands = json.loads(Path(".build/release/description.json").read_text())["swiftCommands"]
args = next(c["otherArguments"] for c in commands.values() if c["moduleName"] == "AvenCore")
print(args[args.index("-package-name") + 1])
PY
)
swiftc -O -parse-as-library -target arm64-apple-macos14.4 -package-name "$package" \
    -I "$bin/Modules" \
    -I "$bin/AvenBridge.build" \
    -I core/Sources/AvenPairingInput \
    -I core/Sources/AvenMediaScan \
    -I platforms/macos/Sources/CSQLite \
    -I ../custos/include \
    -L "$bin" -lAvenUI -Xlinker -rpath -Xlinker @executable_path \
    tools/interaction/*.swift platforms/macos/Tests/AvenUITests/QuickViewTestPage.swift -o ../candidate/InteractionBench
cp "$bin/libAvenUI.dylib" ../candidate/
cp -R "$bin/Aven_AvenKit.bundle" ../candidate/
shasum -a 256 ../candidate/InteractionBench ../candidate/libAvenUI.dylib
```

In a separate terminal start the stopped, signed-in [Tart guest](CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop) with a read-only share. Reserve its desktop for this run.

```sh
tart run aven-test --no-graphics --dir "aven-bench:$(cd ../candidate && pwd -P):ro"
```

Check guest disk space and desktop ownership. Copy the three candidate entries from `/Volumes/My Shared Files/aven-bench` to an empty, private guest directory. Verify both hashes before execution. Restart the share if a stale binary is cached. Never run the focused scenario on the host.

From each local candidate directory, run the following in a fresh shell. Set `lane=native` on the host or `lane=guest` inside the guest. Run them sequentially with Instruments detached. Keep only complete successful batches. Investigate any focus, unstable image or selection failure before repeating.

```sh
set -eC
case "$lane" in native|guest) ;; *) exit 1 ;; esac
(
for round in 1 2 3 4 5; do
    for action in switch query; do
        for count in 12 500; do
            ./InteractionBench "$lane" "$action" "$count" || exit 1
        done
    done
done
) > "../$lane.csv"
```

Copy only the numeric guest report back to the host. From the worktree root run `cat ../native.csv ../guest.csv | python3 tools/interaction/report.py`. Each headerless row gives environment, action, tab count, iteration, work or dispatch duration, first change and last change in nanoseconds. The last two fields are empty on the host. The [report](../tools/interaction/report.py) excludes guest dispatch duration from comparisons.

## Check the intervals with Instruments

From the worktree root, launch only the native fixture under the Logging template. Keep traces local and separate from the uninstrumented sample.

```sh
set -e
for action in switch query; do
    xcrun xctrace record --template Logging --time-limit 15s \
        --output "../$action.trace" --target-stdout "../$action.csv" \
        --launch -- "$PWD/../candidate/InteractionBench" native "$action" 500
done
for action in switch query; do
    xcrun xctrace export --input "../$action.trace" \
        --xpath '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost-interval"]' \
        --output "../$action.xml"
done
```

Filter intervals by subsystem `dev.aven.benchmark`, resolving XML references. Require Switch and Query iterations 0–20 in their respective recordings. The [runner](../tools/interaction/InteractionBench.swift) emits fixed names, counts and indices. In a guest equipped with Instruments, use FirstChange and the last Change event inside each interval. Guest interval duration includes the stability wait. Only the guest [window sampler](../tools/interaction/GuestWindow.swift) measures visible updates.

After verification retire the owned guest and host candidates, builds and traces under the [cleanup procedure](PLATFORM_DEVELOPMENT.md#build-cleanup). Preserve the user's browser and recovery build.

## Baseline on 28 December 2026

Aven `d2c96bf8` with the QUI-394 harness, pinned Custos `b0ffc57d`, optimized arm64, M5 Max on macOS 26.5 and a hidden VirtualMac2,1 guest on 26.6.2. Each cell shows **median / investigation threshold** in milliseconds. Five fresh processes per environment, action and size yielded five cold and 100 warm interactions each.

| Action | Tabs | Phase | Native work | Guest first change | Guest settled |
| --- | ---: | --- | ---: | ---: | ---: |
| Switch | 12 | Cold | 1.170 / 1.582 | 10.925 / 36.817 | 10.925 / 36.817 |
| Switch | 12 | Warm | 0.461 / 0.603 | 10.221 / 18.502 | 10.221 / 18.502 |
| Switch | 500 | Cold | 4.856 / 7.584 | 12.586 / 30.890 | 12.586 / 30.890 |
| Switch | 500 | Warm | 3.476 / 4.505 | 12.433 / 29.210 | 12.433 / 29.210 |
| Query | 12 | Cold | 2.953 / 6.397 | 22.196 / 48.297 | 28.292 / 70.682 |
| Query | 12 | Warm | 0.155 / 0.275 | 14.630 / 38.368 | 16.025 / 48.716 |
| Query | 500 | Cold | 8.867 / 22.969 | 20.811 / 90.785 | 31.068 / 90.785 |
| Query | 500 | Warm | 2.405 / 4.330 | 15.175 / 30.365 | 26.775 / 47.476 |

Take one median per process and phase, then the median across processes. Add the larger of the maximum absolute deviation from that center and three scaled median absolute deviations (scale 1.4826). This provisional threshold covers observed variation. If a matching five-process median exceeds it, repeat against the same base on the same machine before investigating. Guest variance is large. Keep these advisory and out of CI pass criteria.

Separate Instruments runs on the 500-tab host fixture verified all 21 intervals per action. Warm medians were 2.682 ms for Switch and 1.877 ms for Query. Xcode was absent from the guest. Guest measurements use the monotonic clock and ScreenCaptureKit.

For other clients, reproduce the same target placement, document counts, offline inputs, loaded page count and iteration sequence. Time the native selection command and replacement of the focused query, verify the intended target, then observe the corresponding surface or top result until stable. Preserve keyboard and accessibility behavior. Record platform, device, rendering and sampling method, refresh rate when known, and whether virtualized. Establish independent baselines. Only macOS was measured here.

Sources reviewed on 28 December 2026 include QUI-394, the linked Aven sources and tests, and the public Xcode 26.6 SDK interfaces for OSSignposter, SCShareableContent and SCScreenshotManager. The standalone fixture reuses the [Quick View test page](../platforms/macos/Tests/AvenUITests/QuickViewTestPage.swift).
