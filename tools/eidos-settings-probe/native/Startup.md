# QUI-634 · AppKit Startup controls

[StartupHost.swift](StartupHost.swift) exercises two NSSwitch controls in a
480 × 300 guest window. It uses the synthetic [Startup factory](StartupProbe.h)
and [four fixtures](../tests/fixtures/startup-v1.jsonl) at Aven
`f57a6c6b3d9b4e96a754ffc56f14504d297a2ab2`. The labels follow
AvenUI SettingsWindow.swift at `ea7379df`, reviewed 1 January 2027.
The independent availability cases test the shared control capabilities.
The live Mac General pane normally enables both switches.

| ASCII snapshot | Restore browsing windows when Aven opens | Warn before quitting | Expected suffix |
| --- | --- | --- | --- |
| 1 | On | On | `restore\|0` |
| 2 | Off | On | `warn\|0` |
| 3 | Off, disabled | Off | None |
| 4 | On | On, disabled | None |

Start empty. Read the native accessibility labels, visibility, checked
values and availability. Set the synthetic state and send the switch's
own selector to its original target. Require exactly one matching
`1|WINDOW|SESSION|REVISION|` event with the listed suffix on the first two
frames. Both controls must disable after a choice. Retry the original
and competing selectors and send retained actions after replacement.
On the last two frames address only the disabled switch. Clear with
empty bytes and check that an old selector cannot emit after teardown.

These checks cover target-action dispatch and native property readback.
They do not cover physical switch input, VoiceOver, live Settings,
preference writes, startup or quitting.

## Reproduction

Use clean Eidos #43 `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac`.
Follow the [Switcher build](Switcher.md) for both standalone hosts,
using each matching bridging header and the same debug ARM64 Settings
archive SHA-256 `0d246ecd63ac4e5bb32d3125409d509b421d9db500ec005ba2e04363a8324379`.
Build only on the Mac host. Verify the ad hoc signature and digest before
and after transfer through a read-only share. Run only in the hidden
Aqua guest with graphics, clipboard and audio disabled. Use separate
temporary homes and directories for each process. Pass `--guest-switcher`
to the unchanged Switcher host and `--guest-startup` to Startup.

## First hidden guest result · 1 January 2027

The unchanged Switcher host passed twice on guest macOS 26.6.2, signed
SHA-256 `a16ae1e46a7ed719eb4f0da1d1e4c1af0929b7e4d766d21c6c0e9caa48bf6eed`.
Startup **failed** on the first run, exit 133. The signed Startup binary
was `c02906e2698c6a67bf1b39ed43d8f9dcb1eff637943ef9ab946eac7b29012c79`,
from Swift source `bba45506dc0d60ccd107ada4499dfb706f3b7625a18c8af2523305140ed9e765`.

The guest reported “control is disabled” at EidosHost.swift:672. The host
deliberately dispatches retained selectors directly after both switches
disable. In #43 the AppKit changed handler checks the result of
eidos_ui_event for a still-registered switch. The disabled event error
in crates/eidos/src/lib.rs:1715 then reaches a fatal precondition. This
is a forced callback test. Ordinary pointer behavior is unverified.
No second Startup pass was attempted. Both temporary copies were
removed and the guest stopped. Keep all assertions for an upstream recheck.

## Separate disabled-control diagnostic · 1 January 2027

A standalone diagnostic retained all enabled and stale detached selector
checks. Only the disabled actions at lines 105 and 110 used
`controls.forEach { $0.performClick(nil) }` and
`controls[step - 2].performClick(nil)` respectively. Its PASS marker
identified the diagnostic. Source SHA-256
`9a52a266175b9b1123702a7b661514eb13da7e5bd79c4c775ec2466c5c205b10`.

On #43 the signed diagnostic
`60829a8c959063a64c80a4ed2cc4943b51389235ec7708ada91d5fd4404c93fe`
also failed on the first launch with exit 133 and the same disabled-control
precondition. These two results do not isolate the error to direct selector
dispatch alone. The guest copy was removed and the guest stopped.

## Test-only Eidos #50 recheck · 1 January 2027

With Aven `ac48b330`, repeat the same build and transfer using Eidos
`6717673019259be3d7aadb9288c9a71d6bed8f53` and debug archive SHA-256
`b1c6382b96cc0fd6f8e8ad2918b7bec01b69566107e9c327ff5ee1738a64249e`.
The AppKit host now checks sender identity and interaction availability in
admittedControl before dispatch. The probe sources and assertions were
unchanged. Each signed executable passed twice with exit 0 in the hidden
macOS 26.6.2 guest.

| Probe | Signed executable SHA-256 |
| --- | --- |
| Switcher | `5392f97400385c5f57ba3629bb9c8a5a7e632fe5349a2a89dd73996e3bc5ca53` |
| Startup | `692da3419c6c53ace1804a66c068c82532306db2629f0547e58f14281c281907` |
| Disabled performClick diagnostic | `98c4fbdf8e1bcb4e0a10f9f353198b54a0d42e7f042bcc351971d86f256e989d` |

All three guest copies were removed and the guest stopped. This recheck
does not change the shipping SDK pin or qualify the earlier #43 build.
