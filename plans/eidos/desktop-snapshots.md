# Desktop snapshot checks · QUI-548

Run the [offline checker](../../tools/desktop_snapshots.py) separately for macOS
and Windows with Python 3.10+. Require both results. Use isolated synthetic
captures only. Keep raw frames and reports in private evidence storage outside
the checkout. Never use the personal browser. Follow the [capture and trace
rules](trace-comparison.md) for surface extent, rendering and independent
interaction evidence. This tool neither launches an app nor changes E2E tests.

## Prepare the inputs

Define each platform's ordered `required.json` before capture. This one-state
example illustrates the schema. Include every required state and intermediate
frame, with a unique case-insensitive ID for each sample.

```json
{
  "platform": "macos",
  "frames": [
    {
      "id": "open", "journey": "find", "input": "cmd+f", "state": "empty",
      "os": "26.1", "theme": "light", "contrast": "normal", "motion": "normal",
      "scale_percent": 200, "locale": "en-US", "width": 720, "height": 96,
      "format": "rgba", "renderer": "native", "capture_api": "bitmap",
      "color_space": "srgb", "alpha": "premultiplied", "focus": "field",
      "selection": "none", "clock": "0ms"
    }
  ]
}
```

For each run supply a separate directory containing exactly `manifest.json`
and one `<id>.raw` per frame. Use packed top-left 8-bit `rgba` or `bgra` in
device pixels. The manifest records observed values for every field above,
plus these fields.

- At the top level add `run` (distinct capture ID), `build` (artifact ID) and
  `revision` (40 lowercase Git hex digits). Same-build repeats test stability.
- Add `sha256` to each frame with 64 lowercase hex digits over its raw bytes.
- Use [trace identifiers](trace-comparison.md#format-and-boundaries) for text.
  Record the controlled sample clock relative to the trigger. Record observed
  absence as `none`. Never infer missing data. For triage only, `--diagnostic`
  permits `unknown` in identifiers, motion and contrast on all matching inputs.

## Compare and pin

In each platform's evidence directory set `tool` to the absolute script path.
Verify the initial reference build against fetched main and record the full
revision and SHA-256 of the exact manifest bytes independently. Supply those
reviewed values as `MAIN` and `PIN`. Never compute the expected pin from the
current test input at comparison time.

```sh
python3 "$tool" compare required.json main candidate \
  --main-revision "$MAIN" --baseline-sha256 "$PIN" > comparison.json
```

Comparison is read-only by default. Exit 0 requires byte equality. Exit 1 reports all
changed IDs. Exit 2 blocks invalid evidence, including extra files, missing
states, metadata drift, stale hashes, uniform or transparent frames. A valid
diagnostic report exits 3 even on equality. Inspect the JSON for manifest
digests, run identities, frame hashes, pixel counts, maximum channel deltas
and bounding boxes with exclusive right and bottom edges.

## Compare two runs per implementation

For a strict read-only comparison, independently verify the candidate
revision as `CANDIDATE` and use four distinct run IDs. The two runs of
each implementation must match in build and revision. A shared test
executable may exercise separate factories. Verify which factory ran
outside the tool. Matching labels alone cannot establish provenance.

```sh
python3 "$tool" paired required.json main candidate \
  --main-repeat main-repeat --candidate-repeat candidate-repeat \
  --main-revision "$MAIN" --candidate-revision "$CANDIDATE" --baseline-sha256 "$PIN"
```

Top-level `frames` and `changed` compare main with candidate.
`repeat_cross` compares their repeats. `main_repeat` and `candidate_repeat`
each compare the first run with its own repeat and include the repeat
manifest digest and identity. Inspect these two sections for instability
before attributing any cross-implementation difference. A frame can appear
in all four comparisons. Each comparison uses exact bytes and the same
ordered requirements. Exit 0 requires all four comparisons to match.
Exit 1 reports every difference, including repeat-only changes. Exit 2
rejects invalid evidence, stable baselines, diagnostic mode and proposal
options.

## Run all migration groups together

Use the [offline suite](../../tools/desktop_snapshot_suite.py) locally or in
a private CI job after capture. Review the full inventory before testing.
Include at least one group per platform and a separate group for every
required setup. Give each group a unique trace identifier (case insensitive)
and each capture a distinct run ID across the entire suite.

Save a private plan like this one. Replace the placeholders with independently
verified values. Paths can be absolute or relative to the plan file.

```json
{
  "groups": [
    {
      "name": "mac-find", "platform": "macos",
      "required": "mac/required.json", "required_sha256": "<mac requirements digest>",
      "baseline": "mac/main", "baseline_sha256": "<mac main manifest digest>",
      "main_repeat": "mac/main-repeat", "candidate": "mac/candidate",
      "candidate_repeat": "mac/candidate-repeat", "candidate_revision": "<mac candidate SHA>"
    },
    {
      "name": "win-find", "platform": "windows",
      "required": "win/required.json", "required_sha256": "<win requirements digest>",
      "baseline": "win/main", "baseline_sha256": "<win main manifest digest>",
      "main_repeat": "win/main-repeat", "candidate": "win/candidate",
      "candidate_repeat": "win/candidate-repeat", "candidate_revision": "<win candidate SHA>"
    }
  ]
}
```

Pin the exact bytes of each requirements file and baseline manifest, then
the reviewed plan itself. Store the plan digest independently as `PLAN_PIN`.
Use lowercase SHA-256 hex for file digests. Supply the verified current main
SHA separately on every run. Each candidate SHA must differ from main.
Collectors can test different candidate revisions. Run from the repo root
with `PRIVATE` pointing to a restricted directory outside the captures.

```sh
python3 -B tools/desktop_snapshot_suite.py "$PRIVATE/plan.json" \
  --main-revision "$MAIN" --plan-sha256 "$PLAN_PIN" > "$PRIVATE/suite.json"
```

Preserve the exit code. Exit 0 requires all groups to pass. Exit 1 means at
least one difference. Exit 2 takes precedence for invalid plans or evidence.
Once the plan loads, the suite checks every group in order, even after errors.
Read `errors` and each group's `status`, then its `error` or full paired
`report`. Each valid group's `summary` counts changed frames and pixels for
`cross`, `repeat_cross`, `main_repeat` and `candidate_repeat`. Keep stdout
private. The suite neither uploads artifacts nor updates any pins. A plan
pin detects edits after review. Reviewers still need to check the initial
inventory and verify that the declared builds and factories ran.

The suite follows the migration requirements and the paired checker at
Aven `fb8e375e` (31 December 2026). Run its synthetic checks with
`python3 -B -m unittest tools.tests.test_desktop_snapshot_suite`.

For a private offline comparison of all groups, add
[`--html NEW_FILE`](snapshot-report.md). The JSON output and comparison
threshold remain the same. The report retains the exact masks, and the
paired evidence command below preserves the raw channel deltas.

## Link interaction traces to a group

To check a real input sequence, add a `journey` object inside each applicable
group before pinning the plan. Keep a separate group for each platform,
theme, locale, scale, OS, contrast and motion setting. Use the
[trace format](trace-comparison.md) for all five files. For example,

```json
{
  "required": "mac/actions/required.json",
  "required_sha256": "<digest of the reviewed journey>",
  "baseline": "mac/actions/main.json",
  "baseline_sha256": "<digest of the verified main trace>",
  "candidate": "mac/actions/candidate.json",
  "main_repeat": "mac/actions/main-repeat.json",
  "candidate_repeat": "mac/actions/candidate-repeat.json"
}
```

Pin the journey and main trace independently of the snapshot requirements
and main manifest. Store traces outside the image directories. Each trace
must use the run and build IDs of its own capture. Use role `reference` for
both main runs and `candidate` for both candidate runs. The two sides need
distinct builds. Repeats must use the same build as the original run.

Record the trace and frame together. Use one elapsed clock from the start
of the journey. For a sample 16 ms after that origin, record integer
`time_ms` of 16 and frame `clock` of `journey-16ms`. Every checkpoint must
match its frame in order, context, ID, input, state, focus and time.
Invalid links return 2. Valid traces with different accessibility,
bounds, effects or hit targets return 1 even if every pixel matches.
The JSON includes the file digests and first difference in each comparison.

Omit `journey` for a group that captures only static states. The existing
Find panels use operation-relative clocks. They cannot establish motion
or input parity. Never infer a trace from the expected frames.

The 31 December 2026 link checks use Aven `1892707e` snapshot and trace
schemas. Run `python3 -B -m unittest tools.tests.test_desktop_snapshot_journey`
for synthetic controls covering both platforms.

## Retain private review evidence

Append `--evidence review-001` to either comparison command. Use a new
directory in an existing private local or CI artifact area. Use canonical
paths without symlinks, hard-linked inputs or parent traversal. Keep inputs
immutable during the check. Existing destinations and output inside any
capture are refused. The tool requests owner-only permissions (0700 for the
directory and 0600 for files). Restrict access to the parent and any CI
artifacts independently. Never publish these files to public job logs.

The JSON on stdout also appears in `report.json`, written last. It lists
`ordered_frames` with IDs, dimensions, channel order and capture traits.
For every frame in each comparison, `evidence.before` and `evidence.after`
point to exact raw copies checked against `reference_sha256` and
`candidate_sha256`. Comparisons reuse one copy per frame per run.
`evidence.delta` stores the absolute difference of every byte in the same
order, including alpha, with its own `delta_sha256`. Inspect channels as
data. An unchanged alpha yields zero in the delta even if colors differ.
Equal frames have an all-zero delta.

Preserve comparison exit codes in CI even when collecting artifacts on
failure. Exit 2 or a missing or incomplete report blocks review. Use a
new destination after an interrupted write. Evidence never approves or
replaces a baseline.

## Initialize the baseline

Only `initialize` can start a snapshot chain from main. First compare `main` with a fresh `main-repeat` from the same
verified build. Require identical results and inspect the images. Use the
repeat manifest digest from that report as `REPEAT_PIN`. Use a synthetic
reviewer ID and record the human decision on the issue.

```sh
python3 "$tool" initialize required.json main main-repeat \
  --main-revision "$MAIN" --baseline-sha256 "$PIN" \
  --candidate-sha256 "$REPEAT_PIN" --reviewer "$REVIEWER" --issue QUI-548 \
  --output stable-v1
```

Record the returned `proposed_sha256` as `STABLE_PIN` only after approval.
For the first stable snapshot set `STABLE` to the verified main revision.

```sh
python3 "$tool" compare required.json stable-v1 candidate \
  --stable-revision "$STABLE" --baseline-sha256 "$STABLE_PIN"
```

## Intentional UI changes only

Use `propose` only with an approved stable predecessor. Verify its revision
and manifest digest against the independent approval record. The checker
rejects raw main captures and `--main-revision` for this command. It checks
the supplied pins and review metadata but cannot verify human approval.
Review the differences and the reason for the design change first. Pin
`CANDIDATE_PIN` to the reviewed candidate manifest digest. Capture the same
build again under a fresh run ID. Supply one `--changed` per approved ID.
The complete difference set must match exactly.

```sh
python3 "$tool" propose required.json stable-v1 candidate \
  --stable-revision "$STABLE" --baseline-sha256 "$STABLE_PIN" \
  --candidate-sha256 "$CANDIDATE_PIN" --repeat candidate-repeat \
  --changed open --reviewer "$REVIEWER" --issue "$CHANGE_ISSUE" --output stable-v2
```

Both write commands require a new directory. The new manifest records review
details, the predecessor digest and the source and repeat digests. No command
advances the approved pin. The snapshot's `run` and review's `repeat_run`
identify both contributors. Use fresh runs for every subsequent comparison
and update. Run, build and reviewer IDs cannot be `unknown`. Review the proposal
separately before adopting its revision and digest. Keep the previous approved baseline for rollback.
Changes to required coverage or environment need a separately reviewed new
reference. Never regenerate expectations from a failing candidate.

## Verification and limits

On 31 December 2026 the migration requirements and Aven `f0178fe5` supplied the
basis for this workflow, including the [pixel](../../tools/compare_desktop_pixels.py)
and [trace](../../tools/compare_desktop_traces.py) validators.
Run `python3 -B -m unittest tools.tests.test_desktop_snapshots` from the root.
The [tests](../../tools/tests/test_desktop_snapshots.py) use invented frames.
The checker trusts the recorded identities and reviewer. Verify build origin,
capture independence, visible content, full journey coverage and approval
separately. Stable snapshots do not replace migration comparisons against
current main or the unchanged E2E suites.

The [tooling job](../../.github/workflows/ci.yml) discovers the checker
tests. It does not launch capture hosts. A native job must produce the
full metadata and frames and run the comparison on both clients before
a visual pass can be claimed.

On 31 December 2026 the first offline replay used the [Find captures](../../tools/eidos-find-probe/geometry/README.md)
against main `a3cfd503` with Mac candidate `2ea3c8b0` and Windows
candidate `684e288a`. The original captures lack some metadata, including
motion and contrast. Strict comparison rejected both sets. Diagnostic
comparison reproduced every earlier digest, bounding box and count. All
20 Mac pairs differed at 10,678 total pixels. One Windows pair out of 12
differed at one pixel. No stable snapshot was created from these runs.

## First strict repeat comparison

On 31 December 2026 the paired command checked synthetic Find panels
from main `a3cfd503` and candidate `022034f4` with Eidos #16. Each pair
below gives changed frames and changed pixels, with no exclusions.

| Setup | Main vs candidate | Repeat vs repeat | Main stability | Candidate stability |
| --- | --- | --- | --- | --- |
| [Mac mounted](../../tools/eidos-find-probe/visual/macos/README.md), 20 panels | 20 / 10,678 | 20 / 10,678 | 0 / 0 | 0 / 0 |
| Windows fresh, 24 panels | 2 / 2 | 3 / 3 | 3 / 3 | 2 / 2 |
| Windows recolored after mounting, 24 panels | 15 / 2,367 | 16 / 2,368 | 0 / 0 | 1 / 1 |

All three comparisons exited 1. A repeat difference does not excuse a
cross-implementation difference. The Windows setups differ in whether the
palette is applied before or after attachment. Verify them separately in
a real popup. These runs cover static controls, without browser motion.
No snapshot was promoted.

## Find replay · 31 December 2026 · QUI-548

The [Mac](../../tools/eidos-find-probe/visual/macos/README.md) and
[Windows](../../tools/eidos-find-probe/visual/windows/README.md) standalone
collectors compared synthetic panels with Aven main
`b7301222265b934d67a709e79e81441bc461de66`. The candidate sources were
`4282285499c799055669bfc8d14e5b28a0ce67e7` on Mac and
`61485b955c27bac1ba158c7753a8ebc4377abbfe` on Windows.
Both used the existing combined probe with the respective Eidos #20
and #21 host configurations. No running browser or personal data was used.

A private plan pinned by SHA-256
`7e790d0d9e94bdb7480168db38a04cd64cf5b4ef53303b6ff9a5ad3d693194f6`
covered 103 checkpoints and 412 frames in six groups. The suite exited 1.
Each result below gives changed frames / changed pixels, with no tolerance.

| Setup | Frames per run | First pair | Second pair | Main repeats | Candidate repeats |
| --- | ---: | ---: | ---: | ---: | ---: |
| Mac fresh | 20 | 20 / 10678 | 20 / 10678 | 0 / 0 | 0 / 0 |
| Mac retained | 20 | 20 / 22282 | 20 / 22282 | 0 / 0 | 0 / 0 |
| Windows initial | 8 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| Windows fresh | 24 | 2 / 2 | 0 / 0 | 2 / 2 | 0 / 0 |
| Windows mounted | 24 | 16 / 2368 | 15 / 2367 | 1 / 1 | 0 / 0 |
| Windows retained | 7 | 0 / 0 | 1 / 1 | 1 / 1 | 0 / 0 |

Mac fresh metadata and frame digests reproduced the previous four runs.
The retained long count has a different input representation. At en-US
the SwiftUI reference groups the digits of both integers. The candidate
fixture sends ungrouped digits. At 276 points the reference count extends
past the leading edge of the crop. Keep those four comparisons open.
Other retained frames differ by at most two channel levels. The Next
button checks passed twice. The reference SwiftUI accessibility check
could not see any buttons. The strict cold check failed twice. Only
light 276 long changed, by 23 pixels in the first two columns.

On Windows the retained query survived both palette switches without
another text change. The only repeat difference was on main after
restoring the query, at (199, 11). Attaching before applying the first
palette still shows the separate mounted discrepancy. A guest transport
error before the initial group produced no evidence. The runner verified
the stage was clear and captured the full group again.

These results cover standalone synthetic states. Browser integration,
input and motion checks remain open. No stable pin was created or changed.

## Grouped Find count replay · 31 December 2026 · QUI-548

Aven `426af005b607092a25cdab2042472e4d146854cc` used
[Eidos #22](https://github.com/quiddance/eidos/pull/22) at
`7fc24b92ad237326e1a0b33d902c48df57fe4ee2` against the same main
`b7301222265b934d67a709e79e81441bc461de66`. The Apple host inputs
were identical to #20 and the Windows backend inputs identical to #21.
Both combined archives enabled localized counts. The WinUI fixture still
provided strings. The AppKit fixture sent integers for nonempty queries.

The private six-group plan SHA-256 was
`3e108ed9dff9c3e8fab22b9cb9b44e882ae94daaf1034c411422fe5df272439c`.
The suite exited 1. The Mac fresh results reproduced the prior 10,678
changed pixels per pair. Mac retained had 18,443 per pair. The Mac
reference frames were identical to the prior run. Only the four long
counts changed on the candidate. The visible count and cell accessibility
label checks passed. Next passed twice. At 360 points the largest channel
difference on long counts was two. At 276 points the candidate clipped
Close while main kept the trailing actions visible. The SwiftUI reference
accessibility and cold-versus-retained failures above remain open.

Windows initial, fresh and retained passed both comparisons and repeats.
Mounted differed on 15 frames / 2,367 pixels then 14 frames / 2,366 pixels.
Main alone varied by one pixel. After a transport interruption the runner
verified no residual process or staging directory and collected the missing
fresh reference repeat. All six candidate groups repeated exactly.
These runs establish neither stable baselines nor a shipping dependency
change. Keep previous failures on record, including reference instability.

### Mac trailing controls

At Aven `ae8f8342`, paired with the same main under Eidos #22,
both reference runs reproduced the grouped-count captures. On the
candidate only the light and dark 276-point long-count frames changed.
The retained comparison found 10,569 changed pixels in each pair and
no repeat differences. All fresh frames matched their previous runs.
The dedicated checks for Close and Next passed twice. At 276 points
the candidate now keeps Close visible but the leading edge of the
rounded background still starts inside the crop. Keep the same window
and crop when testing measured overflow.

### Mac measured overflow and offline review

On 31 December 2026 the six-group replay used main
`b7301222265b934d67a709e79e81441bc461de66`, Mac `b021abe4` with
[Eidos #23](https://github.com/quiddance/eidos/pull/23) and Windows
`426af005` with [Eidos #22](https://github.com/quiddance/eidos/pull/22).
The private plan had SHA-256
`7a500476ecd6a7046f75e3a9ed15085ca056fa4a8e9e2d644d846b7a360b32cd`.
The 276-point Mac long-count panel required 54 extra points on the left
in both appearances. After layout at 330 points no overflow remained.
Clearing restored 276 points. Close and Next passed twice. Only the two
narrow long counts changed relative to `ae8f8342`. No pixels were excluded.

Mac retained differed by 10,317 pixels per pair and fresh by 10,678.
All 40 frames differed by at most two channel levels. Both Mac repeats
were stable. Windows reused the grouped replay above, including its
mounted discrepancy. The suite exited 1 both with and without HTML.
An independent check decoded all 412 embedded preview images and 412
difference masks against the original frame bytes and verified the six
sets of manifest digests and run identities. Interactive browser review
remains open. No baseline was updated.

### Windows controls and Mac reference accessibility

The 31 December 2026 replay paired Windows `6e3540a4` with the same
main and Eidos #22. It reused the Mac `b021abe4` captures above.
Plan SHA-256 was
`b3b2ab9bc865bbf1f34a3b7a8785c22eb007d0286c7201edf338dc50c288cced`.
Both Windows runs on both sides passed the editor and button checks
before and after each of the 63 states. The 39 initial, fresh and
retained states matched in all four comparisons. Mounted differed on
14 frames / 2,366 pixels then 15 frames / 2,367 pixels. The main repeat
varied by one pixel. The candidate repeated exactly. Two guest transfer
interruptions required checking for residual processes and temporary
files before collecting the missing runs. The suite exited 1.

In two separate hidden Mac reference diagnostics at the same main,
the initial light 360-point hosting group had zero children and zero
navigation entries. All 36 local hit tests across the horizontal
midline returned that one group. The fixture counted 19 native views
and one cell. Neither check established the SwiftUI button labels or
availability. Keep the original strict accessibility check open.

### Windows zero results and query bounds

On 31 December 2026 the [zero-result group](../../tools/eidos-find-probe/visual/windows/README.md#nonempty-query-with-zero-matches)
extended the preceding six groups to 111 checkpoints. Aven `426bc831`
used main `b7301222265b934d67a709e79e81441bc461de66`, Eidos #22 and
the same Windows ARM64 guest at 100% scale. The private plan SHA-256 was
`2acb6dfa0583153f0cd81aa955d0c2bd73d379a4d132e86093c383ecdfb402b5`.
All 444 PNG previews and 444 difference masks in the exported file
were checked against the raw captures. The report's interactive controls
remain unverified. This plan contains static groups only.

In a clean build the nonempty query retained its visible, untrimmed
`0 of 0` count and enabled controls. The two comparisons each differed
at (89, 11) in light and dark appearance at 250 DIP. The maximum
channel differences were 10 and 8 respectively. All other widths matched
and both sides repeated exactly. An earlier dark main frame varied at
(105, 11) at 240 DIP. The [host builder](../../tools/eidos-find-probe/visual/windows/build.py)
at `ac760e37` reproduced the same 250 DIP differences and the dark
240 DIP difference in both pairs. Both sides again repeated exactly.
Keep all results. No threshold or baseline changed.

| Run | Collector SHA-256 | Main manifest SHA-256 |
| --- | --- | --- |
| Clean | `2f02e64c1bae2fcdc63a6c4aef82b39fda9c1ff95b2e38f112c96632867ddb1c` | `e128393a05b06e30c4e6264867e79899a828370ea224a3bed0ce6822dbf6b066` |
| Host builder | `2e283f971e8956fe9834620c113df12be5d215164865931fde0cc0f4f87805d3` | `60291e5875378b5a8d76b7a67d0567f05e5cbe87383333f733f96302598682e0` |

#### Separate order diagnostic

Following consultation with Eidos, a local diagnostic based on
`ac760e37` used the same hidden fixture. It measured the public WinUI
visual tree before each bitmap and kept the ordinary assertions.
The diagnostic source SHA-256 was
`ea93903f4dc81157e60e00ea4edb0e55057c74f7597a908d37e3e90ce12ac6cd`
and the executable SHA-256 was
`6cce8ca3ee7d5bedf33e3f34b96202534e1282fe7c69a35e690cc66ea76dd442`.
For each theme it retained the same editor through 360, 240, 249, 250
and the reverse sequence. Compare whole BGRA frames at the same width.
Keep these streams separate from the standard eight-frame group.

Across all 64 samples the transformed editor bounds agreed, as did
main's Border and the candidate's fill and outline Borders. All three
Borders had radius 6 and thickness 1 on every side. The enclosing
candidate Grid occupied the same outer bounds. Coordinates below use
surface-relative DIPs in x, y, width, height order.

| Width | Editor | Outer frame |
| --- | --- | --- |
| 360 | 37, 10, 164, 28 | 36, 9, 166, 30 |
| 240 | 26, 10, 81, 28 | 25, 9, 83, 30 |
| 249 | 26, 10, 90, 28 | 25, 9, 92, 30 |
| 250 | 37, 10, 54, 28 | 36, 9, 56, 30 |

All 32 forward and reverse pairs within a process were identical. Across
implementations the first pair differed in 4 of 16 frames and the second
in 6 of 16. Each changed frame differed at one pixel on row 11. Main
varied between runs on the three narrow dark widths in both directions.
The candidate repeated exactly. Both sides had differences from their
own standard captures. Rasterization variability is plausible. The
experiment does not isolate a cause or establish visual parity.

### Opt-in system colors · QUI-547 and QUI-548

On 31 December 2026 the 127-checkpoint replay paired both clients with
main `b7301222265b934d67a709e79e81441bc461de66`. The plan SHA-256 was
`bfd1940b79f329a044bb83d52bcedc76640b309fbc656a1aa5c4e5073233e8aa`.
This plan covers synthetic static panels only. All 508 PNG previews
and 508 masks agreed with their source data. The suite exited 1.
No baseline was promoted.

Mac `ed215d0e` used Eidos #23 with the Windows palette feature off.
The source used to build those panels is unchanged in `a73e4c3a`.
All 160 raw images matched the corresponding Mac images at `b021abe4`.
The same 40 frames still differed from main by up to two channel levels.

Windows `ed215d0e` with Eidos #24 produced “Element not found” before
the first sample in both the ordinary empty and private-palette candidates.
Environment and private reference collection worked. The two failed runs
retired their guest copies. After consultation, [Eidos #25](https://github.com/quiddance/eidos/pull/25)
handled unavailable notifications separately during registration.
Palette reads remain mandatory. The tests do not identify the unavailable
listener. If registration fails, an update can wait for another refresh.

Windows `a73e4c3a` used Eidos `75139a99879b82c9dc2425cd019a1764b37e2025`
and the [opt-in feature](../../tools/eidos-find-probe/visual/windows/README.md#optional-windows-system-palette--qui-547).
The Mac host built the ARM64 collector with SHA-256
`eebc558afca494cbab089c7633493da9cd901645196764dd9ef00c5334ca697d`.
Both startup cases succeeded. All 24 runs passed the control checks and
retired the temporary files. Each cell below shows changed frames / pixels.

| Windows group | First pair | Repeat pair | Main stability | Candidate stability |
| --- | --- | --- | --- | --- |
| Initial, 8 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| Retained, 7 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 |
| Fresh, 24 | 3 / 3 | 1 / 1 | 2 / 2 | 0 / 0 |
| Mounted, 24 | 15 / 2,367 | 15 / 2,367 | 0 / 0 | 0 / 0 |
| Zero results, 8 | 2 / 2 | 2 / 2 | 0 / 0 | 0 / 0 |
| Private palette, 16 | 1 / 1 | 2 / 2 | 0 / 0 | 1 / 1 |

Across all four comparisons 65 of 87 Windows states matched exactly.
The private group uses a synthetic dark panel. It checks popup and
query brush values before and after rendering. It never creates a private
session. Its candidate repeat varied at (199, 11) with zero results at
360 DIP. All Windows candidate changes against the previous #22 capture
set were isolated pixels on row 11. The mounted setup still differs
from main in query text color. These ordinary-contrast runs and synthetic
Rust color checks leave real high-contrast drawing, system notifications,
assistive input, motion and browser journeys unverified.

### Shared Find component · Windows · 31 December 2026

QUI-548 compared Aven main `8c70288d5fbf1fefc63fb77cd334813762c9291e`
against draft `116b689f75375328ef42614f0b1a1e473319f7c8` with Eidos
`75139a99879b82c9dc2425cd019a1764b37e2025`. The host-built ARM64
collector had SHA-256 `df9ae85554f4c19d724114073114669ee4890be93d9571147a7b59136ad55b4b`.
The isolated guest used the same environment as the prior SDR run.
SDR was not independently remeasured. The private result receipt had
SHA-256 `c2b74011b38af1d01762c57dc39b701622a8a62fbd973072b7766b57e098c72e`.
Each cell below counts changed frames / pixels. Zero means no change.

| Group | Exact across four comparisons | First pair | Repeat pair | Main repeat | Draft repeat |
| --- | ---: | ---: | ---: | ---: | ---: |
| Initial | 8/8 | 0 | 0 | 0 | 0 |
| Retained | 6/7 | 1/1 | 0 | 1/1 | 0 |
| Private palette | 15/16 | 1/1 | 1/1 | 0 | 0 |
| Fresh | 22/24 | 2/2 | 1/1 | 0 | 1/1 |
| Mounted | 10/24 | 14/2368 | 14/2368 | 4/4 | 0 |

Only the initial group passed as a whole. The mounted query color
difference persists. Three transport failures were recorded. In the
eight zero-result cases a separate watchdog stopped the repeat of main.
Both available candidate runs differed from the first reference by one
pixel in each 250 DIP theme at (89, 11). Exclude that incomplete group
from the 61/79 result. Against prior candidate `a73e4c3a`, two pixels
changed over 174 candidate frames, both on row 11. Keep these failures
and partial runs. No baseline was promoted and no browser E2E was run.

Following consultation with Eidos, the next diagnostic reads the WinUI
editor's actual theme and foreground after bitmap capture. Record them
separately from the rendered pixels to distinguish palette delivery
from delayed native drawing. This synthetic switch cannot establish
live OS notification delivery.

#### Mounted brush diagnostic

A second run on 31 December 2026 kept the same main, Eidos, environment
and required plans. Aven `8cbc44510905425d36d25d96e715e9d22bdd7a17`
added [post-capture brush logging](../../tools/eidos-find-probe/visual/windows/Capture.cpp).
The new executable SHA-256 was
`146ea1a1db1b6aa02b38170376fb8d931170a475e7dffb6767fa603ad3dce810`.
One mounted main repeat transport failed without a stream. After verifying
the guest process and slot were absent, that transport was retried.
All eight streams passed control checks and their temporary copies retired.

All 16 light and dark observations of the short 360 DIP case reported
the requested editor theme. The opaque foreground was #1a202b in light
and #f5f7fa in dark. At (49, 24) both mounted main captures showed black
in light and #1a202b in dark. The draft and all fresh captures matched the
current brush. The mounted reference can therefore display older ink even
when its native brush reports the new value. The exact cause and behavior
of a visible browser during a real system change remain unknown.

- Fresh passed all four comparisons at 24/24. Summary SHA-256
  `ad36db9c53594fcdd50f50487978204d233952d8b9ed5f662e0fcbf5a0b45977`.
- Mounted matched 8/24. The first pair differed in 16 frames and 2,368
  pixels. The repeat differed in 14 frames and 2,369 pixels. Five main
  frames varied by one pixel each. Draft captures repeated exactly. Summary
  SHA-256 `ecdd585508167ec391262c47cd232c0d35a0b50eeb424253cbb52b87c96152ea`.

Keep the discrepancy open. No rendering change, masking or promotion.

### Shared Find component · Mac · 31 December 2026

QUI-548 used a separate clean checkout of main
`8c70288d5fbf1fefc63fb77cd334813762c9291e` to build reference modules
with Custos `b0ffc57d`. The [collector linker](../../tools/eidos-find-probe/visual/macos/build.py)
verified the source paths and object inventories. The mounted draft was
`116b689f75375328ef42614f0b1a1e473319f7c8` with Eidos #23
`71ee9d56a4edcd00efeef97f460e1d7d46510f74`. Both groups completed
in the isolated hidden guest. Both guest copies were retired and the
share was clean after shutdown.

| Group | Exact states | Changed pixels per cross comparison | Largest channel difference | Main repeat | Draft repeat |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fresh | 0/20 | 10,678 | 2 | Exact | Exact |
| Retained | 0/20 | 10,317 | 2 | Exact | Exact |

Both paired runs exited 1. The fresh and retained report SHA-256 values
were `241f6382afe2fff2f31d320b135ef42553f6f35b05c10a72726b922252414790`
and `c51b3b9317fd68109f7b3f67a4a1110ef577a1414f7ea6d7ee59429346f57a13`.
These are stable differences. Leave them open without a tolerance,
mask or promotion. Browser input and transitions require separate evidence.

Offline comparison of the 160 straight RGBA sRGB images against the
earlier `ed215d0e` and `b7301222` sets found all 80 candidate images
and all 80 reference images byte-identical to their respective predecessors.
Of 20,995 differing pixels in the two first pairs, 390 reached a channel
difference of two. Alpha was identical throughout. White in the reference
and #fefefe in the candidate accounted for 11,380 pixels, including
background gaps between controls. In dark mode the differences were left
of the action buttons. This narrows the area to investigate without
establishing a cause.

The [isolated layer comparison](../../tools/eidos-find-probe/visual/macos/README.md)
on 31 December 2026 used Aven `aa84dd61` and Eidos #23. Both runs matched
all four complete candidate panels from the previous check. At the light
Next–Close gap, the complete panel changed from #fefefe to #ffffff when
the children were hidden. Rendering the host layer on its own yielded
zero alpha at the same coordinates. The two drawing paths differ.
Keep the original failures and investigate compositing before changing
the component. No acceptance results come from these diagnostic states.

## Find refresh · 31 December 2026 · QUI-585

The isolated collectors compared Eidos #30 with main `f7c1719f` twice on
each guest. All four strict comparisons failed. Keep every failure and
leave the reviewed baselines unchanged.

| Guest | Fresh exact | Retained exact | Repeat behavior |
| --- | ---: | ---: | --- |
| [Mac](mac-find-refresh.md) | 0/20 | 0/20 | Both builds repeated exactly |
| [Windows](windows-find-refresh.md) | 23/24 | 8/24 | Native changed one pixel each in six states. Candidate repeated exactly |

For the Mac comparison with the previous grouped replay (main `8c70288d`,
candidate `116b689f`, Eidos #23), checked dimensions, frame metadata and
SHA-256 before comparing raw bytes by state and role. All 80 reference
frames matched the earlier reference. The first candidate run changed
572 fresh and 563 retained pixels from the previous candidate, by at most
one channel unit. The repeat reproduced those changes. The difference
against main grew from 20,995 to 22,008 pixels across the 40 states.
The maximum channel difference against main remained two. The cause
is open. The Windows report records the comparison with Eidos #25.
These checks cover synthetic panels. Browser interaction, transitions
and accessibility still require separate verification.

## Isolating the Find differences · 31 December 2026

The [Mac layer controls](mac-find-layers.md) reproduced both sides of
28 trailing strips, accounting for 8,624 of the 22,008 changed pixels
across the full comparison. All 76 controls repeated exactly across
four runs. Image grouping under shadow, the image cell and the count
renderer each affected particular regions. The [Windows timing controls](windows-find-ink.md)
found that a compositor commit before writing the query removed the
large ink differences. Three states still differed by one pixel each.
These experiments leave the original plans, all failed comparisons and
the reviewed baselines intact. Do not introduce a production wait or
promote a diagnostic result to a baseline.

## Combined SDK · QUI-597 and QUI-598

On 31 December 2026 both guests used Eidos #38 against main `f7c1719f`.
The [Mac opt-in](mac-find-count.md) improved 28 panels compared with
the #38 control and left 12 unchanged. Every one of the 40 panels
still differed from main. [Windows](windows-find-combined.md) matched
23/24 fresh and 8/24 mounted states across both runs. Both comparisons
used the original required plans. Keep the opt-in disabled by default
and retain every failure.

## Native search SDK · QUI-607

On 31 December 2026 the guests compared Eidos #39 with main `f7c1719f`
using the same Find plans. All six strict comparisons failed. No baseline
or threshold changed.

- [Mac](mac-find-search-sdk.md) matched 0/40 states with each renderer.
  All 320 raw images matched the corresponding #38 captures. The opt-in
  count renderer still reduces changed pixels from 20,995 to 17,895.
- [Windows](windows-find-search-sdk.md) matched 21/24 fresh and 9/24
  mounted states. All 96 candidate images matched the corresponding #38
  captures. The reference varied. Mounted query color remains unresolved.

### Mac Find template diagnostic · QUI-611

The [31 December comparison](mac-find-template.md) reproduced the #39 result
with plain #40 and the SwiftUI count option (17,895 differing pixels).
Within one diagnostic binary, separating decorative templates reduced the
total from 18,908 to 2,217. All 40 states still differed in each mode.
Maximum channel error was two. This is an opt-in experiment. No tolerance
or baseline changed and no frame qualified for promotion.

### Windows Find focus check · QUI-619

On 31 December 2026 the [Eidos #43 comparison](windows-find-focus.md)
against main f7c1719f passed 7/7 retained checkpoints. Fresh passed 23/24
and mounted passed 8/24. A one-pixel repeat difference and the mounted
query colors still block parity. The 65 offline visual checks passed.
The collector checks editor state and geometry. It does not send keys or
exercise navigation. No baseline was promoted.

### Mac Find field and tint · QUI-616

The [composition experiment](mac-find-composition.md) verified the
collapsed field at 276 points with diagnostic Eidos #46. Changing tint
and field composition within one build reduced differing pixels from
2,217 to 1,223. Two of 40 states matched exactly. The change introduced
69 new differences and isolation alone regressed one dark state. All 160
ordinary frames matched the previous control. Preserve the original
baseline and failed reports.

## Mac control color and drawing order · QUI-627 and QUI-631

The [native comparison](mac-find-native.md) isolated the unfocused
field color. With Eidos #49, [drawing the magnifier first](mac-find-order.md)
and using the control text color matched all 20 fresh panels and 18 of
20 retained panels against main f7c1719f. The two remaining long counts
differed at 33 pixels by one level. This is a diagnostic configuration.
The ordinary build reproduced all 160 earlier #46 images. The original
failures and baseline remain in effect.

## Retained editor admission · QUI-635

The [equal-stack test](mac-find-retained-order.md) used Eidos #49. With
the field below the embedded host, all 20 retained comparisons were exact
in the first session and all 20 fresh comparisons were exact in the second.
The other plan in each session timed out at the initial editor guard. No
session completed both plans. Do not combine the two results for acceptance.
The reverse order kept the earlier 33 changed pixels.

The [Eidos #52 diagnostic](mac-find-initial-focus.md) subsequently
completed both plans in each of two isolated sessions. All 20 fresh
and 20 retained comparisons matched main f7c1719f exactly each time,
including repeats. All 96 initial editor requests succeeded. These
checks cover the diagnostic stack with the native field below the
embedded host. Keep the existing baselines and the earlier failures.

## Ordinary Find controls on Eidos #58 · QUI-751

On 1 January 2027 both collectors used Aven main `dbcc41058644399a277b1ed6dd0a672e1af7a5a9`
and Eidos `b27be02597a8a21a4121d8069963acea2cf392b8`. Build on the Mac host
with `--eidos 58` per the [Mac](../../tools/eidos-find-probe/visual/macos/README.md)
and [Windows](../../tools/eidos-find-probe/visual/windows/README.md) instructions.
Use the ordinary combined features with localized counts and add Windows palette
only for Windows. Keep the projected field, SwiftUI count, template diagnostics
and attached popup experiment separate.

Both ARM64 guests used en-US, normal contrast and motion and 100% scale.
The hidden Mac guest ran 26.6.2 with clipboard and audio disabled. Each
of two independent sessions captured native, shared, shared, native with
fresh homes for each process. Windows 10.0.26300.10251 reported SDR on every
active path. Each of six plans captured native twice and shared twice.
The last synthetic private repeat initially returned transport status 255
without a frame or collector log. After checking that the guest slot was empty
and no collector was running, the host reverified prior captures and ran
only that missing repeat. Its collector exited successfully and retired.
Keep the failed invocation on record.

Cells show changed frames / changed pixels / maximum channel difference.
An exact state must match across both pairs and both repeats.

| Plan | First pair | Repeat pair | Native repeat | Shared repeat | Exact |
| --- | --- | --- | --- | --- | --- |
| Mac fresh, each session | 20 / 10,678 / 2 | 20 / 10,678 / 2 | 0 | 0 | 0/20 |
| Mac retained, each session | 20 / 10,317 / 2 | 20 / 10,317 / 2 | 0 | 0 | 0/20 |
| Windows initial | 0 | 0 | 0 | 0 | 8/8 |
| Windows fresh | 1 / 1 / 10 | 0 | 1 / 1 / 10 | 0 | 23/24 |
| Windows mounted | 16 / 2,369 / 219 | 16 / 2,368 / 219 | 1 / 1 / 8 | 0 | 8/24 |
| Windows retained | 0 | 0 | 0 | 0 | 7/7 |
| Windows absent | 3 / 3 / 10 | 3 / 3 / 10 | 0 | 0 | 5/8 |
| Windows private | 0 | 0 | 0 | 0 | 16/16 |

**Both platforms failed strict comparison.** Mac reproduced the earlier
ordinary differences. The [local projected input](mac-find-projected.md)
passed against a different revision. On Windows 14 mounted states each
differed at 169 query pixels, consistent with the [palette timing study](windows-find-ink.md).
Two mounted empty fields and three absent-count states each differed by
one pixel across both pairs. A native pixel varied between repeats in
each of fresh and mounted. No thresholds or snapshots changed. These
synthetic panels do not establish full-window, motion or interaction parity.

| Input | SHA-256 |
| --- | --- |
| Mac reference | `19b9077360cf574ef3575933826c648fc69faf37493391c4fa3d9573881acf44` |
| Mac shared at `1f8133af` | `ae910549e3c24d97fbc0535219603b4350bfe96850551e9c484eecdfb4116572` |
| Windows collector at `162c69b6` | `8b57c6e82a6cdba10dfb09b60e354d498038cec88dc1542e78d67279bee0dd1b` |
| Windows six reference manifest pins | `bba0a0750a5e8b1402418464123a697af580baee5fa9336c545ddbdd3fb416f9` |
| Mac first fresh reference manifest | `c32c91ea2d35c95cedf25618a7850e2936de2912e9c3bb05f9a909fd9dc72a72` |
| Mac first retained reference manifest | `732309277acb9c522cefcdadf75c58277ab9ea957655310ce7a70aecb47ba25b` |
| Mac second fresh reference manifest | `76069084429b378891147a20c4de3ff1f85ce7e23936a31576c5f407080bf911` |
| Mac second retained reference manifest | `01727448a47d9ac988ab18effc505c347090383bcd572735b0c177d368968276` |

## Mac Find with projected input · QUI-755

In both independent guest sessions the [public Eidos #61 candidate](mac-find-projected.md#public-mac-field-candidate--qui-755)
matched all 40 fresh and retained panels on main `dbcc4105`. Both
repeat sets were exact, including the earlier native pixels from QUI-751.
This uses the projected editor and SwiftUI count. The previous results
and the Windows failures remain on record.

## Find on current main and merged Eidos #61 · QUI-751

On 2 January 2027 both platforms compared Aven main
`618b8344def7f90cd7be7226a0ccc1ff1b4c07ba` with the shared component.
The [projected Mac panel](mac-find-projected.md#current-main-and-merged-eidos-source--qui-755)
matched 40/40 in each of two hidden sessions. The [Windows collector](../../tools/eidos-find-probe/visual/windows/README.md)
at `78ab5b07ce4b0db42a34945d23b263fe4c835c76` used merged Eidos
`ce3c7a2b74a62684559bd1bfd017007b98723668` with the ordinary Windows palette.
It ran hidden on Windows ARM64 10.0.26300.10251, en-US, 100%, SDR, normal
motion and contrast. All six plans matched the pinned inputs. For each
state compare main and candidate twice, then both repeat pairs. Cells
show changed frames / changed pixels / largest channel difference.

| Windows plan | First pair | Repeat pair | Main repeat | Shared repeat | Exact |
| --- | --- | --- | --- | --- | --- |
| Initial | 0 | 0 | 0 | 0 | 8/8 |
| Fresh | 1 / 1 / 10 | 1 / 1 / 8 | 1 / 1 / 10 | 1 / 1 / 8 | 22/24 |
| Mounted | 16 / 2368 / 219 | 14 / 2366 / 219 | 2 / 2 / 10 | 0 | 8/24 |
| Retained | 1 / 1 / 10 | 0 | 1 / 1 / 10 | 0 | 6/7 |
| Absent | 2 / 2 / 10 | 2 / 2 / 10 | 0 | 0 | 6/8 |
| Private fixture | 0 | 1 / 1 / 9 | 0 | 1 / 1 / 9 | 15/16 |

**Windows failed strict comparison with 65/87 exact states.** Fourteen
mounted cases reproduced the [query color difference](windows-find-ink.md).
Eight additional states differed by a single pixel, including six with
repeat variation. Preserve all differences. No new tolerance, snapshot
promotion, production switch or full-browser claim.

The host initially rejected ambient compilation flags. The isolated build
used the pinned toolchain without those overrides. Four VM transport
failures returned 255 without frames at initial main, retained main repeat,
initial candidate and fresh candidate repeat. After checking the empty
guest slot and verifying previously collected files, resume only missing
runs. All 25 successful invocations verified the runtime and retired
their temporary copies. The host transfer was retired.

| Windows artifact | SHA-256 |
| --- | --- |
| Collector | `61d5fcef0771a5bb1a963c6d61d7cc01d17dd3ca3a486826a2956598b02fe50f` |
| Plan pins | `a734cf6513fa67618eca0a2a9cfc45a101c4bf75167e07e472e53c4327c22cd6` |
| Main manifest pins | `6a65ccaa1ff7d602d823a7ce12fbafa507578dd7f729013e16b3b9643742b490` |
| Candidate manifest pins | `a99f6ae3808c9fbc9197f770b120bb12f26af5191412a1791ca0f6b0ed9ed7ee` |
| Mounted report | `ba830058bb23cdcaa0474e2c9edc6fb19479a2af17802041856dae7854fc452e` |
