# QUI-510 Find surface experiment

This isolated crate exercises the [desktop migration decision](../../plans/eidos-desktop.md)
with synthetic data. It does not change Aven builds or dependency pins.
Both hosting experiments can call `eidos_app_create` for the same surface.
The reusable `find_view` takes the surface's single snapshot receiver.
Each host owns and destroys its root on its UI thread.

## Reproduce offline

Place a clean checkout of [Eidos #22](https://github.com/quiddance/eidos/pull/22)
beside the Aven worktree as `eidos`. The lockfile covers registry dependencies.
Both Find manifests need a sibling exposing `integer-format` during Cargo
resolution, even when grouping is disabled. Older revisions below document
earlier experiments. Use #22 and matching native headers for current builds.
From this directory with dependencies cached, run

```sh
set -e
test "$(git -C ../../../eidos rev-parse HEAD)" = 7fc24b92ad237326e1a0b33d902c48df57fe4ee2
test -z "$(git -C ../../../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/../../.local/find-target"
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
```

The [presentation experiment](presentation/README.md) adds an independent
factory for native controls. The default factory still builds the original row.
The optional [Mac template comparison](geometry/README.md#mac-template-comparison)
used Eidos #16 and needs matching Swift and Rust flags in a separate build slot.

## Native button feedback

The presented buttons originally used [Eidos #18](https://github.com/quiddance/eidos/pull/18).
Use the sibling above and rebuild native hosts and headers
from the same revision. From this crate run

```sh
cargo test --offline --locked --features apple-submit-selection,button-feedback
cargo build --offline --locked --lib --target aarch64-apple-darwin --features apple-submit-selection,button-feedback
cargo build --offline --locked --lib --target aarch64-pc-windows-msvc --features apple-submit-selection,button-feedback
```

The optional `button-feedback` binding applies to Previous, Next and Close.
Both platforms use radius 8 and 14% primary color for press. AppKit takes
8% label color for hover and eases out over 140 ms unless Reduce Motion is on.
These follow [Mac SidebarHover and AvenButtonStyle](../../platforms/macos/Sources/AvenUI/SidebarStyle.swift#L41-L85).
WinUI takes the [header brush](presentation/WindowsInput.md#feedback-and-color)
at 12% and leaves transitions to the native template. The Rust tests cover
the encoded colors, assignment and opt-in scope. Quantization to 8-bit alpha,
corner rendering, high contrast, disabled states, tracking and animation
need separate native evidence. No app feature or dependency pin changes.

## Synthetic protocol

Send a UTF-8 JSON snapshot via `eidos_ui_snapshot`. For example,

```json
{"count":"1 of 2","previous":false,"next":true,"close":true,"replace_query":"sample"}
```

For QUI-548 (31 December 2026), opt into `localized-counts` on this crate or
the [combined archive](combined/README.md). With Eidos #22 the shared
[formatter call](src/lib.rs#L48-L68) follows the English
[Mac count and accessibility label](../../platforms/macos/Sources/AvenUI/PageFindBar.swift#L24-L32).
For example, `"count":{"locale":"en-US","current":1234,"total":5000}`
produces “1,234 of 5,000” and “Match 1,234 of 5,000”. Omit `spoken_count`
entirely for this form. Only `en-US` and signed 64-bit integers satisfying
`1 ≤ current ≤ total` or both zero are accepted. String counts keep the
host's formatting and optional spoken label. Use `"count":""` to hide it.
The Windows fixture continues to send strings.

The optional `help` object supplies complete localized tooltips for
`previous`, `next` and `close`. Send current strings on each snapshot,
including after a shortcut change. A sample partial override is
`"help":{"next":"次へ ⌘J"}`. An omitted object, omitted key or null
button value restores that button's original default (the bare title
in the presented surface and no tooltip in the plain one). An empty
string clears the tooltip. Embedded NUL rejects the entire snapshot.

Follow the existing [Mac shortcut help](../../platforms/macos/Sources/AvenUI/PageFindBar.swift#L35-L53)
for all three buttons. [Windows](../../platforms/windows/WinUI/PageFindBar.h#L137-L142)
uses [button hints](../../platforms/windows/WinUI/TitleBar.h#L23-L49)
for the arrows and keeps the bare Close title. Hosts own formatting.
[The synthetic test](src/help_tests.rs) checks retained button identities,
names and dynamic Eidos commands with sibling Eidos #17 `b25384ab`.
Its AppKit backend also sets accessibility help. WinUI sets the tooltip
independently of the accelerator label.

With [Eidos #19](https://github.com/quiddance/eidos/pull/19) at `8a215e3765edc891d9aa940d61c5ac086b488829`,
run `cargo test --locked --offline --features windows-accelerator` to
exercise Windows UI Automation metadata on the presented surface. The host
supplies complete [shortcut labels](../../platforms/windows/WinUI/TitleBar.h#L23-L49)
for the query and arrows on each snapshot. For example,

```json
{"count":"","previous":false,"next":false,"close":true,"accelerator":{"query":"Ctrl+F","previous":"Ctrl+Shift+G","next":"Ctrl+G"}}
```

Omitting the object, omitting a key or supplying an empty string clears
the corresponding metadata. Close has no accelerator. Embedded NUL rejects
the whole snapshot even with the feature off. The plain surface and default
build emit no accelerator commands. This feature registers no shortcuts.
The Rust checks cover command output only. Native hover, UI Automation
readback and live host subscriptions require separate checks.

The host supplies display text and all three button enablement flags.
Omit `replace_query` or use null to preserve the draft during unrelated updates.
The optional `shown` flag defaults to true. Set it to false to hide the row
without removing the controls. An empty count hides its label. The optional
`select_all` flag defaults to false. Pass true only on the snapshot requesting
focus and selection, including a repeated keyboard command. The
[selection check](selection/FindSelection.swift) exercises this in a guest window.
Only replace the query outside composition. No programmatic replacement emits an edit.
The host owns routing, command eligibility and search semantics.

Drain updates after each event or snapshot. Copy intent bytes before releasing the
batch. Deliver later on the owning loop. The field `find.query` emits
`{"edit":"sample"}` on committed changes and a separate
`{"submit":{"shift":true,"control":false,"alt":false,"command":false}}`
for Shift+Return. Buttons emit an action carrying their exact ID, for example
`{"action":"find.next"}`. Other button IDs are `find.previous` and `find.close`.
The count uses `find.count`.

A serialized edit can exceed Eidos's 1 MiB message limit, including from JSON
escaping. The probe attempts `{"error":"edit-undelivered"}` on rejection.
It also disables both arrows and suppresses submit immediately. Editing and
host-enabled Close remain available. Count updates cannot clear the block.
Only a later committed edit accepted for queuing or an authoritative
`replace_query` restores navigation, subject to the latest host flags.
The host must independently guard browser shortcuts and any pending work.
[FindAction](../../core/Sources/AvenCore/BrowserCommands.swift#L262-L269)
still owns stop versus search. The probe has no search or matching policy.

On Windows the presented surface uses six grid columns. When a popup
owns the border, pass its actual outer width in DIP as `outer_width` on
every snapshot, including after resize. Resize the Eidos viewport to the
available inner size. The outer width selects the existing compact spacing
below 250 DIP. When omitted, the viewport width selects the spacing.
The width must be finite and positive if provided.

## Delayed host actions · QUI-511

Use a separate root per window. Give every binding of the root to a document
and open Find session a new, strictly increasing positive 64-bit integer
`generation`. Use an integer codec that preserves all 64 bits. Start scoped
hosts with a complete snapshot, for example

```json
{"generation":1,"replace_query":"","count":"","previous":false,"next":false,"close":true}
```

Keep the generation on every refresh. When changing it, supply the new
document's query explicitly, even if empty. First binding also requires the
query. A malformed, missing or older generation after binding rejects the
entire snapshot before the editor changes. Never wrap or reuse a generation.
The original unscoped fixture remains available for hosts that never bind.

The Rust view copies the generation into the top level of edits, submits,
button actions and delivery errors **when emitting them**. For instance,
`{"action":"find.next","generation":1}` may be delivered after switching
to generation 2. The receiving host must match both the originating root and
its current active generation before dispatch. Retire the binding immediately
on dismissal, navigation, tab change or shutdown, including a hidden retained
row. Reject unscoped deliveries in a scoped host. If binding fails, keep the
destination inactive until a complete snapshot succeeds. Do not route by the
window or tab focused at delivery time.

### Optional query revisions

For delayed navigation within a generation, include a positive 64-bit
`query_revision` alongside `generation` and `replace_query` on first binding.
Hosts omitting this field throughout keep their existing payloads.
Once enabled, keep the tag on every snapshot. Echo the current revision
on display updates. Advance it strictly on replacement within the same
generation. A newer generation may restart at 1 with an explicit seed.

Each committed edit advances the revision before sending, even if rejected.
Edits, delivery errors, submits and arrow actions include the revision at
emission. For example, starting at revision 1, a rejected edit emits
`{"generation":1,"query_revision":2,"error":"edit-undelivered"}` if possible.
Close carries only the generation because it remains valid across edits.
At the maximum revision a further edit fails closed without wrapping.
Treat an error at that limit as invalidating the current revision, even
if repeated. Rebind under a newer generation to recover.

On the owning loop, ingest edits and failures before dispatching deferred
navigation. Discard queued navigation unless its root and generation remain
active and its revision matches the latest successfully applied query with
no pending or failed edit. Invalidate older work on replacement. Omitted
tags cannot protect legacy hosts from already queued same-session work.
[Eidos #16](https://github.com/quiddance/eidos/blob/51130b8ad168589a6e1099be2fe72863c9c02ab7/crates/eidos/src/embedding.rs#L14-L36)
acknowledges queueing only. Neither a tag nor a successful send detects
a lost message, guarantees delivery on shutdown or retracts dispatched
work. Native hosts have yet to adopt or qualify these tags.

[ABI tests](src/generation_tests.rs) cover independent roots, delayed batches,
hidden edits, teardown, oversize edits and invalid transitions. The
[native checks](native/README.md#queued-actions-across-documents) exercise
actual deferred host callbacks. This contract starts when Rust receives an
event. Native input still in flight before that point, IME composition during
rebinding and Chromium completion callbacks need separate browser checks.

## Limits

[Headless tests](tests/surface.rs) use the public Eidos ABI and inspect real Rust
controls. They do not exercise native hosts, operating system IMEs or Chromium.
Compared with [macOS](../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
and [Windows](../../platforms/windows/WinUI/PageFindBar.h), the provisional row
uses text buttons, a persistent count node and synthetic English labels.
Appearance, layout, focus return, native shortcuts, announcements, timing,
accessibility peers and the browser journey remain unverified.

## Host comparison

The 30 December 2026 experiment uses the Aven sources linked above at `3ddb50ab`,
the [Find behavior](../../docs/UI_BEHAVIOR.md#L1517) and the
[upstream host contract](https://github.com/quiddance/eidos/blob/7fc24b92ad237326e1a0b33d902c48df57fe4ee2/include/eidos_ui.h).
It isolates the shared editor transaction before either browser hosts it.
Keep the two process models on the same Rust surface. Build on the Mac host with
Rust 1.96.0, using the checked inputs and target directory above.

```sh
cargo build --locked --offline --lib --target aarch64-apple-darwin
cargo build --locked --offline --lib --target aarch64-pc-windows-msvc
```

The static libraries export the default factory for an isolated process. In Aven
the existing Folio integration already supplies a runtime. Use a distinct
factory and the same Eidos revision for all surfaces before linking them together.
Do not load the experiment alongside the current Folio library.

Eidos confirmed that a focus request alone cannot select all text in an
already focused field. [Eidos draft #5](https://github.com/quiddance/eidos/pull/5) covers that operation
and hiding a retained control without losing its state. Test both with native
input. Aven still owns the destination window, Chromium startup and returning
focus to the correct page. A standalone host needs separate evidence for native
page stacking and dispatcher shutdown. See the [host inventory](../../plans/eidos/desktop-hosts.md).

## AppKit selection check · QUI-543

Build the [native AppKit host](native/README.md) first. From the Aven root
with the same paths, compile the separate test executable on macOS.

```sh
out="$PWD/.local/mac-native"
lib="$PWD/.local/find-target/aarch64-apple-darwin/debug/libaven_find_probe.a"
xcrun swiftc -Onone -target arm64-apple-macosx13.0 \
  -module-cache-path "$out/cache" -I "$out" \
  tools/eidos-find-probe/selection/FindSelection.swift \
  "$out/libEidosHost.a" "$lib" -framework AppKit -o "$out/FindSelection"
```

Run `./FindSelection --guest-selection` **only in the isolated hidden guest**.
It activates its own window there. Require exit 0 and the success line.
The field must retain its identity across hide and reveal. A queued selection
must never take focus from the neighboring field after hiding or closing.
The check uses AppKit marked text directly. Exercise real input methods and
assistive technologies separately.

On 30 December 2026 in the hidden macOS 26.6.2 guest, two initial inspections
failed because they searched for views in a tree exposing text field cells.
Traversal from the window with exact cell or view identity found the query
once when visible, zero times while hidden and once after reveal. The
neighboring field remained present. Both controls carried their expected IDs,
but neither exposed cell reported an ID in this traversal. External automation
and screen reader output remain unverified. Unicode reselection, marked text
and focus cancellation passed. The original two-root AppKit consumer also
passed unchanged against draft #5.

## Native editing and modifier checks · QUI-543

Use the [presented factory](presentation/README.md) and the same build
inputs as the selection check. Compile [FindKeyboard](selection/FindKeyboard.swift)
from the Aven root on the Mac host.

```sh
out="$PWD/.local/mac-native"
lib="$PWD/.local/find-target/aarch64-apple-darwin/debug/libaven_find_probe.a"
xcrun swiftc -Onone -target arm64-apple-macosx13.0 \
  -module-cache-path "$out/cache" -I "$out" \
  tools/eidos-find-probe/selection/FindKeyboard.swift \
  "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/FindKeyboard"
```

Stage the signed executable, [icon font](../../assets/icons/AvenIcons.ttf)
and [license](../../assets/icons/LICENSE) together in the hidden Mac guest.
Run `./FindKeyboard --guest-keyboard` there only. Require exit 0 and the
success line. The process activates two synthetic windows and posts events
only to its own AppKit queue. It does not drive the browser.

On 31 December 2026 at Aven base `63ae8aa2` and Eidos #12 `011da894` the
guest delivered exactly one deferred submit for each Return and Shift+Return,
including after remount. Each carried the active generation and expected
modifier flags. A count change left the editor's marked text and selection
intact. Explicit commits of Japanese and Chinese text each produced one edit.
The second window retained its own query and received no intent.

A separate hidden Windows ARM64 diagnostic extended a temporary copy of
[the two-root consumer](native/find_host.cpp). After binding generations
7 and 17 it changed the first TextBox's text to `東京駅` outside a snapshot.
Updating count and availability before dispatch preserved the editor and draft.
One deferred edit arrived with generation 7. After disposing the first root,
setting `中文查询` in the sibling delivered one edit with generation 17.
Neither snapshot echoed an edit. This exercises the native change callback.
It does not exercise a physical key or the Windows composition manager.

### Mac keyboard check with registered templates

For QUI-543, use the [Mac template comparison](geometry/README.md#mac-template-comparison)
inputs from 31 December 2026, including Eidos #16 `51130b8a` and Rust
`apple-templates`. The default keyboard check above still uses the icon font.
For the template variant, use the comparison's Python link step with these changes.

1. Set `exe = out / "FindKeyboardTemplates"`. Copy the unmodified keyboard
   source to a fresh `main.swift` in that isolated output directory with
   `shutil.copyfile(src.parent / "selection/FindKeyboard.swift", out / "main.swift")`.
   Swift requires this filename for top-level statements in a multi-file build.
2. Remove `"-parse-as-library"` and replace the two inputs `FindCandidate.swift`
   and `FindInk.swift` with `out / "main.swift"`. Keep `FindTemplates.swift`,
   `AVEN_FIND_APPLE_TEMPLATES`, Aven's icon renderer, catalog objects and the
   signature check.
3. Stage the executable with `Aven_AvenKit.bundle`, the font and license.
   In the hidden guest only, run `./FindKeyboardTemplates --guest-keyboard`.
   Require exit 0 and both success lines.

The two composition cases check Find's inherited selection foreground on initial
selection and during marked text across a count update. After the commit,
a plain field must receive the same editor with its native selection color.
An empty Find snapshot must reclaim the editor with a collapsed selection
and release it without leaking the Find color or emitting an edit.
The inactive window must retain its query. This exercises AppKit's field
editor and synthetic composition. System input methods still need separate
verification.

On 31 December 2026 the hidden Mac guest passed both checks on Aven base
`f0178fe5` with Eidos #16. The signed executable had SHA-256
`72401cf89d69bfad1d5aeb62dc46dbcb3151beefd96305338056e09309fbe321`.
Both generations passed Return, Shift+Return, composition and peer isolation.
The same editor restored its native selection foreground after leaving Find
and inherited the query color on return. The guest was stopped after the run.

### Escape during AppKit composition · QUI-543

On 31 December 2026 the first [keyboard probe](selection/FindKeyboard.swift#L159)
at Aven base `022034f4` and Eidos #16 `51130b8a` failed in the hidden guest.
The executable with SHA-256
`7d84d4141e705ffd7ebf14696649983095bfed516d3d48fbc08736769b4a42a6`
assumed Escape would cancel synthetic marked text. The editor kept focus
and the mark, with zero intents. The ordinary query remained selected.

A separate control mounted the unchanged [SwiftUI Find bar](../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
from main `a3cfd503` with the disposable [reference fixture](geometry/FindReference.swift).
An initial control timed out waiting for focus before dispatch. The second
control (`EscapeControl2`, SHA-256
`ca035927dcd96eb44b25969346ab8e1571b8e29b664117de1de652495975f631`)
staged the peer first and requested Find through `store.performCommand(.find)`
after the target window became key. It posted the same Escape down and up
to AppKit without the browser shortcut monitor. Both editors kept focus
and the store query stayed `sample`. These are the measured UTF-16 ranges.

| Setup | Editor text after Escape | Selection | Marked range |
| --- | --- | --- | --- |
| Ordinary | `sample` | {0, 6} | none |
| Append marked `に` at index 6 | `sampleに` | {7, 0} | {6, 1} |

Use the template recipe above with a fresh `FindKeyboardEscape` executable.
Run `./FindKeyboardEscape --guest-keyboard` in the isolated guest. Require
both rows, one key pair per target, unchanged field identity and focus, zero
intents and an unaffected peer. The Eidos check observes emitted intents
instead of a store binding. Require both success lines and exit zero.

[AvenWindow](../../platforms/macos/Sources/AvenUI/AvenWindow.swift#L1182-L1207)
passes marked Escape through and otherwise offers a fresh dismissal binding
to [AvenStore](../../platforms/macos/Sources/AvenKit/AvenStore.swift#L659-L682).
The standalone host has no browser shortcut monitor, store or page.
[EidosHost](https://github.com/quiddance/eidos/blob/51130b8ad168589a6e1099be2fe72863c9c02ab7/backends/apple/EidosHost.swift#L1775-L1802)
handles submit and leaves Escape to AppKit for this field. Synthetic
`setMarkedText` exercises the field editor without installing an input
method or creating a candidate panel. This does not establish how a real
input method handles candidate cancellation.
Browser dismissal and page focus remain separate checks.

The isolated Eidos #16 run passed both rows on 31 December 2026. The
signed executable had SHA-256
`73238902dbbc890d515c1e4e1234590126fbf165449e818f68492e15890e54a3`.
Neither Escape emitted an intent. In the reference fixture one Find
request appeared during marked text setup before Escape. This control
establishes the editor state only. The request timing and the delivery of
committed text to a browser still need a separate comparison.

### AppKit Return and repeat · QUI-543

Use the registered template keyboard recipe above. On Aven base
`3daecf04` and Eidos #16 the signed ARM64 host build had SHA-256
`149045662f15bdf927924818ef3029d1d1c376a40f7eb77949f627eca23e951b`.
The 31 December 2026 hidden guest receipt `run-149045662f15bd.log`
including the guest-copy retirement line had SHA-256
`a605f07a9a9c261199ecaa7847cf1741c03d4c1e5dea0b3521dd025c08b5621d`.
All 28 phases and both completion checks passed. The 15 down events
including repeats and the fresh Return after release each delivered one
scoped submit. Neither releases nor the final wait added intents. The
seed selection remained `{0, 6}`. After commit, Return and Shift+Return
kept the end caret at `{2, 0}` for Japanese, `{1, 0}` for Chinese and
`{6, 0}` for direct input, including both held sequences. Plain and
marked Escape retained the previously observed ranges with zero intents.

[FindKeyboard](selection/FindKeyboard.swift#L265-L369) uses generations 2
and 3 for the Japanese and Chinese marked replacements, then 6 for direct
replacement. Keep both initial key pairs on the seed in the marked cases.
Require no preedit intent, exactly one scoped edit per commit and a
collapsed end caret. On each committed query post Return and Shift+Return.
On `direct` also hold each key for one repeat and issue a new Return
after releasing Shift+Return. Each printed phase is a zero-based event
index. The last phase is key-up and the middle phase of a held key is
the repeated down. Drain after each event to attribute the intents.
Require exactly one scoped submit per down with the correct modifiers,
none on release, preserved selection, focus and text, and no late intent
after 120 ms or activity in the peer. Expect 28 phase rows, 15 submits
and both existing completion lines.

[EidosHost](https://github.com/quiddance/eidos/blob/51130b8ad168589a6e1099be2fe72863c9c02ab7/backends/apple/EidosHost.swift#L1775-L1794)
handles Return without a repeat guard or explicit selection command.
The [SwiftUI reference](selection/input-reference.md#hidden-guest-result--31-december-2026)
selected the entire query on Return and issued three fresh searches before
each directional request. Compare the observed ranges separately. The preserved
end caret is a verified selection difference from the reference. A submit
intent alone cannot prove page calls, and the host fixture does not recreate
SwiftUI binding writes. Per-event drains differ from the reference's queued
burst. Neither probe measures physical repeat timing or a system IME.

### Opt-in Mac selection on submit · QUI-543

Keep the earlier #13 and #16 recipes for reproduction. For the selection
comparison on Aven base `6a2a599e`, use a clean sibling checkout of
[Eidos #17](https://github.com/quiddance/eidos/blob/b25384ab0e3d75af01814d74b1f19e0de76962c7/backends/apple/EidosHost.swift#L1775-L1814)
at `b25384ab0e3d75af01814d74b1f19e0de76962c7`. Rebuild both the Swift
backend and Rust archive from this revision in the registered template
recipe above. Substitute `--features apple-submit-selection` for
`--features apple-templates` in the offline Cargo commands. This includes
the templates and opts only the Mac query into selection on submit.
Add `"-D", "AVEN_FIND_SELECT_ALL_ON_SUBMIT"` to the Swift link arguments
alongside the template define. Name the executable `FindKeyboardSubmit`
and run `./FindKeyboardSubmit --guest-keyboard` only in the hidden guest
with the same bundle, font and license. The signed host build on
31 December 2026 had SHA-256
`a47a22946acc27fc6f8a2460bc586996006575ed60a72bb304d5a810f9a1d39d`.

Require the original 28 phases and 15 scoped submits. Keep the collapsed
end caret after each edit. On successful Return, Shift+Return, repeat and
release, require the full UTF-16 selection and retained editor. The expected
ranges are `{0, 6}` on the seed and direct input, `{0, 2}` on Japanese
and `{0, 1}` on Chinese. A separate generation 7 verifies one more
submit. Immediately after native key-down dispatch, before intent delivery,
the query must already be selected. Transfer that field editor to an
ordinary field with a caret at offset three. After the callback and release
require the new owner, text and caret to survive. Require the handoff
success line, both prior completion lines and exit zero. This checks one
delayed handoff without applying any selection from the host callback.
It leaves real IME, browser routing and page request counts open.

The 31 December 2026 isolated guest run passed all 28 phases and the
additional handoff. The earlier end-caret discrepancy was absent with #17
enabled. The plain field kept its caret and focus after delayed delivery.
The receipt including guest retirement had SHA-256
`cafddf269deb6936a47bff0324432a627fb1932c3eae5fc14583138d1436738b`.
The default build and production dependency remain unchanged.

### Open input checks

Compare the real Japanese and Chinese input methods, candidate acceptance
and cancellation, Escape, focus recovery and shortcuts in both browsers.
Use an exclusive Windows guest for keyboard tests. The existing
[WinUI bar](../../platforms/windows/WinUI/PageFindBar.h) handles Enter
without an explicit repeat guard. [Eidos #13](https://github.com/quiddance/eidos/blob/c4344fbdeff5697b25dbb7041574ff8ac2db67b7/backends/windows/main.cpp#L723-L749)
suppresses held-key repeats. The Eidos team confirmed no current per-field
opt-in. Compare held Return and Shift+Return, including while confirming
composition, then release and press again. Confirm reference behavior before
requesting a new option. No repeat behavior has been changed.
