# QUI-596 · Selectable About version details

[VersionView](../../platforms/desktop/about-view/src/version.rs) adds an
inactive Eidos presentation to the [QUI-593 model](about-model.md). The
model remains independent of rendering. The crate now depends on Eidos.
No application uses the view. Surrounding artwork, title, links, feedback,
acknowledgments and window lifetime stay with the native owner.

## Current delivery and selection · Eidos #38

Mount the slot once on the UI thread. Use `present` for new or replaced
presentations, including changes to the owner or admission. Raising an
existing Windows window retains its current presentation. Call `clear`
on withdrawal and drop the view when closing. Replacing the slot creates
new control identities even when the versions are identical.

Mac uses separate selectable version and engine lines so the engine or
preview message keeps the secondary foreground. Copyright is independently
selectable. There is no dedicated Copy button or status on that host.
Windows uses one selectable three-line block, the Copy button, a separate
selectable status and selectable copyright. The Windows copyright stretches
across the panel with default leading text alignment. The version block uses
`center_text` for each line. Status retains block centering. On Mac,
all three selectable labels center each line.

`VersionView::mount(ui)` creates a slot. On Windows the keyed presentation
owns the [system service](https://github.com/quiddance/eidos/blob/a05d7fe4ac248bbb7b75df258b34cb55c494c232/crates/eidos/src/system.rs).
A click reserves the model's unique copy request and calls
`windows_select_all_and_copy` with the selectable version label. Only
that label's ID travels to WinUI. The intended operation leaves the full
block selected. A request that cannot start reports failure immediately.
Otherwise the view waits for the scoped result and ignores further clicks
while pending. Each accepted result updates status and requests a polite
announcement, including repeated results.

Replacement, withdrawal and disposal cancel outstanding work immediately,
even before a batched redraw retires the keyed controls. Undispatched work
is removed. Cancellation cannot undo a copy already performed by Windows.
The callback references its target weakly and checks the model's request
before changing status. There is no direct clipboard fallback.

Reviewed 31 December 2026 at Aven `12aa1675` with Eidos #36
`56a4c543bb3887393596c1018e66816ba7592576` and combined Eidos #38
`a05d7fe4ac248bbb7b75df258b34cb55c494c232` against the same host sources
below. Both pins passed six model tests and five runtime tests on the Mac. The #38 console checks operation 61 for line centering,
9 with kind 11 for selection copy, 10 for cancellation and 59 for polite
announcement. Mac tests exercise centered labels and immediate unsupported-service
failure for the synthetic Windows presentation. The Windows console uses
in-memory commands and synthetic replies to check exact target, cancellation
before dispatch, delayed and duplicate results, retries and teardown.
No host backend, native clipboard or production route participates.

The Windows ARM64 guest executed the cross-linked version test console
from Aven `48025b8a` twice on 31 December 2026. All five passed on
each run with `--test-threads=1`, exit zero and no filtered cases.
Console SHA-256 `72d06fa2cb8306273768b17cded61a8da5554b6f476b43c68cb2336f5a1776a9`.
Both guest stages and the host transfer were retired after process exit.
Native selection, clipboard contents and screen reader speech remain unverified.

## Historical delivery and selection · Eidos #34

At Aven `4873004d` the following limitations applied. Centering the version
block does not center its individual lines. Eidos #34 lacks the multiline
text alignment used by WinUI. The same limitation applies to wrapping
Mac labels. Each replacement uses an increasing key, even through clear
and identical reopen in a single batch.

A Windows click issues a `CopyDelivery` for the current presentation.
Repeated clicks while a reply is pending issue no additional request.
Before acting, the host must check its own admission and resolve
`delivery.text()` on the same UI thread. Discard an absent value.
Use only the current three-line version block. Call `complete` with the
actual outcome, including failure if the operation could not start.
Never infer success from a click. A missing reply leaves the request
pending until withdrawal. A stale or duplicate reply returns false and
has no visible effect. An accepted reply updates status and requests a
polite notification from the mounted button even when the message repeats.
The request holds a weak reference to the button's binding.

### Original integration requirement

[AppRelease.h](../../platforms/windows/WinUI/AppRelease.h) selects all of
the version block and copies its selection. [Eidos #34](https://github.com/quiddance/eidos/blob/c517dada13bb1dce1e5128dabfaad43dbf84378d/docs/controls.md)
supports user selection and Windows announcements. Its
[selection command](https://github.com/quiddance/eidos/blob/c517dada13bb1dce1e5128dabfaad43dbf84378d/docs/focus.md)
targets editors. Its clipboard service writes text directly and does not
select the label. Programmatic selection and copying from the selectable
label still require framework support. This slice leaves the delivery
boundary unconnected and tests it with synthetic responses only.

### Original evidence

Reviewed 31 December 2026 against Aven `b504fef1`, the Windows source
above, [AboutWindow.swift](../../platforms/macos/Sources/AvenUI/AboutWindow.swift),
[UI behavior](../../docs/UI_BEHAVIOR.md#about-aven-and-acknowledgments),
[design](../../DESIGN.md) and the linked Eidos pin. From the crate with
that clean sibling, the following checks passed on the Mac host.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```

Six model tests and [five Eidos runtime tests](https://github.com/quiddance/aven/blob/4873004d/platforms/desktop/about-view/tests/version.rs)
passed. The latter inspect selectable creation flags and secondary styling,
dispatch synthetic clicks, reject system-service commands and exercise
repeated outcomes, replacement inside a batch, clear, drop and root
destruction. Eidos emits announcement commands only on Windows. The Windows guest later passed both [console runs](component-check.md) on #34. Actual clipboard,
selection, assistive announcements, focus, keyboard routing and visual
layout remain unverified.

## Isolated native controls · QUI-600

Both hosts used the [same synthetic sequence](../../tools/eidos-settings-probe/README.md#about-version-controls--qui-600)
and Eidos #38 on 31 December 2026. [AppKit](../../tools/eidos-settings-probe/native/About.md)
and [WinUI](../../tools/eidos-settings-probe/native/windows/about.md)
each passed twice. They checked the selectable fields, platform-specific
alignment, replacement and clear. AppKit checked the secondary engine
color and rejected delivery after close. WinUI checked that the Copy
button was present and enabled and the status started empty. These
checks cover the version block. They do not exercise physical selection,
system copy, assistive software or the surrounding About window.
