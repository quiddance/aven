# QUI-652 · Command backdrop in the page probe

On 31 December 2026 UTC, reviewed Aven `4fdcafd1`, the
[dismissal contract](command-dismiss.md), the [page layers](page-overlays.md)
and Eidos `0dd8a6d` [scrim API](https://github.com/quiddance/eidos/blob/0dd8a6d/crates/eidos/src/overlay.rs).
Only [the new probe factory](../../tools/eidos-settings-probe/native/PageSlotProbe.h)
`aven_command_overlay_probe_create` opts into
[the command overlay mount](../../platforms/desktop/desktop-view/src/host.rs).
Platform 1 chooses Mac and 2 chooses Windows. Existing mounts keep their behavior.

While commands are present, the [page stack](../../platforms/desktop/desktop-view/src/page.rs)
places a transparent Eidos pointer shield over the page and Find and below
command results. It leaves the toolbar and sidebar outside the covered area.
Eidos #56 requests dismissal on Mac primary click or Windows press.
The latter is early. At Aven main `f7c1719f`, the
[Windows command bar](../../platforms/windows/WinUI/CommandBar.h)
consumes the press and dismisses on release. The Eidos team received
the correction for QUI-652 before any WinUI activation. The experimental
runner now pins [Eidos #57](https://github.com/quiddance/eidos/pull/57)
at `0c9a656db53e61fd8a120dc061ad51c0e4eb6713`, which dismisses on
matching release and cancels an outstanding press on capture loss.
The AppKit path is unchanged. Native WinUI delivery still needs testing.
The [opening](../../platforms/desktop/desktop-view/src/commands.rs) retains
the same shield through result refreshes and emits only once. The event
uses kind `dismiss`, the live window, Space and desktop revision, and
`1|SESSION|OPENING|REVISION` with the current command revision.
The owner must remove the opening in a subsequent frame. Until then the
shield remains. A refused dismissal requiring a retry needs a fresh opening.
An old callback cannot dismiss a replacement even if the session UUID repeats.

[Headless tests](../../platforms/desktop/desktop-view/tests/support/overlays.rs)
cover both placements, resize, layer order, retained Find, command input,
single delivery, refresh, closure, reopening and stale events. All 25 desktop
tests and 37 [probe host tests](../../tools/eidos-settings-probe/tests/host.rs)
passed offline. Scoped rustfmt and Clippy passed. Disposable target size was
320 MiB. Native pointer delivery and hit testing remain unverified. The
shield handles pointer input only. Keyboard and accessible dismissal need
separate panel or host controls before activation. No shipping route changed.
