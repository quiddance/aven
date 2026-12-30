# Mac Find panel snapshots · QUI-548

[FindCapture.swift](FindCapture.swift) builds two standalone test executables.
The reference mounts main's [PageFindBar](../../../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
with the [geometry fixture](../../geometry/README.md), a disposable store,
no engine and a uniquely named pasteboard. The candidate calls
`aven_find_presented_create` in one combined Rust archive. It mounts the
AppKit root in the same ordinary-page SwiftUI chrome and checks root bounds,
template images, labels, enabled states and the decorative magnifier.
Neither executable starts Aven or changes a shipping dependency.

## Host build

Use an Apple silicon Mac with Xcode. Fetch and verify main independently.
Record the intended candidate revision and build inputs before linking.
Use clean, pinned Eidos #16 `51130b8ad168589a6e1099be2fe72863c9c02ab7`
beside the Aven worktree for **all** steps here, including those adapted
from earlier probes. Keep the existing production pin.

1. Follow the [reference build](../../geometry/README.md#build-on-apple-silicon)
   through the Custos and AvenUI builds under the shared build lock.
   Check out Custos `b0ffc57d7b1a659e912b1fc13515b89aa83adf62`.
   Retain the debug SwiftPM modules, objects and bundle together with
   the release Custos archive. Verify those inputs came from the specified
   main sources. The linker checks tracked source equality, but cannot
   establish the origin of previously built objects.
2. Build just the AppKit module and static library using the
   [native host commands](../../native/README.md#appkit) with the #16
   header, a dedicated `.local/templates-native` output and macOS 14 target.
3. From the candidate root build the [combined archive](../../combined/README.md)
   with the Mac template feature under the same build policy. Check the
   Swift module, header and both archive hashes against the producer's
   receipt. Supply the reviewed archive digests as `HOST_SHA` and `RUST_SHA`.

```sh
export CARGO_TARGET_DIR="$PWD/.local/templates-target"
cargo build --offline --locked --target aarch64-apple-darwin \
  --manifest-path tools/eidos-find-probe/combined/Cargo.toml \
  --lib --features aven-find-probe/apple-templates
python3 -B tools/eidos-find-probe/visual/macos/build.py \
  --main "$MAIN" --reference .local/reference --host .local/templates-native \
  --archive "$CARGO_TARGET_DIR/aarch64-apple-darwin/debug/libaven_combined_probe.a" \
  --host-sha256 "$HOST_SHA" --archive-sha256 "$RUST_SHA"
```

[build.py](build.py) takes the shared and worktree locks for linking.
It requires empty executable slots in `.local/visual-mac`. It stamps
`FindReference` with verified main and `FindMounted` with candidate HEAD.
Keep the signed executable hashes, harness source hashes and resource
digests with the private run receipt. Verify signatures and hashes again
after staging. A linker warning for the Custos SQLite object built for
macOS 26.5 limits qualification to a compatible guest.

## Guest capture

Run only in the [hidden Mac guest](../../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop)
with an unlocked, disposable synthetic session and isolated home, preferences
and temporary storage. Stage both executables with the reference's
`Aven_AvenKit.bundle`, [AvenIcons.ttf](../../../../assets/icons/AvenIcons.ttf)
and [license](../../../../assets/icons/LICENSE). Keep the evidence directory
private and outside any checkout. Never run these commands on the host.

```sh
set -e
./FindReference --guest-required "$EVIDENCE/required.json"
# Review and pin the plan and environment before capturing.
./FindReference --guest-capture "$EVIDENCE/main" main-1
./FindMounted --guest-capture "$EVIDENCE/candidate" mounted-1
./FindMounted --guest-capture "$EVIDENCE/candidate-repeat" mounted-2
./FindReference --guest-capture "$EVIDENCE/main-repeat" main-2
```

Use fresh run IDs and destinations. Retain console logs outside the frame
directories. Require exit 0 and 20 frames from each capture. A failure leaves
partial output for diagnosis and no complete manifest. Review and pin each
first manifest independently. Back on the host, use the [snapshot checker](../../../../plans/eidos/desktop-snapshots.md)
with the same independently reviewed main pin for all three comparisons.

```sh
cd "$EVIDENCE"
for run in main-repeat candidate candidate-repeat; do
  python3 "$TOOL" compare required.json main "$run" \
    --main-revision "$MAIN" --baseline-sha256 "$PIN" > "$run-report.json"
done
```

Set `TOOL` to the absolute path to `tools/desktop_snapshots.py`. Inspect
each exit status, revision and build identity separately. Require distinct
run IDs, the same build per repeat and identical ordered manifest frames
including hashes within each pair of repeats. Compare the complete frame
lists even if the same IDs differ from main twice. Never substitute a
candidate repeat for a main baseline. Differences, missing evidence
and metadata mismatches block a visual pass.

## What each frame establishes

[Frames.swift](Frames.swift) declares a separate expectation list before
capture. Five synthetic states cover empty, matching, no match, unfocused
and fully selected text at 360 and 276 points in light and dark appearances.
The input is direct mounting and selection setup. No shortcut or browser
journey is implied. Each run samples the effective appearance, OS version,
locale, system contrast and reduced motion preferences, backing scale, first
responder and UTF-16 selection. Each panel is 40 points tall in a 100-point
content view 24 points wider than the panel. The crop includes rounded corners
and outline. Shadow outside the panel is excluded.

The controlled static checkpoint `selection-plus-120ms` waits three main
queue turns, lays out the panel and waits 120 ms after selection setup.
The measured elapsed time immediately before each native cache display is
logged separately. Scheduling jitter is possible. This does not measure
transition timing. Both sides read the panel alone as packed top-left,
straight-alpha sRGB RGBA8 and hash the raw bytes and executable. Compare
unmodified bytes, including any caret. Keep motion, web focus, the full
browser journey, Windows and E2E evidence separate.

Provenance on 31 December 2026 includes Aven main `a3cfd503`, candidate
`022034f4`, the earlier [Mac template comparison](../../geometry/README.md#mac-template-comparison)
and the Eidos #16 public AppKit host. The mounted wrapper follows
[FolioEidosSurface](../../../../platforms/macos/Sources/AvenUI/FolioEidosSurface.swift).

## Hidden guest evidence · 31 December 2026

On macOS 26.6.2 at 100% scale with locale `en-US`, normal contrast and
normal motion, the guest ran reference, candidate, candidate repeat and
reference repeat in that order. The reference manifest SHA-256 was
`cd69588ab6534c22b47e5593c1c03308cbff5ac567cc40ab3eb9d5624b954ea1`.
The strict reference repeat comparison exited 0. Both candidate runs
produced identical frame metadata and hashes.

Both comparisons against main exited 1. Each differed at 10,678 of
254,400 pixels across all 20 panels, with a maximum channel delta of 2
on the 8-bit scale. No threshold was applied and no baseline was promoted.
The reference linker warned that the Custos SQLite object targeted
macOS 26.5 above the declared 14.0 minimum. The guest run establishes
compatibility only for the tested system.
