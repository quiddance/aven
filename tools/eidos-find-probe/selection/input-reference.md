# SwiftUI Find input reference · QUI-543

[FindInputReference.swift](FindInputReference.swift) observes the unchanged
[PageFindBar](../../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
with an isolated [AvenStore](../../../platforms/macos/Sources/AvenKit/AvenStore.swift)
and [QuickViewTestPage](../../../platforms/macos/Tests/AvenUITests/QuickViewTestPage.swift).
Each case has a fresh store without an engine, temporary state and a separate
pasteboard. A second window checks isolation. Only the app's own event queue
receives constructed keys. Do not launch the probe on the host.

## Build and run

On the Apple silicon host, follow the [reference build](../geometry/README.md#build-on-apple-silicon)
through the AvenUI and Custos builds. Skip the Eidos steps. Verify the reference
inputs against fetched main, including the Swift sources, the test page and
the SwiftPM build description. Take the shared build lock. In the Python
reference link example retain the same Swift module paths, Clang module
maps, SwiftPM objects, test page and Custos archive. Make these substitutions.

- Set `exe = out / "FindInputReference"` in an empty executable slot.
- Replace both geometry Swift inputs with
  `Path("tools/eidos-find-probe/selection/FindInputReference.swift")`.
- Keep the matching `Aven_AvenKit.bundle` next to the executable. Reuse
  the same verified bundle if already staged. Verify the signature with
  `codesign --verify --strict` and record the executable and bundle digests
  before and after transfer.

In the [hidden Mac guest](../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop)
only, use an unlocked isolated session and disposable home and temporary
directories. Run `./FindInputReference --guest-input-reference`. Require
exit 0 and the five-scenario completion line. Keep the output with the run
receipt. Completion checks setup, routing, the previous Escape observations
and peer isolation. Inspect the recorded request sequence separately.

## Reading the trace

The probe observes the store's published query from before the Find command.
Each row lists the current store and editor values by synthetic label,
the UTF-16 selection and marked range, and **new** binding publications,
page requests and stops since the preceding row. Repeated writes of the
same value are significant. A request records its text label, direction
and the page API's `next` flag. A field edit, a binding publication and a
page request can occur at different times.

- `mounted`, `find-command` and `focused` separate mounting, synchronous
  command execution and editor setup with the initial query `sample`.
- Ordinary and marked Escape reproduce the [earlier control](../README.md#escape-during-appkit-composition--qui-543).
  The marked case appends `に` at offset six.
- A direct insertion replaces the seed with `direct`. The other cases
  replace it with marked `にほん` or `zhong`, then commit `日本` or `中`.
  The inline rows immediately follow AppKit calls. Drained rows follow
  the editor condition and three main queue turns.
- Each committed case posts Return and Shift+Return. The direct case
  repeats both with one extra key-down carrying the repeat flag. Key
  rows follow native event dispatch. The final sample follows 120 ms
  at rest. No observation extends beyond teardown.

The original `EscapeControl2` experiment on 31 December 2026 used main
`a3cfd503a83a29eeb315b8295dae404918f97a3d`. Its signed SHA-256 was
`ca035927dcd96eb44b25969346ab8e1571b8e29b664117de1de652495975f631`.
It counted a request before marked Escape without recording the text.
This probe on Aven base `5767f386bfa5e67a1123824867faac19e04e8b62`
separates those inputs. The reference link warned that Custos's SQLite
object targeted macOS 26.5 above the declared 14.0 minimum.

This fixture contains no shortcut monitor, Chromium page or Eidos host.
It cannot establish system IME candidate behavior, physical key-repeat
timing, browser dismissal, page focus or platform parity.

## Hidden guest result · 31 December 2026

All five scenarios completed. The signed executable SHA-256 was
`e9ccb4109a664797ad46c5a1f486088df5b65234188de3e5c11432c21999f759`.
The run receipt including the guest-copy retirement line had SHA-256
`1c50df34ef591e44105de641b701523e4ae4aaab9649b38938c30c970390a187`.

**The extra search during composition used the original query.** In all
three marked cases the editor contained preedit text while the store
republished `sample`. A separate initial request had already completed
during the Find command. No page request contained the draft or the
appended mark.

Here `start(x)` means `findText(x, forward: true, next: false)`.
`next(x)` sets both flags to true and `previous(x)` sets only `next` to true.
Each row records new calls in order within that step.

| Step | Published query values | Requests to the test page |
| --- | --- | --- |
| Mount each window | `sample` twice | None |
| Initial Find command | None | `start(sample)` |
| Focus settled | None | None |
| Append marked `に` or replace with `にほん` or `zhong` | `sample` once | `start(sample)` |
| Plain or marked Escape | None | None |
| Direct replacement | `sample`, `direct` | `start(sample)`, `start(direct)` |
| Commit `日本` or `中` | Committed text once | One start for that text |
| Return down on current query x | x three times | Three `start(x)`, then `next(x)` |
| Shift+Return down on x | x three times | Three `start(x)`, then `previous(x)` |

Each additional repeat key-down on `direct` produced the full corresponding
four-call sequence again. Key-up, drained and settled rows added no calls.
No case issued a stop. Escape preserved the plain selection or the appended
mark. Each commit left a collapsed caret at the end. Return selected the
whole committed query.

The [store's query observer](../../../platforms/macos/Sources/AvenKit/AvenStore.swift#L163)
calls Find on assignments while presented, including identical values.
The [submit action](../../../platforms/macos/Sources/AvenUI/PageFindBar.swift#L20-L23)
chooses direction from Shift. These measurements describe the standalone
SwiftUI fixture. They do not establish that repeated assignments are
necessary for navigation or should be reproduced by the shared adapter.
