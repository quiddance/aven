# Shared Settings window · QUI-690–694 and QUI-699

Reviewed on 1 January 2027 using Aven `69f97690`, the [Mac Settings window](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift), the [Windows window](../../platforms/windows/WinUI/SettingsWindow.h), [Windows Links](../../platforms/windows/WinUI/LinksSettings.h) and Eidos `d3d5f3b`. The Settings navigation and link preferences are Aven's own. The shared preview is inactive.

[SettingsPanes](../../platforms/desktop/settings-view/src/panes.rs) composes the existing [sidebar](settings-view.md), [General pane](../../platforms/desktop/settings-view/src/general.rs), [Links groups](links-view.md), [Profile controls](profile-controls.md) and [Autofill](autofill-controls.md) in one root. Reuse one sidebar and each group's controls. The Swift [navigation owner](settings-navigation.md) decides which pane can appear. Supply a fresh navigation delivery with an independently versioned section. Do not reuse session identifiers. Retire rejected deliveries in the owner. Clear on loss of admission and drop the root on dismissal.

The [Links](links-owner.md), [Profiles](profile-owner.md) and [Autofill](autofill-controls.md) owners reuse [one delivery implementation](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsDelivery.swift) for session identity, revisions, retirement and single-use action validation. Each owner independently checks its current permissions and supported effects.

The navigation and pane must agree. A stale frame, detail route, unsupported pane, disabled navigation or invalid payload clears the controls together. Reopening requires fresh revisions. A retained sidebar stays in place during an accepted edit. Dropping the window releases the callback even if the UI object outlives its views.

- The [component tests](../../platforms/desktop/settings-view/tests/controls.rs) exercise mismatched and disabled presentations, queued clicks, session collisions, recovery and teardown.
- The [Rust peer](../../platforms/desktop/settings-view/examples/search_exchange.rs) and [Swift peer](../../tools/eidos-settings-check/main.swift) exercise both configurations via the existing component runner. From General choose Links, request Open Glance, choose 24 hours and the second hover modifier, then switch Shift-click off. Only the last edit is applied to synthetic preferences. Verify the reduced-capability refresh, return to General and reject the old controls. Then open Profiles, request the folder chooser, turn on the download prompt, request Privacy and Security, select another search engine, enable suggestions, request Search Settings, open Passwords and Autofill, turn off suggestions, request all three managers and return to General. Managed address input must emit nothing. Only synthetic requests are exchanged.
- A local AppKit harness drives the [synthetic factory](../../tools/eidos-settings-probe/src/links.rs) with seventeen successive snapshots in an isolated guest. It checks the selected sidebar row, Startup, sidebar menu, Glance, Quick View, the Shift-click switch, stale input, download controls, all six browsing-data links, search engine selection, suggestions, the manage button, Autofill switches, managed state, each manager request and return to General. The device checks use a separate disposable home each time.

The same shell now mounts [Shortcuts](shortcut-controls.md) at section 9.
Each Settings window owns one additional session for its shortcut rows.
The headless check visits Shortcuts after Autofill and the return to General.

Placement is provisional. Verify native Windows, menus, focus and speech, errors, animations, reduced motion, live preference effects and paired visuals against main before activation. Other Settings sections and the platform-specific header and search behavior still need composition.

## Privacy controls

QUI-903 follows Aven main 28a7d4e6 on 2 January 2027 UTC. The first-party
[Mac heading](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
and [WinUI heading](../../platforms/windows/WinUI/SettingsStyle.h) place
the decorative aven.armour mark beside **Aven Armour**. The shared group
retains a single level-two heading and reveals the whole row. The
[setup preview](setup.md) uses the same glyph for the ad choice on Mac
and the step illustration on Windows. The [Mac wizard](../../platforms/macos/Sources/AvenUI/BrowserMigrationSetup.swift)
also has a separate illustrated panel outside the preview.
The [search owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsSearch.swift)
uses Aven's existing [command aliases](../../core/Sources/AvenCore/CommandActions.swift)
and [Windows terms](../../platforms/windows/WinUI/SettingsHeader.h).
The [catalog tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsCatalogTests.swift)
and [control tests](../../platforms/desktop/settings-view/tests/controls.rs)
check availability, identity and interaction. Past captures and native
checks below apply to their original revisions.

QUI-733 follows the [Mac fallback](../../platforms/macos/Sources/AvenUI/ContentBlockingSettings.swift)
and [Windows Site protection](../../platforms/windows/WinUI/ContentBlockingSettings.h)
at Aven `6dfaea82` on 1 January 2027 with Eidos `b27be025`.
The [shared controls](../../platforms/desktop/settings-view/src/protection.rs)
reuse the preference switches. The [presentation](../../core/Sources/AvenCoreDesktopBridge/DesktopProtectionPresentation.swift)
reads the existing AvenCore preferences. It returns one typed change after
checking the window, section, source, access and current values. The Mac
Lorica surface is excluded.

In the [paired check](../../platforms/desktop/settings-view/examples/search_exchange.rs),
select Privacy, change Block ads and then Block trackers, refresh
with both disabled and return to General. The [synthetic owner](../../tools/eidos-settings-check/main.swift)
rejects replay. Site exceptions, filter lists, browser effects, native
navigation and a visual comparison against main remain open.

### Armour checks · QUI-903

On 2 January 2027 UTC, Aven `580f66e0` with Eidos #65 `920cb437`
and main `28a7d4e6` inputs passed two isolated runs per executable.
The Mac host compiled both targets. The disposable AppKit and ARM64
WinUI runs used the current catalog `dbfc98ff` and font `62ce2c8b`
where applicable. The table records executable SHA-256 prefixes.

| Guest | Privacy and Shortcuts | Setup and workspace |
| --- | --- | --- |
| Hidden VirtualMac | `959b00f20f714707` | `34a3681e951b0b06` |
| Windows ARM64 | `5ba008d6ff4d80a2` | `1ece0702f3569104` |

The [AppKit Privacy](../../tools/eidos-settings-probe/native/ShortcutHost.swift)
and [WinUI Privacy](../../tools/eidos-settings-probe/native/windows/ShortcutHost.cpp)
checks covered the title, mark, retired controls and switch actions.
[AppKit setup](../../tools/eidos-settings-probe/native/WorkspaceHost.swift)
and [WinUI setup](../../tools/eidos-settings-probe/native/windows/WorkspaceHost.cpp)
exercised the choices, disclosure or unavailable message and navigation.
The host sessions and guest transfers retired. These checks do not prove
pixel equivalence, actual heading scroll distance, assistive speech,
keyboard traversal, focus transitions, motion or live browser effects.

### Site exception rows · QUI-905

On 2 January 2027 UTC the inactive Privacy pane gained opt-in rows for
existing exceptions. Sources are Aven main `28a7d4e6`, the
[Mac fallback](../../platforms/macos/Sources/AvenUI/ContentBlockingSettings.swift),
[WinUI controls](../../platforms/windows/WinUI/ContentBlockingSettings.h)
and Lorica `144896ff`'s `sdk/swift/Preferences.swift`. The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopProtectionPresentation.swift)
keeps names out of the default frame. Set `includeExceptions` only
for an admitted visible list, including when checking and resolving it.
The embedded Mac Lorica panel remains separate. An opted-in frame uses
the existing preference validation, sorts by exact host and transmits
only the host and its two allowances per row. The preview accepts at most
4,096 rows and 4,096 bytes per host, with a 960 KiB row budget including
64 bytes per record. Reject the whole presentation on overflow.

The [view](../../platforms/desktop/settings-view/src/protection.rs)
returns a canonical zero-based index within that revision and, for
switches, the opposite value. The owner rechecks the snapshot, source,
access, window, feature availability and ordered list. It returns the
updated rule to the authorized host. Use Lorica's `replaceException`
to remove an explicit deletion or a rule with no allowances. No name
is accepted from a control event. The [tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProtectionPresentationTests.swift)
exercise opt-in and retirement. The [paired exchange](../../tools/eidos-settings-check/main.swift)
uses only synthetic domains and disposable preferences. The Lorica detail, save errors and live engine effects remain separate.

Aven `927904da` passed the paired owner exchange and two isolated
Privacy runs per desktop against a synthetic example.test row. AppKit
`a5d842bc63095f7a` and WinUI `fb6416f03a3fcb91` are executable SHA-256
prefixes for that run. Both hosts checked the labels, switch states,
Remove and retirement on returning to General. The paired exchange
exercised changes and deletion. Native input changes, actual scrolling,
keyboard order and assistive announcements remain unverified.

### Add Site · QUI-906

On 2 January 2027 UTC the same Aven and Lorica sources as QUI-905,
plus the [Windows result mapping](../../platforms/windows/chromium/window.cc)
and [desktop bridge](../../core/Sources/AvenCoreDesktopBridge/DesktopContentBlocking.swift),
informed the shared form. The [composition](../../platforms/desktop/settings-view/src/panes.rs)
requires both the exception frame and an explicit validation callback.
Only Add or Return submits committed text to the [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopProtectionPresentation.swift).
Do not log this input. Reject embedded NUL and inputs over 16,384 UTF-8
bytes. Lorica normalizes the host and proposes a new exception only if
absent. Decline additions that would exceed the list limits. Invalid
input and limit errors leave the field available for correction.

The [view](../../platforms/desktop/settings-view/src/protection.rs)
returns only a revision-bound token. Resolution rechecks current access,
source and preferences. Hosts must apply additions as add-only operations
and refresh after success or a duplicate. Never persist a duplicate over
an existing rule. The [exchange](../../tools/eidos-settings-check/main.swift)
uses disposable settings. The native probes inspect the initial field and
button and their retirement. Live saving, recovery from persistence errors,
native composition, focus, speech and visual parity remain open.

At Aven `230bc17e` and Eidos `920cb437`, AppKit `805a5399615a49cf`
and WinUI `de227f3577127e89` (executable SHA-256 prefixes) passed twice
each on isolated ARM64 guests. The form was empty and enabled, Add was
disabled and both disappeared on return to General. The paired fixture
submits a URL with a percent-encoded IPv6 zone separator and checks the
decoded exact host on the next frame. QUI-909 tracks retaining a draft
when an unrelated setting changes.

## Diagnostics controls

QUI-747 uses the [Mac summary](../../platforms/macos/Sources/AvenUI/DiagnosticsSettings.swift)
and [Windows local log settings](../../platforms/windows/WinUI/DiagnosticsSettings.h)
at Aven `2ebe0f9d`, reviewed on 1 January 2027 with Eidos `b27be025`.
When the Privacy owner supplies a Diagnostics snapshot the same group
renders a switch, an explanation of the data involved and any warning.
No snapshot means no section. Each snapshot carries an independent
revision, scope, host and source for checking by the owner. It contains
no log entries. Pass only sanitized display copy for warnings.

The Mac sharing label sends `shareDiagnostics`. The Windows local log
label sends `localDiagnostics`. Neither accepts the other's request.
Only the opposite switch value is valid. A paused log or pending
revocation disables the switch. Retry Turning Off is available only
during revocation and sends `retry|1`. These requests are independent of
the availability of the two content blocking switches.

The synthetic peers request enabling, reject replay, then check the
warning, retry and removal of the optional group. No reporter is invoked.
The log, Mac Lorica composition, native focus and speech, narrow layouts,
motion and visual comparison with main remain open.

### Native Privacy checks · QUI-748

On 1 January 2027 the [Shortcuts journey](shortcut-controls.md#native-controls--qui-732)
continued from General into Privacy with one [synthetic fixture](../../tools/eidos-settings-probe/src/links.rs).
It switched ads and trackers off separately, then disabled those controls
while leaving Diagnostics available. The guests requested the action for
their own label, showed a retry warning and removed the optional section.
Returning to General retired the controls and old events stayed silent.

The [AppKit host](../../tools/eidos-settings-probe/native/ShortcutHost.swift)
at Aven `edf0f561` passed twice in an isolated guest. The [hidden WinUI host](../../tools/eidos-settings-probe/native/windows/ShortcutHost.cpp)
at `abc0490f` passed twice in the Windows ARM64 guest. Both used Eidos
`b27be025`. The Windows-only follow-up checked absence before the section
appears and after it disappears. Verify executable hashes before running
because the final marker still names Shortcuts. The tested SHA-256 prefixes
were `6e6e339de31b` on Mac and `6773063d2475` on Windows. Each run used
a fresh guest directory. No live preferences, reporting or network actions
were involved. These checks cover native controls and events. They do not
certify pixels, physical input or assistive technology.

## Fixed Profiles header · QUI-760

The inactive [Settings composition](../../platforms/desktop/settings-view/src/panes.rs)
can mount a [profile picker](profile-picker.md) above the scrolling
[profile controls](profile-controls.md). Both clients reuse their existing
labels, count, Manage Profiles menu, provider form and accessibility behavior.
Only the profile controls scroll. The header stays in the same pane, separate
from the sidebar. There is no additional keyboard shortcut, focus request,
transition or animation.

Use `mount_with_profile_picker` with a dedicated picker session distinct
from every existing Settings session. This mount requires
`Pane::ManagedProfiles` for section 4. Existing mounts still require
`Pane::Profiles` and retain their original layout. Supply navigation plus a
header and body from the same window, profile snapshot, platform style and
positive section revision. The navigation revision remains independent.

A single batch replaces the full presentation. A stale, malformed, mismatched
or missing half retires both groups and navigation. Any request from either
group consumes the pair. A changed choice immediately blocks the previous
profile’s controls and provider edits, including actions queued before the
selection callback runs in the same batch. If the owner declines a switch,
only the previously committed draft can resume. The owner must recheck access
and selection, then refresh both together or clear the view. On switching profiles, deliver the
new count and controls without a draft resumption hint. Only the owner can
identify the underlying profile across reordered or duplicate names. An
explicit `resumeProviderDraft` can carry committed text through an authorized
same-profile refresh, with fresh validation. Losing access, clearing the pane,
an invalid delivery or navigating away discards that text.

Reviewed Aven `1b9f27c5` on 2 January 2027 against the Profiles sections of
[UI behavior](../../docs/UI_BEHAVIOR.md), macOS `ProfileSettings.swift`
and Windows `WinUI/ProfileSettings.h`. The
[synthetic checks](../../platforms/desktop/settings-view/tests/controls.rs)
cover the header and scroll viewport placement, profile changes, provider
drafts, session collisions, mixed or invalid presentations and stale events.
Actual native scrolling, focus, speech, menus and visual equivalence remain
unverified. This composition does not change live preferences.

## Isolated Profiles checks

QUI-761 on 1 January 2027 UTC used Aven `0a9501ac` and Eidos `b27be025`.
The [shared fixture](../../tools/eidos-settings-probe/src/links.rs) presents
the same two Test entries in one Settings window. Selecting the second entry
changes the displayed count from two Spaces to zero, changes the folder
caption and enables the download prompt. Turn the prompt off, return to the
original profile and choose General. Retired controls must no longer act.

Both ARM64 executables were built on the Mac. The
[AppKit host](../../tools/eidos-settings-probe/native/ProfileHost.swift)
ran twice with `--guest-profiles` inside the isolated Mac guest. It invoked
popup item targets and checked native labels, counts and switch state.
The [WinUI host](../../tools/eidos-settings-probe/native/windows/ProfileHost.cpp)
changed the selected index of a closed ComboBox in a hidden window. The
first transport exited 255 without a result. A separate check confirmed
no remaining probe process or guest directory. Two fresh runs passed
including runtime verification and cleanup. These are synthetic interactions.
Popup presentation, keyboard navigation, real storage, pixel comparison,
animation and assistive technology remain open.
