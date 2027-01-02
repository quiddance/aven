# Offline desktop trace comparison

QUI-509 compares synthetic checkpoints from the [migration plan](../eidos-desktop.md).
Write the required file independently before recording either run. Use separate
files for each platform and configuration. Use synthetic identifiers only.
Keep page text, URLs, user data and secrets out of all three files.

## Minimal Find example

Save this single shortcut checkpoint as `required.json`.

```json
{
  "journey": "find", "platform": "macos", "os": "26.1", "theme": "light",
  "contrast": "normal", "scale_percent": 200, "motion": "normal", "locale": "en-US",
  "checkpoints": [{"id": "open", "input": "cmd+f", "state": "empty"}]
}
```

Save this synthetic trace as `reference.json`. For a matching example only,
copy it to `candidate.json` and change `role` to `candidate`, `run` to `two`
and `build` to `new`.

```json
{
  "journey": "find", "platform": "macos", "os": "26.1", "theme": "light",
  "contrast": "normal", "scale_percent": 200, "motion": "normal", "locale": "en-US",
  "role": "reference", "run": "one", "build": "old",
  "checkpoints": [
    {"id": "open", "input": "cmd+f", "state": "empty",
     "focus": "field", "ax": ["field", "next"], "bounds": [10, 20, 300, 40],
     "time_ms": 16, "effects": ["none"], "hit_target": "field"}
  ]
}
```

Run from the repository root with Python 3.10 or newer.

```sh
python3 tools/compare_desktop_traces.py required.json reference.json candidate.json
python3 -B -m unittest -v tools.tests.test_compare_desktop_traces
```

Expect exit 0 for a match. Change the candidate focus to `page` to get exit 1
and `checkpoint 1 changed focus`. Missing or malformed files return 2.
Only the first problem is reported. Diagnostics omit paths and trace values.

## Format and boundaries

- UTF-8 JSON with exactly the fields shown and no duplicate keys. Identifiers
  start with an ASCII letter or digit and continue with letters, digits or `._+-`.
  The two roles must have distinct run IDs and distinct build IDs.
- All three files must agree on journey, platform (`macos` or `windows`), OS version,
  theme (`light` or `dark`), contrast (`normal` or `high`), positive integer scale
  percentage, motion (`normal` or `reduced`) and locale.
- Supply one or more ordered checkpoints with unique IDs. Both traces must match
  each required ID, input and resulting state in sequence, even across repeats.
  Give each sampled frame a separate ID. Time is nondecreasing integer milliseconds
  from journey start, including zero for immediate changes.
- Compare focus and hit target IDs, nonempty ordered lists of accessibility IDs
  and effect IDs (use `["none"]` for no effects), integer target bounds
  `[x, y, width, height]` in window-relative pixels with positive dimensions,
  and time exactly. Only exact synthetic timing is accepted, without tolerance.
- Record keyboard focus separately from the ordered accessibility snapshot.
  Use a stable target ID, `none` for observed absence of focus, or a name such as
  `native.page` for a native target outside the snapshot. The checker treats
  `unknown` in any letter case as missing focus evidence and exits 2 even
  when both traces agree. AX IDs must be unique within a checkpoint and
  stable across runs. An AX entry alone does not establish keyboard focus.
- The effect marker `none` must stand alone. Keep repeated real effects in order.

The [checker](../../tools/compare_desktop_traces.py) trusts supplied identifiers.
It cannot verify build provenance, active UI ownership, capture completeness,
or correctness of evidence shared by both runs. The [tests](../../tools/tests/test_compare_desktop_traces.py)
use invented values. The first native captures cover isolated Find controls. Full browser
journeys, visual and accessibility review and unchanged E2E qualification
remain open under QUI-508 and QUI-509.

## Rendered frames · QUI-509

Pair the state trace with [exact pixel comparison](../../tools/compare_desktop_pixels.py).
Use the actual main version and the active candidate of the **same platform**.
Record the two build identities, renderer, capture API, pixel scale, color space,
alpha convention, OS, theme, locale, motion setting, window dimensions, focus,
selection, clock and checkpoint. Validate those attributes and match the complete
list of required states before comparing. A missing or unpaired frame blocks the
journey. Never capture personal pages, the desktop or another window.

For each synthetic frame, save the same native surface extent on both sides,
including its chrome. Use packed, top-left, row-major RGBA or BGRA with four
8-bit channels and no stride padding. Keep the encoding identical on both sides.
For example, run this on two raw 360 × 48 Windows frames at 1×.

```sh
python3 tools/compare_desktop_pixels.py main.bgra candidate.bgra --format bgra --width 360 --height 48
python3 -B -m unittest tools.tests.test_compare_desktop_pixels
```

Exit 0 means identical bytes. Exit 1 reports a difference. Both return JSON
with the two SHA-256 digests, differing pixel count, total pixel count, maximum
absolute channel difference and a bounding box in device pixels. The box excludes
its right and bottom edges and is null on equality. Exit 2 rejects invalid inputs
including uniform or transparent captures. Limits are 16,384 per edge and
16,777,216 pixels per frame. Do not mask the border, resample or round away
differences. Require actual visible content in each expected region. Repeat
captures to identify unstable pixels and record them separately.

Pair every transition with intermediate frames on the same timeline. Confirm
actions, effects, focus recovery, shortcuts, hit tests and accessible state
independently. A static match cannot demonstrate any of these. See the
[Find comparisons](../../tools/eidos-find-probe/geometry/README.md) for
the first discrepancies.

For a whole capture set, use the [desktop snapshot workflow](desktop-snapshots.md)
to pin the baseline and check coverage, metadata and every raw frame together.
