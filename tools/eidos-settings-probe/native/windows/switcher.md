# Hidden Windows tab switcher preferences · QUI-626

[SwitcherHost.cpp](SwitcherHost.cpp) uses the [synthetic factory](../SwitcherProbe.h)
and existing [WinUI fixture](../../../eidos-find-probe/native/WinFixture.h).
It checks [the inactive Settings group](../../../../plans/eidos/tab-switcher-view.md)
without a browser, preference store, popup, focus request or injected input.

## Sequence

Use the canonical synthetic window ending in 001 and session ending in
002 from the [four frames](../../tests/fixtures/switcher-v1.jsonl).
Start with a blank 480 × 300 root. Deliver ASCII `1`, `2`, `3` and `4`
as separate snapshots. At each revision check three visible, enabled,
closed ComboBoxes in order, including automation names, every option
label and the selected index.

| Frame | View | Number of tabs | Include tabs from | Expected change |
| --- | --- | --- | --- | --- |
| 1 | List | 5 | All Spaces | Gallery |
| 2 | Gallery | 5 | All Spaces | 7 |
| 3 | Gallery | 7 | All Spaces | Current Space |
| 4 | Gallery | 7 | Current Space | None |

Assign the selected index directly on the real control. Each change must
disable all three menus after dispatch and deliver one deferred intent with
the exact owner, session, revision, field and key before the next refresh.
The probe also reassigns the current selection, queues a competing
choice before dispatch and changes disabled and
detached controls. Any unexpected callback fails. Finally send zero bytes,
verify all pickers are gone and change a detached picker before disposal.

Follow the [Mac cross-build recipe](README.md#cross-build) with the
verified Windows ARM64 settings archive, `.local/switcher-win`,
`SwitcherHost.cpp` and `SwitcherHost.exe`. Keep the existing visibility
and activation guards. Run hidden with no arguments, no shell and a hidden
console. Require exit 0, empty stdout and this stderr marker.

```text
PASS: WinUI switcher choices, refresh and clear
```

The check exercises property changes and WinUI SelectionChanged delivery.
It leaves keyboard, focus, popup presentation, actual assistive technology
output and live settings persistence unverified.

## Guest evidence · 31 December 2026

The first run at `0e711035` stopped at `choice remained active`. The
probe checked disabled state before the extension had dispatched the
selection. The [Eidos #43 host](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/backends/windows/main.cpp#L217-L233)
queues the [ComboBox event](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/backends/windows/controls.h#L411-L425)
before delivering it to Rust and flushing updates. The failed build
had SHA-256 `90b6c61efafbe6bc3eb0d07f128f3f74629d9890d078755d4614b2255f81c855`.
It exited with status −1073740791. The guest copy was retired and the
second invocation cancelled.

Aven `73d50596` checks all three disabled states on the next dispatcher
turn and tests the competing change. Both hidden invocations passed
with the exact marker, zero stdout bytes and exit 0. Each verified all
53 app-local runtime files, icon font, license and executable. The
visibility and activation guards remained in force throughout.

| Input | Revision or SHA-256 |
| --- | --- |
| Aven factory | `3093b732b576905c29fda1394494a4b285c10620` |
| Eidos #43 | `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac` |
| SwitcherHost.cpp | `f1da956545ccd5d8093a56f8d4af6a1e5ee5f9feef889ffff2d04dd745ae783b` |
| aven_settings_probe.lib | `829c1964d55c86d4ffb6cd746b5e74113777e052d62b1fa19e0174112a5ba6f6` |
| SwitcherHost.exe | `84f81290d86814ea85e8979ad4e9c7e41f3946d0f13b127f157367985e79c1a4` |

All guest copies, transfer directories and host cross-build outputs
were retired. Guest free bytes changed from 9,874,403,328 to 9,874,399,232
and 9,874,329,600 across the two passing runs. Shared host availability
changed from 11,064,600 to 9,548,424 KiB amid concurrent work.
