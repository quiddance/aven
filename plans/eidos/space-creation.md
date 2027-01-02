# New Space form · QUI-770 and QUI-771

Use [ProfileEditor::mount_new_space](../../platforms/desktop/settings-view/src/profile_editor.rs)
for a new regular Space with an accessible regular profile or an inline
new profile. The caller supplies a fresh session and separate Space owner
callbacks for each opening. The owner keeps the ordered profile IDs and symbol private.
The existing [profile editor](profile-editor.md) shares its field, validation,
submission and cancellation handling with this inactive form.

## Presentation

The heading reads **New Space**. Both styles request initial focus on
**Name** and show **Cancel** and **Create**. Mac adds “A place for your tabs,
pins, and folders.” and a visible Name caption. Windows uses the name as
the field placeholder and accessible label. An invalid draft disables
Create. The Windows profile editor's optional icon guidance and saving
message do not apply here. The Mac card is capped at 460 by 620 points.
The form scrolls between a fixed heading and footer. It adds no motion.

The **Profile** choice lists the approved names in order, then **New
Profile…**. That option reveals a **Profile name** field. Mac adds
“Created together with this Space.” Switching back to an existing profile
keeps the committed inline name for reuse. The Space name field stays
mounted throughout. Hiding the inline field drops its uncommitted preedit.

## Delivery and validation

Use the v1 [frame and action contract](profile-editor.md#presentation-and-actions)
with `mode` restricted to `create` and an additional required `profiles`
object. The full frame must fit 64 KiB. The ordinary profile editor rejects
this extra field.

| Field in `profiles` | Value |
| --- | --- |
| `labels` | 1–256 nonblank names, each at most 4,096 UTF-8 bytes without controls. Duplicate names are allowed. |
| `selected` | Zero-based index into the labels. The label count selects inline creation. |
| `newName` | Raw inline draft, including empty, with the same bounds as `name`. |

The view calls `validate(revision, name, selected, new_name)` on initial
display, selection changes and each committed edit. Both names travel
together even when the inline field is hidden. The owner resolves the
index against the original ordered identities and checks authorization
and retry size before issuing a ticket. Only the ticket travels in a save
request. Visible text and the live choice must still match the
approved draft. Changed preedit in either field blocks submission from
both fields and the button. The form reads the live choice before checking
an edit or submitting, even when several events arrive together. A late edit
or Return from a hidden field cannot change the draft or submit the form.

The owner still checks draft bounds for the hidden inline name. If that
name exceeds the limits, select **New Profile…** again to correct it.
A valid new name can exceed the 4,096-byte choice limit. As with the
[Profiles picker](profile-picker.md), keep the native route available for
subsequent openings with an overlong label. Never truncate the name.

The view rejects edit frames before validation. A positive ticket for
the current draft enables Create and Return. Cancel or Escape discards
the draft. A failed submission can return a higher revision with the
two names, selection and platform-specific failure message. Each revision can emit
only one request. The owner must recheck access and the ticket before
proposing any creation.

## Evidence and limits

Reviewed Aven `9d481cfe` and `a436adb4` on 2 January 2027, including
[SpaceSettings.swift](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[SpaceProfilePicker.swift](../../platforms/macos/Sources/AvenUI/SpaceProfilePicker.swift),
[CreationSheet.swift](../../platforms/macos/Sources/AvenUI/CreationSheet.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h) and
[UI behavior](../../docs/UI_BEHAVIOR.md). The
[synthetic checks](../../platforms/desktop/settings-view/tests/profile_editor.rs)
cover focus requests, title and actions, validation, changed marked text,
duplicate names, inline draft retention, retry, cancellation, stale controls,
frame limits and edit refusal on both styles.

Leave the Mac zero-profile “Use Space name” path on the native surface.
The shared choice displays text only, including the ellipsis when the last
option is selected. The [preset option](space-icon-grid.md) adds Space icon selection.
Menu icons and dividers, private Spaces, VPN controls and moving tabs remain open. Native focus, assistive
technology, dialog integration and the composition limitations described
in the profile editor notes remain unverified. No live Space is created.

## Native controls · QUI-772

On 1 January 2027 UTC the [AppKit](../../tools/eidos-settings-probe/native/SpaceCreationHost.swift)
and [WinUI](../../tools/eidos-settings-probe/native/windows/SpaceCreationHost.cpp)
guests ran the same [scripted form](../../tools/eidos-settings-probe/src/space_creation.rs)
twice each. The fixture mounts the actual view. It accepts one sequence
of edits and proposals without a browser, account, profile or persistent store.

1. Start with an empty Space name, the first of two Work profiles selected,
   Create disabled and Cancel available. Mac also checks initial field focus.
2. Enter Atlas and choose the second Work entry. The fixture checks the
   selected index even though the names match.
3. Choose New Profile… and check that Create is disabled. Enter Studio,
   switch to the first Work entry and return. Verify both names.
4. Create once. Simulate failure and verify both fields, selection,
   platform message and button availability. Retained controls must be inert.
5. Cancel with the new button. Clear the view and reject extra actions.

To reproduce these historical results, build both recorded ARM64 revisions on the Mac against Eidos
`b27be02597a8a21a4121d8069963acea2cf392b8`. Import
[SpaceCreationProbe.h](../../tools/eidos-settings-probe/native/SpaceCreationProbe.h)
and link the matching backend and settings probe archive. Keep Swift
preconditions enabled. Run the signed Mac executable with
`--guest-space-creation` in a dedicated hidden VirtualMac with temporary
homes. Use the hidden Windows fixture with its normal watchdog and focus
guards. Each Windows run verified the 53 runtime files, font, license
and executable and confirmed process exit. Both guests retired test copies.

| Host | Aven revision | Archive SHA-256 | Executable SHA-256 |
| --- | --- | --- | --- |
| AppKit | `18941800` | `fb2ef63bc3d1ebd8905a7fe53441cb08124b9190cea0fe88b3fa8d0acca5212d` | `4722b2d267220475d0eaa9b68697e37133de1ec5daeb5170cfabedff439f4f0f` |
| WinUI | `2198abd2` | `d067c81c7f586afba4c539ebfda6859301c458077c4a15a3a6b166957a729ab7` | `ab9a9fe91a5c39af23ed2513818e401b3786b41f61439794cae44837e937c5a1` |

The first Windows run at `18941800` reached the watchdog deadline
(exit 124). The probe had looked up ordinary buttons by an explicit
automation property. Eidos supplies their captions through Button.Content.
The corrected probe also checks the automation peer names. Only the
Windows driver changed between the two revisions. Physical keyboard
input, popup tracking, composition, screen readers, pixel and motion
comparisons and live browser effects remain open.

## Native preset checks · QUI-791

On 2 January 2027 the Mac host built both ARM64 drivers with Eidos
`85be105919e6dbd590ebceedea246ba84f9fe7ea`. In each disposable guest,
the original form passed twice and the preset variant passed twice.
The new variant uses the [same script](../../tools/eidos-settings-probe/src/space_creation.rs)
with one extra validation between naming the Space and choosing a profile.

- On Mac, link the AvenIcon renderer, AvenKit catalog and SpaceSymbols
  presets. Include the AvenKit resource bundle. Use
  `--guest-space-creation-icons` in the hidden guest with clipboard and
  audio sharing disabled. Register all 84 templates and both chevrons.
- On Windows, stage the verified Aven font and license with the 53 WinUI
  runtime files. Use `--icons` with the same hidden window and process
  checks. The existing no-argument invocation exercises the original form.
- Open Choose Space icon with Circle selected. Verify the artwork,
  click Home, check selection, collapse and reject retired clicks.
  After the simulated failure, check the collapsed state, expand to
  verify Home again, collapse and cancel. The state appears in the
  AppKit accessibility value and WinUI HelpText. All copies in both
  guests and the temporary Windows transfer were retired.

| Host | Aven revision | Executable SHA-256 |
| --- | --- | --- |
| AppKit | `25e4abd2` | `d7d688940f85b665ccdb49c3b0cdce7bdd9240ce543f26aa10315674c2e4051d` |
| WinUI | `2892bc83` | `354f819626c5486174d5b6a98dbefa8d0bf66f754349b46731271ac4beb2cfb2` |

These runs exercise synthetic drafts without a browser or live workspace.
They do not establish input method handling, screen reader speech,
animation, exact layout or visual parity with main.

### Native toggle rerun

On 2 January 2027 UTC at Aven `de735ebe` with Eidos `cf2ad929`,
the isolated guests passed both forms twice each. The picker test
checks the Icons viewport, selection before and after one Home click,
dismissal, stale controls and restored choice. WinUI checks the native
toggle state and exactly one click. An interrupted transport during
the original Windows form was followed by a fresh idle and staging
check and two completed runs. Temporary guest and transfer copies were
retired. The [strict viewport comparisons](profile-icon-grid.md) still
differ from main.

| Host | Executable SHA-256 |
| --- | --- |
| AppKit | `a0095e1335f088e7390e4ca4b98aa2565f5a32164e34bc55c14ba021a59b0cfd` |
| WinUI | `46993bf25738026fbed2a6e62cd9bf47b77fa577f4dbfcac48bf5fe63c8e9660` |
