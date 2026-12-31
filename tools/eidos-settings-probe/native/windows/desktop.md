# Hidden Windows desktop probe · QUI-575

[DesktopHost.cpp](DesktopHost.cpp) mounts two independent, 900 × 700 DIP
Eidos roots in one hidden WinUI window. Each root contains sidebar, command
and Find controls, supplied together through the [window transport](../../../../plans/eidos/window-frame.md).
The probe requires the named factory. It never starts a browser.

[desktop_frames.py](desktop_frames.py) embeds the synthetic UTF-8 lines from
`platforms/desktop/desktop-view/tests/fixtures/window-v1.jsonl` and
`window-events-v1.jsonl`. It changes only the window UUID for the sibling,
so the test can detect routing by a shared inner identifier alone.
Callbacks must match the queued bytes in order within each root. No event
data goes to logs or guest files.

- Invoke the active Regular tab, New Document and Find Next through button
  automation peers. Check initial query, count and enabled actions.
- Replace the first frame with the second after another command click.
  Preserve the editor, update only its count and reject the earlier callback
  by emitting revision. Accept the refreshed tab and then the command.
  Require five accepted deliveries, one stale command and an empty queue.
- Revoke the first root before delivery of Find Next. Check removal of the
  editor and sampled actions and reject the delayed callback. Require five
  accepted deliveries, two stale deliveries and an empty queue.
- Dispose that root, exercise its sibling and dispose the sibling with
  a command pending. Require no callback after disposal.

This checks synthetic wire identity, native control state and dispatch.
It does not run Swift policy, execute browser commands, test real input or
assistive technology, or qualify visible layout or performance.

## Reproduction

Use the [Settings cross-build instructions](README.md#cross-build) with
the matching combined archive including the desktop factory. In that Python
snippet use `.local/desktop-win` as the fresh output, `DesktopHost.cpp` as
the source and `DesktopHost.exe` as the executable. Insert these lines
immediately before the two compile calls.

```python
import subprocess

fixtures = root / "platforms/desktop/desktop-view/tests/fixtures"
subprocess.run([sys.executable, "-B", source.parent / "desktop_frames.py", fixtures, out], check=True)
includes.insert(0, out)
```

Use the same isolated Windows ARM64 runtime and process checks as Settings.
Run DesktopHost.exe without arguments or a visible console. Require exit 0
and the following stderr line after dispatcher shutdown.

```text
PASS: two hidden WinUI desktop roots, scoped sidebar, Find, commands, refresh and teardown
```

## Provenance

On 31 December 2026 the Mac host used Aven factory `3f0bc3a4`, the two
QUI-575 synthetic fixtures above, the existing [hidden WinUI harness](../../../eidos-find-probe/native/WinFixture.h)
and Eidos #26 `511fc14368bb1be5459189e08f09a102ff529f39`. Input SHA-256
values checked before and after the build were as follows.

| Input | SHA-256 |
| --- | --- |
| Windows archive | `efaceb6da0bb21ee9f81ed5c8dc204d648d4169182304b73bfa1377e33dca5d3` |
| Frames | `8de549b295fe2bdad480552d76805b9f8f4108c3fe6e6e8ba523ee0e0024d228` |
| Events | `47c4bdadcd6014100a02f4662a97b0b7f2f7807770343cceb52f194bb4f35e56` |

## Guest results · 31 December 2026

Two isolated Windows ARM64 runs verified DesktopHost.exe from Aven
`b48ab90d` (SHA-256
`4a948e03f84afb711d4becd732888d2d3bdc5678fae5748df4e8459507688ca2`)
and all 53 app-local runtime files before execution. Both emitted the
expected PASS line on stderr, left stdout empty and exited with status 0.
The driver confirmed process exit, removed both guest copies and retired
the host transfer. The Mac retained the verified executable.

These runs checked five of the six distinct event fixtures. They skipped
the refreshed tab and invoked Find Next before New Document on the first
revision. The revised probe checks all six in fixture order, interleaving
the extra first-revision command to exercise stale delivery. The earlier
runs provide no evidence for the added assertion. Real browser routing,
keyboard focus and visible presentation remain unverified.

### Six-event rerun · 31 December 2026

The host cross-build from Aven `7fa41267` produced DesktopHost.exe
`3a76325f786c018a052da68b8a46cb5499e723f91368cae90d222d2581d184a2`
with archive `4146c2b25a4bbcc0f9d6397b8cf0f6f507c1463fdbb8b80b38423f741bd77010`.
Both isolated Windows ARM64 runs verified that executable and all 53
app-local runtime files, checked the six fixtures in order and passed
with empty stdout and exit 0. The driver confirmed both processes exited
and retired both guest copies and the host transfer. The refreshed tab
and command were accepted. The command from before refresh and the
Find action delivered after revocation were rejected as stale.
