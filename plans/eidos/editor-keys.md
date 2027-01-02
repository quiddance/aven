# Desktop editor keys · QUI-788

The inactive [shared form](../../platforms/desktop/settings-view/src/profile_editor.rs)
binds each opening’s panel to its own primary button and Cancel. Plain Return
requests Create Profile, Create or Save as appropriate when enabled. Escape
requests Cancel. The host routes these keys only while focus belongs to that
panel. WinUI buttons retain their own Return handling. The editor no longer
registers an Escape shortcut. A replacement frame binds new buttons, and a
consumed or retired frame cannot send another action.

The main input retains its initial focus request. Native editing and input
method composition take precedence. Each field requests nonrepeating
submission so a Mac key that just confirmed composition cannot also submit.
The form accepts only unmodified Return. Field Return still uses the existing
[submission checks](editor-composition.md), including the current profile
selection and both visible fields in New Space. In particular, Return in a
blank Mac pinned address field shows validation even though the Save button
is disabled. Clicking Cancel remains available during composition.

On Windows, the Settings profile name field applies the native 4,096 UTF-16
unit limit to typing and paste. The Space, inline profile, assigned profile,
folder and saved address inputs keep their existing native editing behavior.
The wire bounds and owner validation for programmatic values are unchanged.

## Evidence and limits

Reviewed 2 January 2027 UTC at Aven `9cfd3942`. The sources are the Mac
[profile form](../../platforms/macos/Sources/AvenUI/ProfileEditor.swift),
[creation sheet](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift)
and [pinned address field](../../platforms/macos/Sources/AvenUI/TabSidebar.swift)
and the Windows [Settings profile dialog](../../platforms/windows/WinUI/ProfileSettings.h)
and [Spaces Manager forms](../../platforms/windows/WinUI/SpacesManager.h).
Eidos `85be1059` documents the panel binding and input limit in
`docs/controls.md`. Its AppKit and WinUI hosts own focus eligibility and
event precedence. In particular, `backends/apple/FieldKeyRoute.swift` checks
the confirmation event for nonrepeating fields, and
`backends/windows/main.cpp` filters repeat and composition before submission.
An embedded AppKit host must forward Return, keypad Enter
and Escape to `handleKeyEvent` and respect its result.

[Focused tests](../../platforms/desktop/settings-view/tests/profile_editor.rs)
inspect the emitted panel and button IDs, dispatch the referenced actions
and exercise replacement, cancellation, composition and blank pin validation.
The native length command is emitted only on Windows. These checks do not
establish physical key delivery, native paste and undo, or input method
behavior in either host.
