# Hidden Windows Startup preferences · QUI-634

[StartupHost.cpp](StartupHost.cpp) mounts the [inactive group](../../../../plans/eidos/startup-view.md)
through the [synthetic factory](../StartupProbe.h) and [hidden fixture](../../../eidos-find-probe/native/WinFixture.h).
No browser, workspace or preference writer is involved.

Use the [host cross-build recipe](README.md#cross-build) with Eidos #43,
the Windows ARM64 settings archive and `.local/startup-win`. Link both
StartupHost.exe and [SwitcherHost.exe](switcher.md) separately with the
same archive and backend object. Run each hidden with no arguments, no
shell, a hidden console and the original visibility and activation guards.
Require empty stdout, exit zero and the corresponding stderr marker.

```text
PASS: WinUI Startup switches, refresh and clear
PASS: WinUI switcher choices, refresh and clear
```

The Startup probe starts blank at 480 × 300. Each ASCII snapshot uses
the matching [fixture](../../tests/fixtures/startup-v1.jsonl) with the
fixed synthetic window and session. After native loading, check the
Startup heading, both visible labels, both automation names, checked
states and independent availability.

| Frame | Restore browsing windows when Aven opens | Warn before quitting | Action |
| --- | --- | --- | --- |
| 1 | On | On | Turn Restore off |
| 2 | Off | On | Turn Warn off |
| 3 | Off, disabled | Off | Attempt Restore |
| 4 | On | On, disabled | Attempt Warn |
| Empty | Removed | Removed | Change detached control |

Each accepted peer toggle must raise one native Toggled event and disable
both switches before delivering exactly one deferred change for the
expected window, session, revision, field and value. Competing and
repeated attempts on disabled switches must leave their values unchanged.
On refresh, the host changes detached controls to check for stale callbacks.
No additional intent is allowed. The [WinUI switch binding](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/backends/windows/main.cpp)
supplies the checked-state events. These probes do not exercise physical
input, keyboard focus, spoken output or live persistence.

## Results on 31 December 2026 UTC

At Aven `3b1c0d83`, both Startup runs and both Tab switcher runs passed
in the hidden Windows ARM64 guest. Each invocation verified 53 runtime
files, the font, license and executable, produced the expected marker
with empty stdout and exited zero. Neither guard fired. SwitcherHost.cpp
matched [the previous passing source](switcher.md) byte for byte.

| Input | Revision or SHA-256 |
| --- | --- |
| Factory | `f57a6c6b3d9b4e96a754ffc56f14504d297a2ab2` |
| Eidos #43 | `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac` |
| Shared Rust archive | `3a4677671ccfab15f5469bc2aa71835dcb7b549179cc5adcfd6cc33d7c3b5dff` |
| StartupHost.cpp | `dd17b54bc466f8fc8ee96b06fcd2225a5f3aa691f722215ab7fb025dc4543629` |
| StartupHost.exe | `5eca47b0130a68f92676e2ec7c8eb0ca174d42bf4a32e38c83a8300fe256d688` |
| SwitcherHost.exe | `346d02d5e00d145f6f7b9f83fab558b3d142aea21c5dbce38ad30382cda5d591` |

All four guest copies, both transfers and the owned cross-build slot
were retired. Guest free bytes changed from 8,477,380,608 to 8,173,707,264.
Shared host availability changed from 9,909,444 to 8,107,932 KiB amid
concurrent work.
