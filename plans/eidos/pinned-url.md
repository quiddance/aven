# Edit Pinned Page · QUI-775

[ProfileEditor::mount_pinned_url](../../platforms/desktop/settings-view/src/profile_editor.rs)
previews **Edit Pinned Page → Edit…** for an authorized pin. A fresh opening
binds the owner to the original saved address, row and Space. The owner
must withdraw the form if that value changes elsewhere, the row disappears
or edit access ends. Keep the view revision only while the owner confirms the same
authority. An authority revision change retires the opening. This preview cannot navigate, write data or replace the
saved address with the current page.

## Presentation and submission

Use the [single-field contract](profile-editor.md#presentation-and-actions)
with `mode` set to `edit` and the raw saved address in `name`. A profile
list is invalid. Both styles request input focus, show **Edit Pinned Page**
above the field and provide **Cancel** and **Save**. The form is capped
at 350 logical units wide. It adds no animation.

| Style | Field | Invalid submission |
| --- | --- | --- |
| Mac | Name or URL | Blank text disables Save. Invalid attempts, including Return on blank text, show “Enter a valid browser address.” |
| Windows | Saved URL, with a visible header | An invalid attempt, including a blank one, shows “Enter a full address, such as https://example.com.” |

The owner validates the initial value and each committed edit. Save and
Return check the live draft against the committed value. A missing or zero
ticket keeps the draft open for correction. The message appears only after
a submission attempt. Changed marked text blocks submission and feedback.
Escape or Cancel discards the draft. Only a current positive save ticket
can request a change. The request contains no address.

Mac closes the sheet after a valid submission and rejects retry frames.
Windows can return the draft with a higher revision and `failed` set. This
uses the native fallback “The change was not applied. Please try again.”
and requests a new ticket. The preview has no channel for arbitrary host
error details.

## Evidence and limits

Reviewed Aven `e9f755ea` on 2 January 2027, including
[TabSidebar.swift](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h),
[DesktopSpacesManager.swift](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift),
[BrowserPresentation.swift](../../core/Sources/AvenCore/BrowserPresentation.swift)
and [UI behavior](../../docs/UI_BEHAVIOR.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/profile_editor.rs)
cover focus requests, labels, invalid submissions, changed marked text,
correction, Windows retry, cancellation and retirement. The shared input
cannot distinguish identical marked and committed text for a separate
button or detect composition reported as ordinary edits. Native focus,
composition, assistive technology and visual parity remain unverified.
