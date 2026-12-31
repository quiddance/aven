# QUI-596 · Selectable About version details

[VersionView](../../platforms/desktop/about-view/src/version.rs) adds an
inactive Eidos presentation to the [QUI-593 model](about-model.md). The
model remains independent of rendering. The crate now depends on Eidos.
No application uses the view. Surrounding artwork, title, links, feedback,
acknowledgments and window lifetime stay with the native owner.

## Delivery and selection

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
across the panel with default leading text alignment. Centering the version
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

## Open integration requirement

[AppRelease.h](../../platforms/windows/WinUI/AppRelease.h) selects all of
the version block and copies its selection. [Eidos #34](https://github.com/quiddance/eidos/blob/c517dada13bb1dce1e5128dabfaad43dbf84378d/docs/controls.md)
supports user selection and Windows announcements. Its
[selection command](https://github.com/quiddance/eidos/blob/c517dada13bb1dce1e5128dabfaad43dbf84378d/docs/focus.md)
targets editors. Its clipboard service writes text directly and does not
select the label. Programmatic selection and copying from the selectable
label still require framework support. This slice leaves the delivery
boundary unconnected and tests it with synthetic responses only.

## Evidence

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

Six model tests and [five Eidos runtime tests](../../platforms/desktop/about-view/tests/version.rs)
passed. The latter inspect selectable creation flags and secondary styling,
dispatch synthetic clicks, reject system-service commands and exercise
repeated outcomes, replacement inside a batch, clear, drop and root
destruction. Eidos emits announcement commands only on Windows. The
Windows-specific assertion was cross-compiled only. Actual clipboard,
selection, assistive announcements, focus, keyboard routing and visual
layout remain unverified.
