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
2. Mount the 480 × 300 Eidos General scroll with six independent Swift
   sessions for Startup, Default browser, Sidebar and address bar,
   Tab switcher, Web transparency and Updates. Send
   opcode 1, the common little-endian UInt64 revision and the six actual
   JSON frames separated by LF with no trailing separator. The synthetic
   store is an in-memory Workspace. The Mac quit-warning input is fixed on.
3. Check the six laid-out headings in order. The test-only 500-point spacer
   places Tab switcher below the initial viewport. Pass the mounted titles
   through the demand owner's completeLayout. Deliver opcode 2 with the same
   revision and the authorized index 3 once. Reject a second completion.
   Require the whole heading inside the viewport with pane focus unchanged.
4. Separately scroll to the View menu below the heading. Dispatch its Gallery
   item's selector to its own target. Require a single exact event for the
   switcher session. Resolve against the same Mac source and revision,
   reject replay and apply only the validated layout change through
   Workspace.updateBrowserPreferences. Refresh all groups at revision two.
   Check all menu and switch values and retry the obsolete target and event.
5. Scroll to the **Make Default…** button and verify its visible title and
   **Make Aven the default browser** accessibility name. Activate the
   synthetic target on revision two and require exactly one scoped
   `default|open` message. Stop at the coordinator’s `macMakeDefault`
   effect. Reject replay immediately and after presenting revision three,
   including a retained action from the old button. Require unchanged
   preferences, pane focus and a newly enabled button. This host never
   queries or changes the system default browser.
6. Reopen search and use the native Back button to return to Links. Retire
   the presentation and remove the empty pane. No extra intent is valid.
7. From Links, invoke Search Settings… again. Select Web transparency
   with Down and Return. Send the six revision-four frames through
   `aven_general_updates_create`. Check a one-shot reveal of heading
   index 4, including the entire heading in the viewport.
8. Send the native switch action for Make supported websites transparent.
   Resolve the exact `transparency|1` event, update only the in-memory
   preference and refresh all six groups. Check replay and the retired
   target against revision five. Activate Site Transparency, resolve
   `sites|open` once and check the nested destination and Back target.
   Return via the navigation owner and reject the obsolete event at
   revision six. Preserve Gallery, the local filter and pane focus.
9. Select Links again and pick Updates through Search Settings… with Down
   and Return. On revision seven require the entire heading at index 5
   in view, then scroll to the enabled Download updates automatically switch.
   Toggle it twice, resolving each scoped event exactly once and refreshing
   all groups at revisions eight and nine. Reject obsolete events and
   targets, require the original in-memory preferences and use Back to
   return to Links. Retire the mount. Never invoke an updater.

QUI-662 extends this synthetic exercise using Aven at 4ca2a21d,
DesktopGeneralSettings, DesktopUpdateSettings and settings-view/src/updates.rs
from QUI-657, reviewed 31 December 2026 UTC with Eidos d3d5f3b.
The earlier guest receipts below predate the six-group exercise.

QUI-656 uses the General coordinator and search capabilities from
Aven `9586b4a4`. The detail and return check covers navigation state.
It does not display a site list, access site data or apply page styles.

## Provenance and limits

Reviewed 1 January 2027 against Aven `80902854`, the shared pane and
[factory](GeneralPaneProbe.h) at `9945d4e2`, and Eidos #53
`677b43421431fb3484bc84537938eb72dab2ed70`. The exercise uses synthetic
local key events, target dispatch and an isolated window. It does not
validate production routing, persistence, global shortcuts, physical
input, VoiceOver or the complete General layout.

## Earlier three-group verification · 1 January 2027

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

### Coordinator recheck · 1 January 2027

The first receipts above cover direct group owners. The updated host
uses DesktopGeneralSettings from `762e8336` in `5f6a351a` for the three
sessions, one observation per presentation or resolution, and retirement.
Only a validated macSwitcher effect reaches the in-memory workspace.
The Rust factory at `a1412efc` handles explicit clear. The same journey,
including immediate and post-refresh replay rejection, Back and the empty
snapshot removing all menus and switches, passed twice on macOS 26.6.2.
Both launches used fresh homes in one hidden, muted, clipboard-disabled
aven-test session. The guest copy was removed and the owned guest stopped.
The Eidos pin, header, original command checks and limitations are unchanged.

| Artifact | SHA-256 |
| --- | --- |
| MacSettingsCommand.swift | `902ce79a81e477032c173a80c3d1a2fdfc24d5495d98d00031245d8bbbf6d41e` |
| AvenCoreDesktopBridge.swiftmodule | `4f6fbb3c4ca2d31ea8a3c4837ca5bae533261bbf5c90dcd0a9d251c75182d34a` |
| libaven_settings_probe.a | `0a614c8a82b2a6a6aaab5b6d25b9ebd17036ececefdd991c8a563144e2803f11` |
| Signed MacSettingsCommand | `19b19ecadd90577372c2ac23a99a9fb04130f8a17a1c0a3f4d44069d63e28b6d` |

## QUI-648 four-group verification · 1 January 2027

At Aven `1b751c71` with the group ordering correction, 35 synthetic host
tests passed. Two launches of the signed probe passed on macOS 26.6.2 with
Eidos #53. Each had its own temporary home in one hidden, muted, clipboard-
disabled aven-test session. The verified executable retained the original
PASS line and added the Default browser checks above. Both runs ended with
Gallery selected and Back at Links. The guest copy was removed and the
owned guest stopped. No system default request was executed.

The synthetic factory now requires a fourth group session and four frames.
Rebuild both sides together. Receipts below supersede the earlier three-group
builds for the current journey.

| Artifact | SHA-256 |
| --- | --- |
| GeneralPaneProbe.h | `0ca4eddbd0cb29a0e7de9af4248265be5d5a049fe0a40aa1dfdfdadbff5ead5a` |
| MacSettingsCommand.swift | `55d46efe1fb497279ff3fcdde83a1daa67083c580742175d7d36be4f113b8d52` |
| AvenCoreDesktopBridge.swiftmodule | `0d6c03b316f3a44b0a78ed04a82ea0dd3d82c3a7bfa45af2f1d0bcf88b814115` |
| libaven_settings_probe.a | `35ba8768cba03cd07740d2517c0a30a15329c0a210d9edbfc678eaf08314fdf6` |
| Signed MacSettingsCommand | `859449469d7aea0becfb19ab332df9dfd461cc00048b719d52a8ceecdc81ac1a` |

## QUI-656 · 1 January 2027

Both launches passed the original and extended journeys on macOS 26.6.2
in one isolated aven-test session with fresh homes, graphics, audio and
clipboard disabled. The guest copy and transfer were retired and the guest
stopped. The Swift source from `ed02af66` was linked at `16f3a968` with
the five-group factory from `b0db5006`, the matching core sources at
`9ab42b6c` and Eidos #57 `0c9a656db53e61fd8a120dc061ad51c0e4eb6713`.

| Artifact | SHA-256 |
| --- | --- |
| GeneralPaneProbe.h | `7eb6dfe0e306d4f67fd5c0e529591ff6e505e825a6adbc098874f8c45e367cdf` |
| AvenCoreDesktopBridge.swiftmodule | `6c544629863cb5bc301561e0cdf0b3c97c1cb69c1a1594d74aa98e0667513699` |
| libaven_settings_probe.a | `b0575b82dcb9454541927e50fbd8a967b8779599830dfbf886bef595c29355af` |
| MacSettingsCommand.swift | `1f76b906bcd9d3bd802ce8261de5455f5d45a24c1de707bb5269160d13cfb4b2` |
| Signed executable | `7cb0006493ff6215d26dc6e1c3ad3d1c20b693cf38dec5463b6ed7a08ca8c20b` |

## QUI-662 · 1 January 2027

At Aven `4838b7a3` with Eidos `d3d5f3b3`, the combined archive passed
42 host tests. The Mac consumer passed twice with fresh synthetic homes
in one isolated macOS 26.6.2 session. Graphics, clipboard sharing and
audio were off. The local command reached Updates, revealed the mounted
switch and returned to Links. Reversing the edit restored the in-memory
value. Old events were refused. The earlier filter, Escape, Web transparency
and Back checks also passed. The guest copy was retired and the guest stopped.

The six-group factory is a Mac fixture. Its 4096-byte line limit fits
the Mac toggle. Windows status frames can require 32 KiB and need their
own qualification. The Windows ARM64 archive was cross-built only.
No operating system defaults, updater or live Settings route were invoked.

| Artifact | SHA-256 |
| --- | --- |
| MacSettingsCommand.swift | `d54116801cd7f92d75b63b91966d8a693a7d4eb45608e83c0afeb83326ac77a7` |
| libaven_settings_probe.a | `dd6d986767c1ab7511127e0d23e0635a776e680587b2f8b77996f1c145e213b0` |
| Signed executable | `761e6cba110e3ea12b96b1966ec7fd33d74744e46726540df7418aef7fec7af8` |
