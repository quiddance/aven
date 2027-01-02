# QUI-630 · AppKit Recent Tabs list probe

[RecentHost.swift](RecentHost.swift) checks the synthetic [factory](RecentProbe.h)
and [frames](../tests/fixtures/recent-v1.jsonl) at Aven
`1587aebd85b83188148d9e08d8d99dc2a69c4711`. Based on the
[shared list contract](../../../plans/eidos/tab-switcher-list.md)
and [row view](../../../platforms/desktop/desktop-view/src/switcher.rs),
reviewed 31 December 2026.

In a 480 × 300 AppKit root the initial view contains no buttons or text.
Send ASCII snapshots in order. Check the visible heading, selected
position, row titles, Spaces, top-to-bottom order, accessibility names
including ordinal, selected state and availability.

1. Both rows read Same and General. The first is selected. Click the
   second twice and the first once. Require disabled rows and only
   `1|WINDOW|SESSION|1|pick|1`.
2. Replace with the second selected. Click the first and require
   disabled rows and only `1|WINDOW|SESSION|2|pick|0`.
3. Replace with the single selected Last and More row. Send no live
   pick. Empty data must clear all controls.

After replacement, require the prior buttons to have lost their window,
target and selector. Exercise both the detached control and the retained
target-action pair. Repeat after clear and close. No stale intent may
arrive. This is synthetic AppKit dispatch, without physical input,
VoiceOver, a real modifier hold, a browser, previews or tab activation.

Use the [switcher probe build procedure](Switcher.md) with RecentProbe.h,
RecentHost.swift and Eidos #43 `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac`.
The only invocation is `RecentHost --guest-recent` on a disposable
VirtualMac with clipboard, graphics and audio sharing disabled.

## Verification · 31 December 2026

Two signed probe runs using separate temporary homes on hidden macOS
26.6.2 aven-test exited successfully. Both reported
`PASS AppKit recent tabs, scoped picks, stale actions and retirement`.

| Artifact | SHA-256 |
| --- | --- |
| Frames | `4157ddf9a0c515735edef7934e98e6ccfc4726faa7fa8c13033b93a3932ecc5b` |
| EidosHost archive | `df27b9c11d55f7ffd34d8da541cd0f9037b3f528e7ec9f043dd8fa0362f32cf7` |
| Settings probe archive | `cc3519b066c934d5b25829fd362fa8fe70c21303e2f9473fbfb0289c9902ca1f` |
| RecentHost.swift | `9830c8791ecbf1a81dd49d561410e351fef690ad0e102886189c1228d1744d26` |
| Signed executable | `cb69d66ec79c8ce8a820227f1fb988e0689a4d18bafe0f8d8f0f9e81c8d665ea` |

Guest copies, temporary homes, transfer and owned host outputs were
retired. The VM stopped. Free space in KiB went from 12,997,488 to
12,992,220 on the guest and 11,961,472 to 10,197,948 on the shared host
during concurrent builds.
