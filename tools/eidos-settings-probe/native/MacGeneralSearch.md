# QUI-647 · From Settings search to the General pane

[MacSettingsCommand.swift](MacSettingsCommand.swift) extends the
[disposable Settings command exercise](MacSettingsCommand.md). It retains
the protected local editor, Escape, Profiles selection, manual scroll,
Back and retirement checks. The build and guest isolation instructions
there also apply here. The host links the actual debug SwiftPM bridge
product with testing enabled, including its AvenCore objects.

## Additional journey

1. Select Links with the navigation owner. Invoke the local Search Settings…
   menu item, edit the native field and require one Tab switcher suggestion
   in General. Down and Return must select row zero. Close the transient
   editor, keep the local filter untouched and restore pane focus.
2. Mount the 480 × 300 Eidos General scroll with three independent Swift
   sessions for Startup, Sidebar and address bar, and Tab switcher. Send
   opcode 1, the common little-endian UInt64 revision and the three actual
   JSON frames separated by LF with no trailing separator. The synthetic
   store is an in-memory Workspace. The Mac quit-warning input is fixed on.
3. Check the three laid-out headings in order. The test-only 500-point spacer
   places Tab switcher below the initial viewport. Pass the mounted titles
   through the demand owner's completeLayout. Deliver opcode 2 with the same
   revision and the authorized index 2 once. Reject a second completion.
   Require the whole heading inside the viewport with pane focus unchanged.
4. Separately scroll to the View menu below the heading. Dispatch its Gallery
   item's selector to its own target. Require a single exact event for the
   switcher session. Resolve against the same Mac source and revision,
   reject replay and apply only the validated layout change through
   Workspace.updateBrowserPreferences. Refresh all groups at revision two.
   Check all menu and switch values and retry the obsolete target and event.
5. Reopen search and use the native Back button to return to Links. Retire
   all three owners and remove the empty pane. No additional intent is valid.

## Provenance and limits

Reviewed 1 January 2027 against Aven `80902854`, the shared pane and
[factory](GeneralPaneProbe.h) at `9945d4e2`, and Eidos #53
`677b43421431fb3484bc84537938eb72dab2ed70`. The exercise uses synthetic
local key events, target dispatch and an isolated window. It does not
validate production routing, persistence, global shortcuts, physical
input, VoiceOver or the complete General layout.

## Verification · 1 January 2027

Two launches passed all prior and additional checks in a hidden macOS
26.6.2 aven-test session with separate temporary homes, no shared clipboard,
graphics or audio. The guest copy and transfer were retired and the guest
stopped. SHA-256 receipts identify the additional journey even though the
original PASS line is unchanged.

| Artifact | SHA-256 |
| --- | --- |
| MacSettingsCommand.swift | `cffbd91fc232d6268aaefb33ed2db986a76bb0ca514210410ec860760ff49212` |
| GeneralPaneProbe.h | `5b0dbeac2d4ae90c19584018f75f38b5cac7b13f68075aad6b89187eef91154b` |
| libaven_settings_probe.a | `e9dc7489f513878dec951cbe2c92297cd4275ad144cf5660009e5ab41940d61d` |
| Signed MacSettingsCommand | `8c51c7ac69b6174d1cbc12fded3c134d11cacd0098974be19fc0909d535fe7d9` |
