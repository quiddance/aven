# Hidden Windows Recent Tabs list · QUI-630

[RecentHost.cpp](RecentHost.cpp) checks the [inactive list](../../../../plans/eidos/tab-switcher-list.md)
through [the synthetic factory](../RecentProbe.h). The [fixture](../../tests/fixtures/recent-v1.jsonl)
uses synthetic window and session UUIDs ending in 001 and 002. No browser,
tab access or native selection operation is involved.

Follow the [Mac cross-build recipe](README.md#cross-build) with
`.local/recent-win`, `RecentHost.cpp`, `RecentHost.exe` and the Windows
ARM64 settings archive. Use the [existing hidden fixture](../../../eidos-find-probe/native/WinFixture.h)
with no arguments, no shell and a hidden console. Keep its activation and
visibility guards enabled. Require exit zero, empty stdout and this stderr marker.

```text
PASS: WinUI Recent Tabs selection, refresh and clear
```

The root starts blank at 480 × 300. Each ASCII snapshot must present
Recent Tabs, the current one-based position and ordered buttons with
the full title, Space and position as the automation name. The WinUI
[selection binding](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/backends/windows/main.cpp#L790-L794)
must report Selected only on the highlighted row.

| Frame | Rows | Position | Required action |
| --- | --- | --- | --- |
| 1 | Same in General twice | 1 of 2 | Pick index 1 |
| 2 | Same in General twice | 2 of 2 | Pick index 0 |
| 3 | Last in More | 1 of 1 | None |
| Empty bytes | None | None | Dispose |

Each winning in-process button peer invocation must raise one native
click and disable both controls. One deferred UTF-8 intent must match
the exact window, session, revision and zero-based index. Invoke the
same and competing peers again, then try the retired peers after
replacement. A disabled peer may reject invocation before dispatch.
Any additional intent fails. This check covers local automation
properties and peer invocation. It leaves physical input, keyboard
holds, focus, middle-click, visual parity and spoken output unverified.

## Verification on 31 December 2026

Two early probes stopped before acceptance. At `77721b71` the grouped
label, availability and selection assertion failed. At `62eac914` the
separate diagnostics identified an unloaded button. Both exited with
status −1073740791. Each second invocation was cancelled. The final
probe requests layout and waits for WinUI Loaded if needed before checking
every button. The original watchdog bounds that wait.

Both hidden runs at `bc853d6c` passed with the exact marker, zero stdout
bytes and exit 0. The probes verified 53 runtime files, the icon font,
license and executable. No visibility or activation guard fired. No
framework or application code was changed to accommodate the timing.

| Input | Revision or SHA-256 |
| --- | --- |
| Aven factory | `1587aebd85b83188148d9e08d8d99dc2a69c4711` |
| Eidos #43 | `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac` |
| Rust archive | `3243d6d492c9a7d77b39adc44f6ad3d5c4d99983d81e9e22af55566bb6c5d4fc` |
| Initial executable | `fdec3e519f524e21687ab1e3cad518e41daff125cad11ca211cf6a8c86601a19` |
| Diagnostic executable | `622957d61c42071c091b2fc59f845f65e7d7f9a95d4838c44a477d571ebdd3e1` |
| Final RecentHost.cpp | `04b0a188ea8a5a7e84b9170e5f6442cedd65742c7c6827dcf3f9df71d52e833e` |
| Final RecentHost.exe | `2edf053291527933fb7027ebc5fa3a15f02304246703114f3ea0df83e1028bd9` |

All guest copies, transfers and owned build slots were retired.
Guest free bytes changed from 10,335,805,440 to 10,335,801,344 across
the final runs. Shared host availability changed from 12,085,512 to
9,918,880 KiB amid concurrent work.
