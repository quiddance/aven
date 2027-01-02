# QUI-626 · AppKit Tab switcher preference probe

The [standalone host](SwitcherHost.swift) exercises the synthetic
[factory](SwitcherProbe.h) and [four frames](../tests/fixtures/switcher-v1.jsonl)
using Eidos #43 `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac`.
The behavioral basis is the [Aven Settings documentation](../../../docs/UI_BEHAVIOR.md)
and [switcher exchange](../../../platforms/desktop/settings-view/examples/switcher_exchange.rs)
at `422c36ae`, reviewed 31 December 2026.

In a 480 × 300 guest window, each one-byte ASCII snapshot replaces three
native pop-ups. Check the accessibility labels, option titles in order,
enabled menu items and selected indices. Send the actual item selector
directly to its own retained target. Verify exactly one scoped intent
with prefix `1|WINDOW|SESSION|REVISION|` and the suffix below.

| Snapshot | View | Number of tabs | Include tabs from | Expected change |
| --- | --- | --- | --- | --- |
| 1 | List | 5 | All Spaces | `layout\|gallery` |
| 2 | Gallery | 5 | All Spaces | `count\|7` |
| 3 | Gallery | 7 | All Spaces | `scope\|currentSpace` |
| 4 | Gallery | 7 | Current Space | None |

Each change disables all three controls. Dispatch the prior choice while
disabled and again after replacement. Empty data clears the fourth
presentation. Invoke its retained item after clear and after close.
Require detached menus and no further intents.

This checks AppKit target-action dispatch and accessibility property
readback. It does not exercise physical input, menu tracking, VoiceOver,
Settings persistence, browser windows or tab switching.

## Verification · 31 December 2026

Build the Apple host module on macOS from the pinned Eidos Swift sources
excluding main.swift. Link SwitcherHost.swift for arm64-apple-macosx14.0
with the static host, the debug Settings probe at
`3093b732b576905c29fda1394494a4b285c10620`, the bridging header
SwitcherProbe.h, AppKit and CoreText. Use Swift 5 mode, `-Onone` and
`-parse-as-library`. Sign ad hoc and verify before and after transfer.

Two processes ran with `--guest-switcher` in separate temporary homes
on macOS 26.6.2 inside hidden Tart aven-test with graphics, clipboard
and audio sharing off. Both exited successfully with
`PASS AppKit switcher menus, scoped changes, stale actions and retirement`.
The host requires a VirtualMac before initializing AppKit and checks its
own active key window before dispatch.

| Artifact | SHA-256 |
| --- | --- |
| Synthetic frames | `1cf6a35c2087271e2dd7e723ae931115adb5b20ce9dc4ae55fbc02902a704d79` |
| EidosHost archive | `107c6a8a7570838a0a0ff6b21c3beaa7fbfdf773edf12ec5f87aec695d97d585` |
| Settings archive | `74f0aee9eee285259f62f78b82a4de2b84f1d02bf546c6b11eb19ec21c5e4266` |
| SwitcherHost.swift | `51eaab5e79f124a6e3f9c4abdf33c50358179c24e8b8a182d642dc6200807aff` |
| Signed executable | `f21c8479eb349e87e726a7730dddb25103e77cbb2a0ef7809a93f264ce2109db` |

The guest copy, temporary homes, transfer and owned build outputs were
retired. The VM stopped. Host free space went from 10,706,516 to
9,641,328 KiB during concurrent builds. Guest free space went from
12,948,760 to 12,949,272 KiB.
