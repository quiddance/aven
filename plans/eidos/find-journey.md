# Find journey requirements · QUI-509

Generate the required file before either capture. Use a separate configuration
for each host. From the repository root with Python 3.10 or newer, run

```sh
python3 tools/find_journey.py <<'JSON'
{"platform":"windows","os":"11","theme":"light","contrast":"normal","scale_percent":125,"motion":"normal","locale":"en-US","initial_match":1}
JSON
python3 tools/find_journey.py <<'JSON'
{"platform":"macos","os":"26","theme":"dark","contrast":"normal","scale_percent":200,"motion":"reduced","locale":"en-US","initial_match":3}
JSON
python3 -B -m unittest tools.tests.test_find_journey tools.tests.test_compare_desktop_traces
```

These are example configurations. Redirect successful stdout to a fresh file
for the [offline comparator](trace-comparison.md). Invalid configurations exit
2. Supply every trait and the intended starting ordinal. Use a controlled
selection on macOS and keep it fixed across runs. The generator accepts 1–3
on Mac and only 1 for the Windows prototype. Never tune it to a candidate.

## Fixture and ordered checks

Use a fresh regular window with default shortcuts, two loaded synthetic tabs
and no active Find query. Start on A with exactly three standalone occurrences
of `needle` on Mac or `Juniper` on Windows. Neither page contains `absent zyx`.
The input `type.page-draft` means typing `draft before switching` into the
page's Draft field. Inputs prefixed `set.` replace the entire Find query.
`absent-zyx` denotes the two words separated by one space.

- Open with ⌘F or Ctrl+F and check empty field focus. Set the matching query.
  Require active ordinal and total after each step. Return advances, Shift+Return
  reverses, then Previous and Next buttons cycle backward and forward.
- Refocus and set the absent query. Require 0 of 0. Clear to hide the count and
  disable both arrows. Escape dismisses Find and returns focus to the same page.
  Verify the page Draft is unchanged independently of the cleared Find query.
- Reopen empty, seed the absent query and select B. Stop A's search and hide
  Find without refocusing A. Reopen on B with the retained query and 0 of 0.
  Require focus on both clients and select-all on Windows. Escape returns to B.

The [Windows prototype](../../platforms/windows/Tests/prototype_e2e.ps1#L5804)
checks the 1 → 2 → 1 → 3 → 1 sequence, no matches, Next disabled, dismissal
and preserved Draft. Its exit check remains in the original suite. The
[Mac smoke](../../platforms/macos/Sources/AvenUI/EngineSmoke.swift#L1898)
uses store commands, a selection-dependent start and relative navigation.
The extra controls, page focus and cross-tab checks are requirements drawn from
[UI behavior](../../docs/UI_BEHAVIOR.md), the [Mac store test](../../platforms/macos/Tests/AvenKitTests/AvenStoreTests.swift#L615),
[Mac field](../../platforms/macos/Sources/AvenUI/PageFindBar.swift),
[WinUI field](../../platforms/windows/WinUI/PageFindBar.h#L186) and
[desktop command handling](../../platforms/desktop/chromium/desktop.cc#L23109).

The [generator](../../tools/find_journey.py) emits expected IDs, inputs and state
labels only. The comparator checks those labels and compares supplied evidence
between runs. Live instrumentation must independently verify the states,
including Draft value, active selection, focus, announcements and highlights.
Neither tool runs a browser or proves actual timing, active implementation,
IME behavior, resizing, visual parity or unchanged E2E coverage.
