# Remove Provider confirmation · QUI-763

[ProviderRemoval](../../platforms/desktop/settings-view/src/confirmation.rs)
is an inactive Settings preview. After a request from the
[saved provider list](profile-controls.md), the owner resolves the row and
opens one confirmation with a fresh session. The owner keeps the profile,
provider identity, saved address and source generation. It must recheck that
the same record remains accessible before acting. The view never changes
the provider list or issues a search.

The frame follows the [shared removal dialog](profile-removal.md) envelope.
Supply a JSON object of at most 64 KiB with version 1, a matching canonical
uppercase UUID in `session`, `style` set to `mac` or `windows` and the display
`name` from the saved provider. Both platforms require a nonblank name of
at most 255 UTF-8 bytes without control characters. Extra keys, including
addresses and provider IDs, invalidate the frame.

The modal title and accessible name ask `Remove “Name”?` using the supplied
name. The explanation says that the saved address will be removed from this
profile’s command bar. Cancel receives the initial focus request. Remove
Provider is destructive and sends `1|SESSION|confirm`. Cancel or native
dismissal sends `1|SESSION|cancel`. Only the first decision counts.
Backdrop clicks do not close the dialog. Drop the handle to retire the
prompt silently on access loss, replacement or teardown. Both clients use
the shared dialog layout, scrolling and motion policy.

Reviewed Aven `9fc75e96` on 1 January 2027 UTC, including macOS
`SearchProviderSettings.swift`, Windows `SettingsWindow.h` in
`ConfirmSearchProviderRemoval`, and [UI behavior](../../docs/UI_BEHAVIOR.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/confirmation.rs)
cover both wordings, name bounds, the focus request, explicit confirmation,
cancellation, dismissal, replay and withdrawal. Native Return behavior,
focus restoration, screen readers, motion and visual parity remain unverified.
