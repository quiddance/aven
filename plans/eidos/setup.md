# Getting Started blocking choices · QUI-877

The [setup view](../../platforms/desktop/settings-view/src/setup.rs) is an
inactive preview of the blocking choices. It uses the same
[preference group and switch](../../platforms/desktop/settings-view/src/preferences.rs)
as [Privacy](../../platforms/desktop/settings-view/src/protection.rs).
Mount it with a fresh setup session and its own draft owner. It has no
Settings pane, diagnostic control or effect handler. The host supplies both
values independently. Changing one sends only its proposed new value.
The owner must validate the session and revision before updating the draft.

The [setup owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupBlocking.swift)
checks the current opening, target profiles, step, capability and draft
before accepting a proposed change. It shares the single-use delivery
logic with Settings. The [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProtectionPresentationTests.swift)
exercise revocation and disabled controls.

The version 1 object carries window and session UUIDs, a positive revision,
style (`mac` or `windows`), and Boolean `ads`, `trackers` and `enabled`.
The group accepts at most 4,096 bytes. A change emits
`1|WINDOW|SESSION|REVISION|setupAds|0` or the equivalent with
`setupTrackers` and the requested 0 or 1. Both switches wait for a fresh
frame after a change. A missing, stale, malformed or foreign frame withdraws
the controls. Drop the group on exit.

- Mac shows **Aven Armour**, the two illustrated choices and their
  short explanations. **About Aven Armour** expands locally to explain filter
  lists, site exceptions and when choices save. It retains expansion across
  draft refreshes, without sending an intent. The native choice region
  always allows both switches, so a disabled Mac frame is invalid.
- Windows shows the decorative shield and **Aven Armour**, the explanation about profiles and
  site exceptions and the diagnostic preferences notice. A build without
  blocking shows the supplied values disabled with the availability notice.

The preview excludes the surrounding wizard, artwork panel, navigation,
imports, saving, telemetry and live blocking changes. It uses stock controls
without custom motion or focus requests. Eidos `20a9906b` has no switch
accessibility hint setter. Mac details remain separate text.

The owner supplies the measured choice row width as a reactive signal,
including row padding and excluding the surrounding margins and card
border. Windows uses one grid column below 420 units and places the switch
8 units below its label, aligned left. At 420 units and above the same switch
moves to the right of the label. Resizing leaves the draft and current grant
intact. Themed card brushes, native focus, screen reader output and visual
parity remain unverified.

Review on 2 January 2027 UTC used Aven `c5e7bf46` for
[Mac setup](../../platforms/macos/Sources/AvenUI/BrowserMigrationSetup.swift),
[Mac colors](../../platforms/macos/Sources/AvenUI/OnboardingStyle.swift),
[Windows setup](../../platforms/windows/WinUI/Onboarding.h),
[Windows rows](../../platforms/windows/WinUI/SettingsStyle.h) and
[Aven Interface Icons](../../platforms/desktop/icons/aven_font_icons.h).
[Headless tests](../../platforms/desktop/settings-view/tests/support/setup.rs)
cover switch values, availability, retirement and disclosure. The Windows
layout test keeps the window at 740 units while the row resizes through
400, 419, 420 and 421 units, then returns to 419.
The [paired exchange](../../platforms/desktop/settings-view/examples/search_exchange.rs)
requests each change in turn and checks the owner's refreshed values.

## Default browser decision · QUI-878

The [setup owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupDefault.swift)
accepts an immediate report for a single matching Windows request and
rejects retired sessions, replaced drafts and obsolete observations.

[SetupDefaultBrowser](../../platforms/desktop/settings-view/src/default_browser.rs)
uses General’s default-browser action control and Windows association
messages with its own setup session. The version 1 object carries window
and session UUIDs, a positive revision, style (`mac` or `windows`), status
and a Boolean `canOpen`. The one-shot action is
`1|WINDOW|SESSION|REVISION|setupDefault|open`. The host owns admission,
all system interaction and the next observation. A click alone never
changes the displayed association.

Mac accepts `neither` and `both`. Before completion it shows the globe,
**Make yourself at home**, the explanation, **Make Aven Default…** and
either the confirmation hint or the full-app requirement. The latter
disables the button. The completed state uses the checkmark and **Aven
is your default**. Windows shows **Open links in Aven**, the explanation
and a polite status for `checking`, `unavailable`, `neither`, `http`,
`https` or `both`. An incomplete association never grants permission by
itself. Both styles hide the action for `both` and reject an enabled
completed frame. Invalid or stale deliveries remove the controls.

Windows setup also accepts an optional `report` from the immediate action
callback in [Onboarding.h](../../platforms/windows/WinUI/Onboarding.h#L275).
The [Windows host](../../platforms/windows/chromium/window.cc#L11117) can
report `nightly`, `registrationFailed` or `launchFailed`. The corresponding
fixed message temporarily replaces the association text. The button remains
available for another request. A fresh check omits the report and shows
the association again. Reject arbitrary copy, explicit nulls, completed or
disabled states and Mac reports. General does not accept this field.

Reviewed Aven `6a7a4596` and Eidos `20a9906b` on 2 January 2027 UTC using
the Mac and Windows setup and icon sources above and
[Windows association copy](../../platforms/windows/WinUI/DefaultBrowserStatus.h).
[Headless tests](../../platforms/desktop/settings-view/tests/default_browser.rs)
exercise copy, availability, partial associations, one-shot actions and
withdrawal. The paired exchange supplies synthetic incomplete then
completed observations for each style, including a Windows launch failure
and retry before completion. No real association check or system
request runs here. Navigation labels, return-to-app refresh, OS prompts,
native accessibility and visual parity remain outside this preview.

## Search engine choice · QUI-879

On 2 January 2027 UTC the [search owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupSearch.swift)
used the ordered AvenCore SearchEngine catalog and setup scope. The
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGeneralSettingsTests.swift)
cover default browser reports, search changes and stale proposals.

[SetupSearch](../../platforms/desktop/settings-view/src/setup/search.rs)
mounts the Eidos radio group using the ordered catalog supplied by the
setup owner. The version 1 object carries window and session UUIDs, a
positive revision, style (`mac` or `windows`), an `engines` array of
name and keyword pairs, and the zero-based `selected` index. Apply the same
4,096-byte group limit as blocking. Empty or ambiguous catalogs, invalid
indices, malformed values and unsuccessful deliveries remove the controls.

The current option is silent. A changed option proposes
`1|WINDOW|SESSION|REVISION|setupSearch|INDEX` once and disables the group
until refresh. The owner resolves the index against that draft and page.
The view never chooses a provider, constructs URLs or saves preferences.
Mac reuses the blocking disclosure for **Where this applies** and retains
its expansion across draft updates. Windows shows **Choose a search engine**
and the starting-profile and managed-provider explanation.

Reviewed Aven `6a7a4596` on 2 January 2027 UTC using BrowserMigrationSetup.swift
and Onboarding.h above and [AvenCore SearchEngine](../../core/Sources/AvenCore/Preferences.swift).
Eidos `20a9906b` forms.rs accepts a single caption per radio. Windows uses
the native middle-dot separator. Mac combines the two strings with space
and cannot reproduce separate secondary typography, trailing alignment
or custom per-row padding in this control. Native keyboard behavior,
screen reader output, focus and visual parity remain unverified.

The setup tests cover stale grants, invalid frames, disclosure, one-shot
selection and attribution to a synthetic replacement catalog. Both styles
in the paired exchange inspect radio state before and after changing the
draft from DuckDuckGo to Microsoft Bing.

## Native setup checks · QUI-880

On 2 January 2027 UTC, Aven `2a9637c0` with Eidos `20a9906b`
passed two isolated AppKit and two hidden WinUI ARM64 runs. Both
[Mac](../../tools/eidos-settings-probe/native/WorkspaceHost.swift)
and [Windows](../../tools/eidos-settings-probe/native/windows/WorkspaceHost.cpp)
use the same [synthetic setup fixture](../../tools/eidos-settings-probe/src/setup.rs)
after the original workspace checks. All native links were built on Mac.
Each setup page receives three ordered samples and then an empty withdrawal.
The host checks the emitted action against the exact expected bytes.
Only the fixture receives events. The probe cannot import files, save settings,
change associations or use a personal profile.

- Change the two blocking choices separately. Check the Mac explanation
  and the unavailable Windows state.
- Request a default-browser change. Check the unavailable Mac action,
  Windows launch failure and retry, then completion without a live action.
- Choose Microsoft Bing then Google. Check the Mac explanation, single
  selection, no duplicate requests and withdrawal.
- Reject callbacks from retired controls. The Windows radio replay is
  exercised after final withdrawal. The Mac fixture also retains old targets
  across refreshes.

The Mac host SHA-256 was
`2cf7aa749e28a3ce5b8e05aa39277063bf1e4c92128a1963bdcdbb70bcdfeafd`.
The Windows host SHA-256 was
`5e116315755c1b2a3e46af0f6af3d019d485ff61fa5f88be9c1f89152679083c`.

The hosts invoke native controls programmatically. Physical input, keyboard
focus continuity, speech, exact visual comparisons, motion and real system
integration remain open.

## Preference navigation · QUI-883

The inactive [action row](../../platforms/desktop/settings-view/src/setup/navigation.rs)
serves the blocking, default browser and search pages on both platforms.
Use a fresh [navigation owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupNavigation.swift)
for each opening. Supply the current draft, scope and page, with a matching
observation only on the default browser page. The version 1 frame carries
window, session, revision, style, page and isDefault. Only the default
browser page accepts a true value. A partial Windows association leaves
the primary action at **Not Now**.

The row offers **Back**, **Skip Setup** and one primary button. The primary
proposes **Continue** or **Not Now** on the first two steps and **Save and
Continue** on Search. The intent suffix is `setupNavigation|back`,
`setupNavigation|skip`, `setupNavigation|next` or `setupNavigation|save`.
All buttons share a single use. Revalidate even when the visible text has
not changed. Retire the opening before leaving. The existing setup flow
owns transitions, writes and all system effects.

The Mac row leaves flexible space after Back. In this row, Return
invokes the primary button and Escape requests Back. The row uses
Eidos dialog keys and leaves composition to the editor. It requests
hover shading on the secondary buttons, a two-unit focus border and
pressed opacity of 0.75. A disabled button dims once to 0.36 including
its contents. The Windows primary button uses the current page heading
as help text. Global wizard shortcuts still belong to the host.

The Windows panel changes
from stacked to horizontal at 480 units of available footer width, before
its own margins. Resizing does not consume an action or replace the buttons.

On 2 January 2027 UTC the sources were Aven main `40c5a02f`,
[OnboardingView](../../platforms/macos/Sources/AvenUI/OnboardingView.swift),
BrowserMigrationSetup, OnboardingStyle and Onboarding.h above. The
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGeneralSettingsTests.swift)
check stale drafts, changes in authority and rejected replays. The
[view tests](../../platforms/desktop/settings-view/tests/setup_navigation.rs)
and paired [Swift](../../tools/eidos-settings-check/main.swift) and
[Rust](../../platforms/desktop/settings-view/examples/search_exchange.rs)
exchange use synthetic openings. Native wizard composition, keyboard focus,
actual screen-reader output, transition timing and pixel parity remain open.

## Composed preference pages · QUI-884

The [page](../../platforms/desktop/settings-view/src/setup/composition.rs)
mounts one of the three existing choice panels in a scroll view and keeps
the same navigation row outside it. On Mac this is the choice column only.
Windows centers its content up to 590 units wide. Pass the inner blocking
row width separately from the width of the outer footer. Reflow preserves
the current controls.

Create a fresh [page owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupPage.swift)
for a single step and opening. Bind the body and navigation to distinct
sessions. Apply the two original frames together with the same revision.
A mismatch in page, default status or style, a missing frame, a repeated
revision or a decoding failure withdraws both halves. A new opening is
required to change the step or platform. The first proposal spends the
whole presentation. In particular a pending search change must prevent
Save from using the old value, even during one batch. A Windows launch
report can refresh both halves only for the corresponding accepted request.

On 2 January 2027 UTC the behavioral sources were the Mac and Windows
setup views on main `40c5a02f` listed above and the shared owners from
`4692f4bf`. The [page tests](../../platforms/desktop/settings-view/tests/setup_page.rs)
cover reflow, withdrawal and competing actions. The paired exchange selects
Bing with a queued Save, then requests Save with a queued Google selection.
Only the first action in each pair should reach the owner. The preview
does not persist preferences or request system changes. Artwork, window
focus, page transitions, native interaction and visual comparisons of
the composed pages remain unverified.

## Native page actions · QUI-885

On 2 January 2027 UTC, the [Mac](../../tools/eidos-settings-probe/native/WorkspaceHost.swift)
and [Windows](../../tools/eidos-settings-probe/native/windows/WorkspaceHost.cpp)
workspace hosts at `fe015a8a` ran twice each in isolated guests on Eidos
`20a9906b`. Both used the same [synthetic samples](../../tools/eidos-settings-probe/src/setup.rs)
and Mac-built archives from `cadcd65a`. Only the Swift and C++ assertions
changed between these revisions. Each host retained the standalone checks
and then exercised nine independent actions on three 460 × 400 pages.

| Page | First frame | Second frame | Third frame |
| --- | --- | --- | --- |
| Blocking | Turn off Block ads | Back | Skip Setup |
| Default browser | Not Now | Make Aven Default… | Continue |
| Search | Select Microsoft Bing | Save and Continue | Back |

The fixture supplies the next state explicitly. No real save, launch,
import or page transition occurs. The tests check the outgoing bytes,
disabled siblings, radio marks, stale controls and withdrawal. Mac checks
the button captions and placement below the scroll area. Windows checks
the vertical order and help text. The first Windows transport attempt
returned 255 without a test result. An idle check confirmed the guest
process and staging directory were absent. The verified transfer then
passed both fresh runs and was retired. No guard changed.

The Mac host SHA-256 was
`738977b3df3ab9fe249ecbd8f833a6b7b40fddb9c99a02f757b5c089a5ef2a1a`.
The Windows host SHA-256 was
`7537ce2a5bfde53c708a3c3b09f81320d36ebcb54ea638a06a1ccbeeb667a653`.
Native keyboard navigation, speech, transitions and pixel parity remain open.

## Ready choices · QUI-886

On 2 January 2027 UTC the source was Aven main `40c5a02f`, in
[OnboardingStyle](../../platforms/macos/Sources/AvenUI/OnboardingStyle.swift),
[OnboardingView](../../platforms/macos/Sources/AvenUI/OnboardingView.swift)
and [the Windows wizard](../../platforms/windows/WinUI/Onboarding.h).
The [shared view](../../platforms/desktop/settings-view/src/setup/ready.rs)
at `089bef4c` uses one presentation for the scrolling body and fixed
footer. The first action disables both until refresh. A rejected switch
edit restores the presented value. Reopening requires a fresh session.
The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupReady.swift)
checks access, opening, page, revision, profile and draft before accepting
any proposal. No diagnostics, persistence, tour or completion effect runs.

Mac offers Explore Aven above Back and Start Browsing. An outstanding
diagnostics choice adds the existing reporting switch and summary. A
synthetic save failure uses a fixed sentence and excludes the live
error description. Windows offers Take a Tour and Start Browsing and
stacks them below 480 units of footer width. Mac registers default
and cancel keys within its footer.

The [view tests](../../platforms/desktop/settings-view/tests/setup_ready.rs)
cover invalid mounts, withdrawal, resize and competing edits. The
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProtectionPresentationTests.swift)
check replay and changed evidence. The paired exchange sends tour and
finish in both styles. It does not exercise native keyboard focus or
speech. The Mac preview uses Georgia, lacks the finished background
and artwork, and reuses Settings colors. Native layout, motion and
pixel comparisons are still open.

## Tour lessons · QUI-887

Reviewed on 2 January 2027 UTC against Aven main `271a93bc`.
The [Mac flow](../../platforms/macos/Sources/AvenUI/OnboardingView.swift),
[Mac examples](../../platforms/macos/Sources/AvenUI/OnboardingTourPreview.swift),
[Windows tour](../../platforms/windows/WinUI/Onboarding.h) and
[shared progress](../../core/Sources/AvenCore/Onboarding.swift) supply
the five lessons in order. The examples show Spaces and profiles,
Essentials and pins, Command bar, Split view and Glance. The shared
[lesson view](../../platforms/desktop/settings-view/src/setup/tour.rs)
uses the same [scrolling panel and fixed footer](../../platforms/desktop/settings-view/src/setup/stage.rs)
as Ready. Mac shows the host shortcut on the command lesson when
available. Windows displays the step count. Changing lessons requests
a scroll to the heading without moving focus. A Mac save error reveals
the fixed failure message instead.

The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSetupTour.swift)
binds each proposal to the opening, revision and lesson. Windows Help
replay has no setup profile and cannot go back from the first lesson.
During setup Back is available there. On Glance, Windows offers Done
for replay and Start Browsing for setup. On Mac the separate completion
page follows Glance. The preview proposes actions only. It does not
advance a real wizard, save preferences or start browsing.

The [view tests](../../platforms/desktop/settings-view/tests/setup_tour.rs)
and [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProtectionPresentationTests.swift)
cover replay, withdrawal, stale actions, shortcut changes and save failures.
The [paired check](../../platforms/desktop/settings-view/examples/search_exchange.rs)
exercises every lesson for Mac setup, Windows setup and Windows Help.
Examples are static text with decorative labels. Illustration detail,
animation, reduced motion, physical keys, speech and pixel comparisons
remain open.

## Native Ready and tour actions · QUI-889

On 2 January 2027 UTC the isolated [AppKit](../../tools/eidos-settings-probe/native/WorkspaceHost.swift)
and [WinUI](../../tools/eidos-settings-probe/native/windows/WorkspaceHost.cpp)
hosts each passed twice on ARM64 using Eidos `20a9906b`. Both binaries
were built on the Mac. AppKit ran `b13e7135`, using the two verified
AvenKit icon and resource objects from `40c5a02f`. The corresponding
sources and assets were unchanged through `271a93bc`. WinUI ran
`755c0e50`, which differs only in documentation. The first cross-link
attempt stopped at the environment check. Supplying only the pinned
Windows SDK settings to the linker resolved the conflict with global
compiler flags. Both guest stages and the Windows transfer were retired.

Both hosts use the [same synthetic inputs](../../tools/eidos-settings-probe/src/setup.rs).
Each row supplies three independent frames and then withdraws the page.
The tour frames select Spaces, Command bar and Glance. The scripts check
the expected action bytes, disabled controls and retired targets.

| Host and state | First action | Second action | Third action |
| --- | --- | --- | --- |
| Mac Ready | Disable reporting | Explore Aven | Start Browsing |
| Mac tour | Continue | Back | Skip Setup |
| Windows Ready | Take a Tour | Start Browsing | Take a Tour |
| Windows tour | Continue | Back | Start Browsing |
| Windows Help replay | Close Tour | Back | Done |

Executable SHA-256 digests were
`e1942852ab576a067d7825ffee62d2ed8905ccbaed7a3a3a411c90b50206e8d6`
on Mac and
`c2cb988912654a973bc5085ec6a5c4021bb61baccb7cb9f4b23fa9469a995fec`
on Windows. Pins and Split view were covered by the paired exchange
and shared view tests. The native probes do not exercise persistence,
real browser navigation or the full sequence of lesson transitions.

The first paired run checked lesson headings as button labels. After
switching to rendered text and checking the repeated Windows Glance
caption, the complete desktop session at `755c0e50` passed 720 Swift
cases, 897 Rust test executions across 27 configurations, 27 Windows
ARM64 compilation checks and 11 paired exchanges. This includes shared
view tests for all five lessons. The 58 paths containing smoke or E2E
match main `271a93bc` byte for byte. No full browser suite ran here.
