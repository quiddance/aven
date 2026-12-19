# Windows desktop parity delivery plan

## Next Windows work

**[F25 and F48 · Close selected tabs from a split](../docs/UI_BEHAVIOR.md#windows-sidebar-tab-selection), 19 December.** Nick confirmed the selection-aware split close control. With a regular tab active, Ctrl-click one pane of an inactive split. The strip’s × should offer **Close 2 Selected Tabs**. Cancel a warning, then retry. The other pane should stay open. Escape clears selection and restores **Close Split View**.

**[F48 · Close the current split](../docs/UI_BEHAVIOR.md#windows-split-closure-with-unsaved-changes--16-december-2026), 19 December.** Nick confirmed closing an active split. Right-click a sidebar pane while its split is selected and choose **Close Split View**. The hover × still closes one pane. The two-pane VM check preserved both drafts on a late cancellation and kept the unrelated tab intact after retry.

**[F61 and F62 · Playback and automatic PiP](../docs/UI_BEHAVIOR.md#windows-sidebar-playback-and-automatic-picture-in-picture), 19 December.** Nick confirmed sidebar controls and meeting PiP after joining Google Meet. The [Windows checks](../docs/MEETING_PIP.md#windows-meeting-visibility) covered automatic and manual entry, tab and app switches, minimizing, return and a site declining the request. Narrator and other providers remain unverified.

**[F24, F25 and U06 · Select and organize tabs](../docs/UI_BEHAVIOR.md#windows-sidebar-tab-selection), 19 December.** Nick confirmed Windows tab selection and bulk operations on 19 December. Ctrl-click individual tabs or Shift-click a range. Drag a selected tab to a folder, move the group from the context menu, or press Ctrl+W. Declining a later unsaved-page prompt should leave every page and the selection intact.

**[A22 · Notifications](../docs/UI_BEHAVIOR.md#windows-notification-lifetime-and-announcements-19-december-2026), 19 December.** Ctrl-click a link, hover over its notification for more than three seconds and move away. Try opening the new tab from the notification. Duplicate a tab and close the copy immediately, or switch Spaces while a tab notification is visible. The old shortcut should disappear.

**[A21 · Page Actions navigation](../docs/UI_BEHAVIOR.md#windows-page-actions-navigation-19-december-2026), 19 December.** Open Transparency and cleanup, then Custom CSS. Press Escape to return to the settings, again for the overview and once more to close. Try reversing while the panel is still sliding. Check that Cancel on a reset returns focus to Reset and keeps the saved style. Nick confirmed the transitions and leading Back button. The final Windows 11 ARM64 build passed 24 checks, including scrolling after Back in a short window.

**[F60 · Windows extensions](../docs/UI_BEHAVIOR.md#windows-extension-actions-and-installation-19-december-2026), 19 December.** Nick confirmed the address bar order. Pinned extensions precede Reader and Page Actions. In Page Actions, check the corner pin, open **Manage**, then return to the original tab. A local popup opening a sign-in tab and closing immediately passed. Confirm with Proton Pass. Check a real store install for Aven consent and absence of a separate Chromium browser. Public store completion and third-party authentication are pending.

**[F38 · Page Actions](../docs/UI_BEHAVIOR.md#expanded-site-panel-on-windows-19-december-2026), 19 December.** Open the sliders next to a loaded address. Try a pinned extension from two profiles, a meeting that supports floating, an article, and a site with cleanup rules. Check that each command reaches the selected pane. Inspect a certificate and try the Windows share, save and print dialogs. Verify private-window limits and the short-window scroll.

**[F10 · Space actions](../docs/UI_BEHAVIOR.md#windows-space-actions-18-december-2026), 18 December.** Open the sidebar ellipsis, heading context menu or an inactive footer Space. Compare Change Space Icon, Rename Space and Edit Theme Color with the [macOS editor](../platforms/macos/Sources/AvenUI/SpaceEditor.swift) and [Space actions](../platforms/macos/Sources/AvenUI/SpaceSettings.swift). Change the primary hue and saturation, move the third handle, then switch between solid and gradient. Verify opacity and grain. Create Spaces from Create New and reorder in Spaces Manager.

**Windows 11 ARM64 follow-up.** Nick confirmed visibility and reported wrong placement and missing editor controls. The first revision used the window width as the sidebar inset. An intermediate candidate overlapped solid swatches, missed wheel releases and crashed during the integration-dialog check. Opening a nested color picker crashed a second disposable run. Inline RGB controls now update the hex field and save the chosen color. The subsequent [wheel regression](../docs/UI_BEHAVIOR.md#windows-space-actions-18-december-2026) passed 30 held-pointer position and page visibility checks in three drags. Follow-up captures show the menu, all 14 color controls, inactive Space editing in the manager and the editor beside either dock. Synthetic checks verified the action list, color count, normal and slow drags, saved hue and spread, opacity and grain, and opening and closing the VPN and Live Folders dialogs. See [Windows Space actions](../docs/UI_BEHAVIOR.md#windows-space-actions-18-december-2026) for behavior and sources. No real VPN or live service connection was exercised. Screen readers, High Contrast, protected Space hardware workflows, secondary windows and the full WinUI suite remain separate. Nick confirmed the editor and page corner correction on 18 December. The next Windows task is sidebar motion.

**[F55 and F56 · Permissions, passwords and local autofill](../docs/UI_BEHAVIOR.md#windows-site-permissions-and-local-autofill-17-december-2026), 17 December.** Windows ARM64 exercised synthetic camera and microphone grants, denial, separate frame and embedding origins, private decisions, Quick View denial with the opener retained, and a Glance refusal. In the selected split pane, two synthetic logins saved, a login filled, the intended account updated and another origin stayed empty. The sibling document survived. Private login produced no offer. An address preview was accepted and a masked card canceled. Glance and Quick View each identified the submitted synthetic account and accepted Cancel. Closing Quick View preserved the opener. All 28 isolated ARM64 checks and seven host suites passed. Chromium controls whether an offer appears, including on repeat submissions. A repeated card prompt did not always appear. A Glance launch timed out in the fixture before the successful retry. Nick confirmed the Windows implementation on 18 December.

Use a real device for F17 Windows Hello, OS-level reauthentication, physical camera and microphone controls. Keep these checks separate from the fake-device VM coverage. No change to protected Space enrollment or the identity and sync branches. No cloud card, verification-code storage or account migration support is claimed.

**[F40 Reader Mode](../docs/UI_BEHAVIOR.md#windows-reader-mode-17-december-2026), 17 December.** Open a long article and click the book inside the address bar, just before Page Actions. Check that it fills while reading. Scroll, select text, and click the book again to exit. Check that the page keeps its position and any draft. Try assigning Toggle Reader Mode in Shortcuts. Switch between an article and a form. The chain-link and Page Actions buttons should stay put while the URL takes back the space of the hidden book. Check URL alignment against the icons. All 31 isolated Windows ARM64 checks passed, including button size and vertical alignment at 200% scaling. Nick confirmed Reader and its address controls on 17 December. Article translation remains separate.

**[F41 View Page Source](../docs/UI_BEHAVIOR.md#windows-view-page-source-17-december-2026), 17 December.** Right-click a page background and choose View page source, or use Ctrl+U or Ctrl+Alt+U. Check the selected source tab, then close it and return to the original form. Fourteen isolated Windows ARM64 checks passed. Nick confirmed View Page Source on 17 December.

**[F41 Docked DevTools](../docs/UI_BEHAVIOR.md#windows-docked-devtools-17-december-2026), 17 December.** Open F12 on a regular page, switch panels, drag the divider, switch tabs and come back. Close tools and type into the original field. Verify Page Actions and the developer strip use the same page. After clicking between the page and Console, verify typing goes to the clicked field. The Console correction passed 25 isolated Windows ARM64 checks including draft retention and native focus. Nick confirmed docked DevTools and Console input on 17 December.

**[F41/F42 Developer Mode and screenshots](../docs/UI_BEHAVIOR.md#windows-developer-tab-and-screenshots-17-december-2026), 17 December.** Verify the selected striped tab, pin or Essential, then try the camera and dashed rectangle. Drag a region or click an element. Check the preview, Retake and Add to Library. Nick confirmed the toolbar and screenshot dimming fix on 17 December.

**[F34/F41 Developer Mode](../docs/UI_BEHAVIOR.md#windows-developer-mode-17-december-2026), 17 December.** In a regular tab use Ctrl+Alt+D or Aven Menu → Developer Mode. Check local defaults, full URL editing, tab switching and named DevTools panels. Windows ARM64 fixture checks passed. Nick confirmed Developer Mode on 17 December.

**[F34/F77 Clear Archived Tabs](../docs/UI_BEHAVIOR.md#windows-clear-archived-tabs-17-december-2026), 17 December.** Nick confirmed the command on 17 December. Open Aven Menu → Clear Archived Tabs… and cancel to keep the archive. Approval clears all profiles. Six isolated Windows ARM64 checks passed. The command is also assignable in Settings → Shortcuts.

**[F34 tab shortcuts](../docs/UI_BEHAVIOR.md#windows-tab-audio-and-pin-shortcuts-17-december-2026), 17 December.** Assign Mute/Unmute Tab and Replace Pinned URL with Current in Settings → Shortcuts. Test a tab playing sound and a pin away from its saved page. Six regular Windows ARM64 checks passed. Nick confirmed both shortcuts on 17 December.

**F43 Open File** remains open. The Windows bridge currently accepts web pages. Keep browser-selected local files separate from web-initiated navigation, external links and sharing when adding file support.

**[F43 Share Page](../docs/UI_BEHAVIOR.md#windows-share-page-17-december-2026), 17 December.** Choose Aven Menu → Share Page… in regular and private windows, or assign a shortcut in Settings. Verify the title and URL, then cancel. Thirteen isolated Windows ARM64 checks passed. Nick confirmed Share Page on 17 December.

**[F43 Paste as New Tab](../docs/UI_BEHAVIOR.md#windows-paste-as-new-tab-17-december-2026), 17 December.** Copy a URL or search phrase and press Ctrl+Alt+V in a regular or private window. Check that a new tab opens in the same window and the original keeps its draft. A 404 response reproduced a browser crash in history recording. The corrected build passed 18 Windows ARM64 checks including 404, 503 and successful navigation afterward. Nick confirmed the corrected shortcut on 17 December.

**[F34 and F43 formatted links](../docs/UI_BEHAVIOR.md#windows-formatted-link-shortcuts-17-december-2026), 17 December.** Use Ctrl+Alt+Shift+C to copy a Markdown link. Assign Copy URL as Quote under Settings → Shortcuts. Test in regular and private windows. Ten isolated Windows ARM64 checks passed. Nick confirmed both formatted link actions on 17 December.

**[F27 Spaces Manager folder drops](../docs/UI_BEHAVIOR.md#windows-spaces-manager-folder-drops-17-december-2026), 17 December.** Drag onto a populated folder title to insert first, between children to place within the folder, or onto the outer edges to pin beside it. Check that the folder stays open or collapsed. The Windows ARM64 build passed 25 checks. Nick confirmed Spaces Manager folder drops on 17 December.

**[U08 Spaces Manager](../docs/UI_BEHAVIOR.md#windows-spaces-manager-drag-scrolling-17-december-2026), 17 December.** In Library → Spaces, hold a tab or pin near the outer edge to reach another Space, then near the bottom of a long list to reveal more rows. Try dropping into a folder or pressing Escape to keep the manager open without moving the tab. Nineteen isolated Windows ARM64 checks passed. Nick confirmed Spaces Manager drag scrolling on 17 December.

**[U08 sidebar drag scrolling](../docs/UI_BEHAVIOR.md#windows-sidebar-drag-scrolling-17-december-2026), 17 December.** Hold a tab, pin or folder preview result near the top or bottom of a long list. Move into the middle to stop, or press Escape to cancel. Nick confirmed regular sidebar auto-scroll on 17 December after 18 Windows ARM64 checks.

**[A10 folder disclosure](../docs/UI_BEHAVIOR.md#windows-folder-disclosure-icon-17-december-2026), 17 December.** Open and close plain and badged folders, then toggle again during the opening. The back and front pivot apart, the mark follows the front and the title stays still. Nick confirmed the Windows folder design and animation on 17 December 2026.

**[Inline title editing](../docs/UI_BEHAVIOR.md#windows-inline-title-editing-17-december-2026), 17 December.** Nick confirmed inline editing and outside-click cancellation for tabs and pins on 17 December 2026. Fifteen focused Windows ARM64 checks passed, including a nested pin, page focus, row selection and keyboard submission. Folder names still save on focus loss.

**[F23 folder preview](../docs/UI_BEHAVIOR.md#windows-folder-preview-and-drag-17-december-2026), 17 December.** Hover a collapsed folder and search. Check that the header stays readable, the preview rows span the panel and expansion dismisses the preview. Drag a result to loose pins, tabs, Essentials, another folder or outside to a new window. Try both an open page with an unsaved draft and a saved pin. Twenty Windows ARM64 checks passed in eight isolated runs. Nick confirmed the regular folder preview and drag changes on 17 December.

**[F27 direct folder drops](../docs/UI_BEHAVIOR.md#windows-folder-drops-and-escape-17-december-2026), 17 December.** Hold an ordinary tab or pin over a folder title. Look for the same highlight as when grouping two pins. Release to insert it first without expanding a collapsed folder. Hover again without dragging and press Escape without clicking search. Drag onto the top edge for a loose pin before the folder. For a loose pin after it, use the bottom edge if no pins are visible, or the gap below the last visible child. Twelve Windows ARM64 checks passed on 17 December, including partial disclosure and page continuity. Nick confirmed the folder highlight on 17 December after twelve further checks with both tabs and pins. See U08 for long lists. Manager drops remain open.

**[F26 pin grouping](../docs/UI_BEHAVIOR.md#windows-pin-grouping-17-december-2026), 17 December.** Drop a pin or ordinary tab on a loose pin. The center groups, the top and bottom reorder. Press Escape before release to cancel, or after release to keep the default folder name. Try typing a name and pressing Enter. Hover a collapsed folder to search and expand it to see the pins directly. Thirteen checks across four isolated Windows ARM64 sessions passed. Physical touch, screen readers and mixed managed folders remain open. Nick's confirmation is pending.

**[A20 · Page Actions and folder previews](../docs/UI_BEHAVIOR.md#shared-popover-motion-on-windows-19-december-2026), 19 December.** Type into a page field, open Page Actions, press Escape and keep typing. Also reopen the panel during dismissal and try Zoom. Based on `ceab960d` with main `c82a6c04`. Seven host checks and 31 isolated Windows checks passed. Other popover families remain open. Nick's confirmation is pending.

**[F69 · Multiple downloads](../docs/UI_BEHAVIOR.md#windows-multiple-downloads-19-december-2026), 19 December.** Trigger two or more attachments with one click. Check each file in Downloads, including a repeated filename. Four host checks and 26 isolated Windows checks passed on `21afafa0` plus the default change, with main `c82a6c04`. Site and profile blocks each stopped the second file. Nick confirmed multiple downloads on 19 December.

**[A19 · Download feedback](../docs/UI_BEHAVIOR.md#windows-download-feedback-18-december-2026), 18 December.** Download a file with the sidebar visible. The document should travel to Downloads and the footer icon should settle without opening Library. Repeat with the sidebar hidden. Based on `7f3dbb17` with main `c82a6c04`. Nick confirmed the download animation on 19 December.

**[A09 · Essential drag return](../docs/UI_BEHAVIOR.md#windows-essential-drag-return-18-december-2026), 18 December.** With four or eight Essentials, drag a pin over the grid and press Escape before releasing. Check that the heading and rows move back together. Try moving out and back quickly, then dropping to keep the new row. Fifteen host checks and twenty Windows checks passed after `d3920dd0` with main `c82a6c04`. Nick confirmed Essential drag return on 18 December.

**[A08 · Pinned section](../docs/UI_BEHAVIOR.md#windows-pinned-section-disclosure-18-december-2026), 18 December.** Click the Space heading with a folder open, then press Space twice quickly. Check that the pins fade together, Clear stays below the last pin and the current page keeps its draft. Eight host checks and twelve Windows checks passed after `be6aa146` with main `c82a6c04`. Nick confirmed the pin transition on 18 December. Compact control review remains open.

**[A07 · Page loading](../docs/UI_BEHAVIOR.md#windows-page-progress-a07), 18 December.** Start a slow page and check the upper-right ring. Switch tabs or focus the other split pane. Stop loading and try a delayed Glance page. Its content should appear before **Open in Space** becomes available. Twelve host checks and 28 Windows checks passed on the branch after `3601a6b0` with main `c82a6c04`. Nick confirmed page loading on 18 December. Private splits, private Quick View and live accessibility checks remain open.

**[A05 · Space editor transitions](../docs/UI_BEHAVIOR.md#windows-space-editor-transitions-18-december-2026), 18 December.** Rename a Space, switch between Identity and Theme quickly, then press Escape during the change. Reopen and check the name, keyboard focus and sidebar visibility. Eight host tests and 26 disposable Windows checks passed on the Windows branch after `07cf3e7c` with main `c82a6c04`. Nick confirmed the section change on 18 December. Reduced motion, high contrast and Narrator remain open.

**[F08 and A04 · Space backdrops](../docs/UI_BEHAVIOR.md#windows-space-backdrop-transitions-18-december-2026), 18 December.** Switch between a solid Space and a gradient Space with opacity and grain. Reverse quickly using the footer or Space shortcuts. Check that editing and swipe preview still respond immediately. Test system animations off and high contrast on hardware. Nick confirmed the transitions on 18 December. The Windows build used main `c82a6c04`, with the Library gestures confirmed in `f0abd146`.

**18 December sidebar review.** [F06 and A03](../docs/UI_BEHAVIOR.md#windows-space-swiping-18-december-2026) now handle horizontal wheel input above the footer. The [latency follow-up](../docs/UI_BEHAVIOR.md#windows-space-swiping-18-december-2026) starts settling before native selection and defers menu construction. Swipe between contrasting themes and stop short to check that the preview restores the original colors. Windows VM checks covered pin alignment, folder hover, diagonal input and sustained scrolling. Verify responsiveness with long tab lists and rapid reversal on a real touchpad. A measurable native pause remains. Confirm touchpad direction and momentum on hardware. Nick confirmed the Space swipe corrections on 18 December after seven host tests and 38 Windows VM checks. Nick confirmed the Library gestures after 33 Windows VM checks on 18 December. The [Library gesture check](../docs/UI_BEHAVIOR.md#windows-library-edge-gestures-18-december-2026) starts in the first Space. Swipe right to reveal Downloads and left in the Library to return. Check that cancelling keeps focus and that returning preserves the live page.

**[F22 and F23](../docs/UI_BEHAVIOR.md#windows-open-pins-and-folder-edits-17-december-2026)** passed isolated checks with an ordinary folder. Collapse a folder with one open pin in both sidebar and Spaces Manager. Open a second pin through preview search and press Ctrl+W. Check Escape on rename, then Enter or focus loss. Still open are provider-backed Live Folder changes, IME and lock transitions. Multiselect and group close remain deferred by the release plan.

**Mac and Windows review · 15 December 2026.** Start here for Windows tasks. Use the [Settings map](windows-settings-parity.md#current-position) for individual controls and the [desktop audit](../docs/DESKTOP_PARITY_AUDIT.md#feature-and-workflow-matrix) for stable feature IDs. The [release plan](desktop-parity-release-dec22.md#delivery-board) tracks broader gates. This queue proposes the next checks. It neither schedules a release nor treats a successful build as acceptance.

**Where to resume.** The Settings window is confirmed. Test the two installed service features against real usage before expanding them. For **F20 and F21**, sidebar Copy Link and Mute/Unmute are confirmed. Nick confirmed Edit Pinned Page and the title correction on 16 December. Nick confirmed the shared Phosphor and emoji picker on 16 December. Nick confirmed sidebar Share on 16 December. Nick confirmed Website Profile on 16 December. Nick confirmed Move to Space on 16 December. Nick confirmed Essential return and pin history on 16 December. Nick confirmed the shared Windows prompt and Space pin reset on 16 December. Nick confirmed existing-window transfer on 16 December. Nick confirmed split closure with unsaved changes on 16 December. Nick confirmed selected-pane Page Actions on 17 December. Nick confirmed sidebar download opening and missing-file status on 17 December. Nick confirmed Media focus and private Library on 17 December. Next is Space VPN routing (F64). A failing ownership or data-preservation check takes precedence.

| Order | Status and work | Smallest useful test and exit |
| --- | --- | --- |
| 1 | **Ready for Nick** · Live Folders, desktop F30 | Connect one feed and one signed-in service. Attach the same source to two Spaces on one profile. Refresh, pause and disconnect, then switch to an unrelated profile. Preserve saved pins on errors. Record provider-specific failures against Settings F01–F03. |
| 2 | **Ready for Nick** · Dynamic Essentials, F31 | Customize the view, limit and account. Disable a service in one Space, change the attached profile and sign out. Confirm the other Space is unchanged and no previous account’s items appear. Verify music only observes an existing player. Settings E01–E03. |
| 3 | **Confirmed** · tab and pin menu actions, F20–F21, U01 | [Copy Link](../docs/UI_BEHAVIOR.md#windows-sidebar-copy-link--15-december-2026) was confirmed on 15 December after nine isolated ARM64 checks covering background rows, pins, Essentials, cancellation and both split panes. [Mute and Unmute](../docs/UI_BEHAVIOR.md#windows-sidebar-tab-audio--15-december-2026) passed 18 Windows ARM64 checks on 16 December. Nick confirmed on 16 December. Mute requires sound from the target tab. Unmute stays available when paused. [Edit Pinned Page](../docs/UI_BEHAVIOR.md#windows-saved-pin-addresses--16-december-2026) and Replace Pinned URL with Current passed 23 isolated Windows checks on 16 December after correcting stale saved titles. Nick confirmed both actions on 16 December. [Change Icon](../docs/UI_BEHAVIOR.md#windows-sidebar-tab-icons--16-december-2026) uses the same Phosphor and emoji picker for tabs, pins, Essentials, folders, Spaces and profiles. It passed 35 isolated Windows checks and Nick confirmed it on 16 December. [Share](../docs/UI_BEHAVIOR.md#windows-sidebar-share--16-december-2026) passed 24 Windows ARM64 checks and the data package regression. After an initial stall, seven consecutive system sheets opened with the expected title and URL. Installed, verified and confirmed by Nick on 16 December. [Website Profile](../docs/UI_BEHAVIOR.md#windows-sidebar-website-profile--16-december-2026) passed 22 isolated Windows checks including both split panes, sign-in isolation and canceling a page unload. Installed, verified and confirmed by Nick on 16 December. [Move to Space](../docs/UI_BEHAVIOR.md#windows-sidebar-move-to-space--16-december-2026) passed 22 Windows ARM64 checks across ten isolated sessions. The sidebar follows the moved tab. Manager preserves the current view for an existing destination. Installed, verified and confirmed by Nick on 16 December. [Essential return and pin history](../docs/UI_BEHAVIOR.md#windows-essential-return-and-pin-history--16-december-2026) passed 26 isolated checks on Windows ARM64. Installed, verified and confirmed by Nick on 16 December. [Aven prompts and Space pin reset](../docs/UI_BEHAVIOR.md#windows-aven-prompts-and-space-pin-reset--16-december-2026) passed 23 isolated Windows ARM64 checks. Nick confirmed the result on 16 December. Remaining platform and accessibility checks are listed there. |
| 4 | **Correctness checks** · F01–F03, F28–F29, F48, U09/U11 | Existing-window transfer passed the draft, history, Escape and refused-drop checks on 16 December. Single-pane and inactive-group closure passed the [unsaved-page checks](../docs/UI_BEHAVIOR.md#windows-split-closure-with-unsaved-changes--16-december-2026) on 16 December. The active group passed the late cancellation and retry checks on 19 December. Keep expanded tear-off and bulk close separate. |
| 5 | **Verification** · F39, F54–F56, F65–F76 | [Selected-pane Page Actions](../docs/UI_BEHAVIOR.md#selected-split-pane-on-windows) passed Windows checks for HTTP, HTTPS, notification ownership, private isolation and focus on 16 December. The 17 December split run verified two synthetic logins, fill, account-specific update and cross-origin isolation. [Sidebar download checks](../docs/UI_BEHAVIOR.md#windows-downloads-hover-file-opening--11-december-2026) passed on 17 December for click, Space, a missing file and a new download without opening Library. [Media focus and private Library](../docs/UI_BEHAVIOR.md#windows-media-focus-and-private-library--17-december-2026) passed 15 checks for page continuity, focus, reopening and synthetic clipboard isolation on 17 December. |
| 6 | **Separate implementation** · F64, Q05 | Space VPN configuration is local and inactive. Resolve helper transport, login, browser routing and acknowledgement before enabling it. Test two Spaces sharing a profile, explicit direct vs blocked behavior, loss of the helper and no implicit reconnect. Keep traffic controls unavailable until proven. |
| 7 | **Named follow-ups** · F05–F08, F22–F27, F34–F43, F60–F62, F88–F90 | Work through the remaining organization, page tools, playback and lifecycle gaps below. Keep the [release deferrals](desktop-parity-release-dec22.md#deliberately-later) explicit. Import and backup restore resume only with onboarding. |

### Status by workflow

| Desktop audit IDs | Already present | What is still open |
| --- | --- | --- |
| F01–F09 · windows and sidebar | Regular child windows, restore, quit warning and tab-opener return. [SidebarSpaces.h](../platforms/windows/WinUI/SidebarSpaces.h) has a selected-tab reveal control. | Verify combined restore and unload veto across windows. [SpacePicker.h](../platforms/windows/WinUI/SpacePicker.h) scrolls horizontally. Check edge cues and automatic Space reveal separately from tab reveal. Mac [interactive swipe](../platforms/macos/Sources/AvenUI/SidebarSwipe.swift) and full backdrop transitions remain gaps. |
| F10–F18, F93 · Spaces and profiles | [Spaces Manager](../platforms/windows/WinUI/SpacesManager.h), profile editing and password-backed protected Spaces. Ordinary archival still calls `ArchiveInactiveProfileTabs`. | Check all entry points, conversion/removal and relock with retained pages. Real Windows Hello remains unqualified. The archive setting was removed from Profiles. A Space-specific editor and data scope remain unresolved. |
| F19–F29 · tabs, pins and folders | Pin return, placement, rename, duplicate, folder preview and [ordinary-tab window drag](../platforms/windows/chromium/tab_window_drag_bridge.h) exist. | Compare [Mac selection](../platforms/macos/Sources/AvenUI/TabSelection.swift) and [tab layout](../platforms/macos/Sources/AvenUI/TabSidebar.swift) against `UpdatePinnedTabMenu` and `AddPinnedPlacementItems`. Check collapsed folders with open pins, group targets, dwell and cancellation. [Group actions](../docs/UI_BEHAVIOR.md#windows-sidebar-tab-selection) passed regular-sidebar checks on 19 December. Verify private, manager and split-pane coverage separately. |
| F32–F43 · commands and page tools | Shared shortcut editor, regular/private Find and Copy URL, private Site Actions, certificate inspection on eligible regular pages, DevTools and session debugging. | [Windows command admission](../core/Sources/AvenCoreDesktopBridge/DesktopShortcuts.swift) still excludes Open File. Regular Reader is confirmed. Translation remains open. Verify split captures, wallpaper, clipboard and PNG picker output. |
| F44–F54 · splits and previews | Regular divider and grip follow-up confirmed. [Resize controls](../platforms/windows/WinUI/SplitResizeControls.h), [private split surface](../platforms/windows/WinUI/PrivateSplitSurface.h), Quick View ownership, Glance and external routing exist. | The 19 December Windows ARM64 build lacks the private split UI and Core bridge despite the repository sources. Integrate those before testing private layouts and group close. Verify detached layouts separately. Retest two independent Quick Views without reload or replayed entry. Hover confirmation retains a held-modifier caveat. Check external activation latency and destination focus after promotion. |
| F55–F64 · browser services | Regular permission and password prompts, ad/tracker blocking, per-host exceptions and web transparency. | Verify actual device and OS consent, address updates and real provider login flows. Compare [extension actions](../platforms/macos/Sources/AvenUI/ExtensionActions.swift) with real extensions. [Windows live playback](../platforms/windows/WinUI/SidebarPlayback.h) and Google Meet PiP are confirmed. Verify Narrator and other providers. No protected-playback claim. |
| F65–F77 · Library | Regular completed-file activation was confirmed. [Downloads](../platforms/windows/WinUI/DownloadViews.h) includes the later hover-open fix. [Media](../platforms/windows/WinUI/MediaPanel.h) and archive paths exist. | Nick confirmed regular hover opening on 17 December. Check private and secondary file activation, file replacement, physical drag targets, real clipboard producers, re-lock purging and archive actions. Respect deliberate folder and OCR differences. |
| F78–F92 · setup and lifecycle | Settings, bookmark import, portable export, recovery-folder reveal and update controls have bounded acceptance. | No Windows setup tour or complete backup restore. Check About, notices, release notes, update badge and signed replacement/rollback. The optional Mac identity group has no Windows host. ARM64 VM checks do not establish x64 or OS-floor support. |

### Settings crosswalk

Settings IDs belong to their own map. **Settings F01** means Live Folders, while **desktop F01** means regular windows. The old Windows R00 Split label is unrelated to release R00, the artifact gate.

| Settings rows | Desktop IDs | Decision |
| --- | --- | --- |
| S00, G01–G08 | F02–F04, F58–F59, F78–F79, F89–F91 | Preserve the new header, startup and General behavior. Update distribution still needs release testing. |
| G09 | F78 | Optional Your Aven identity and recovery. Keep distinct from profiles and sign-in to websites. |
| P01, P02–P03 | F64, F57 | VPN configuration only. Blocking and exceptions are confirmed separately. |
| R01–R09, A01–A04 | F14, F18, F56, F80–F81 | Preserve browsing profiles and autofill. Keep R05, R06 and R09 out of Settings. |
| L01a–L06 | F49–F54, F82, F91 | Glance, previews, routing and website profiles. Keep the two VM input caveats. |
| F01–F03, E01–E03 | F30–F31, Q10 | Installed local candidates. Record hands-on results separately. |
| K01, I01 | F34, F83 | Confirmed shortcut editor and app icon. Missing command implementations remain open. |
| D01–D07 including D04a–d | F41, F84–F87 | Haptics omitted. Debugging, profile settings, bookmark import, export and recovery-folder reveal are distinct from onboarding and restore. |

### Evidence boundary

The review compared Aven’s Mac sources at `31e50bc9` with Windows `eae28571`, its pending integration changes and selected pinned host build inputs. The Windows ARM64 delivery record identifies UI `8FF8DC5B`, native `3FCB06E5` and Core `68A9C8F2`. The header commit excluded service implementations. The subsequent integration includes them at Nick’s request, with hands-on verification still pending. Local reports under `.local/windows-{integrations,vpn-ui,vpn-scroll,settings-shell,settings-caption}/` describe different builds. Preserve those boundaries when repeating a test. See [Settings evidence](windows-settings-parity.md#evidence-and-status) and [worktree rules](../docs/PLATFORM_DEVELOPMENT.md).

## Historical queue and evidence through 7 December 2026

The entries below preserve dated reproduction reports, acceptance and original build constraints. Use the queue above for current priorities. Old instructions to start, defer or retest a task apply to their recorded build only. Receipt paths below are relative to the original build host checkout. Those local files are outside the tracked repository.

Nick renewed sequential Windows parity delivery on 5 December: recheck the
existing implementations, work in priority order, rebuild and relaunch Windows
Aven after each fix, and mark a gap complete only after his confirmation. Aven
macOS supplies the behavior, design, animation and transition reference. Provide
a short test path and wait for Nick's result before starting the next feature.
Build/test success is not human acceptance.

The newer [ranked delivery plan](desktop-parity-release-dec22.md#ranked-scope)
supersedes the historical batch order below. Recheck each applicable Windows gap
in the owning source and delivered build before implementing it; the December 1
audit's missing statuses are a snapshot, not a rewrite list.

| Order | Current work | Status and exit |
| --- | --- | --- |
| R00 | Regular-window Split layout, hover and motion fixes. | **Completed — Nick confirmed “ok, it's fine now” on 6 December**, running Native `3D7070FA…` / WinUI `1C452BC5…`. Proceed to R01. Private/detached scope and broader environment qualification remain separate R04 work. |
| R01 | Session preservation, page ownership, quit/restore and offered browser trust flows. | **In progress — quit delivery confirmed by Nick on 6 December:** regular app-menu Quit Aven, the native popup that keeps web content visible, last-regular-window X routing and coordinated owner preparation/retirement are installed as Native `27674EB2…` / WinUI `00A76521…` / Core `F5B7705A…`. Actual Windows dialog, X, veto, all-owner exit, cold restore and preference checks pass. F39 regular-window certificate inspection is now implemented and freshly installed as Native `06F53AF5…` / WinUI `E1D72A33…`, confirmed by Nick on 7 December (“works”); existing connection classification was reused. F55 regular-window permission prompts and the quiet-request indicator were confirmed by Nick on 7 December (“works. let’s go with the next one”). F56 regular password save/update/fill was confirmed by Nick on 7 December (“works. let’s go to the next gap”). F68 regular Downloads completion and double-click opening were confirmed by Nick on 7 December after the shared-folder correction. Continue with R02 common command routes; broader R01 owner and environment qualification remains open. This does not close all R01 work; the observed cross-window transfer failure remains recorded separately. |
| R02 | Common commands and tab/folder actions. | **Private Find and shared Find field refinement completed for the delivered scope — Nick confirmed 7 December (“works correctly now”).** F35/F37 private-window Find/Next/Previous and the regular/private field padding, focus outline and click behavior are accepted on Native `75D45ACD…` / WinUI `19235113…`. Fifteen lifecycle and focused pointer/editing checks passed; fresh installed PID 10660 was verified. **Regular-window Copy Link completed for the delivered scope — Nick confirmed 7 December (“works”).** Native `4499008B…` / WinUI `85EADA54…` passed focused native and five live Windows checks, then freshly relaunched Personal Aven as PID 5896 with loaded hashes verified. Placement follows Nick’s 7 December correction; the command-editor lifecycle now refreshes toolbar availability. See `.local/windows-address-copy/` and `.local/windows-e2e/windows-address-copy/`. Nick then requested a shorter address field, Copy before the field, content-aligned navigation that moves when narrow, and a fitting minimum width; that title-bar refinement is **completed — Nick confirmed “works. confirmed” on 7 December**. UI `CCC95FA1…` passed controlled geometry and live regular/private layout, minimum-width, keyboard and Copy Link checks; Personal Aven was normally restarted as PID 7580 with loaded hashes verified. See `.local/windows-titlebar-layout/` and `.local/windows-e2e/windows-titlebar-layout/`. **Regular Copy URL keyboard route (F34/F43) completed for the delivered scope — Nick confirmed 7 December (“works”).** Native `07679454…` passed source regressions and seven Windows interaction checks; Personal Aven was normally restarted as PID 11124 with loaded hashes and foreground verified. The delivered producer lacks the newer shortcut editor, so this connects fixed Ctrl+Shift+C through the existing native route; configurable bindings remain open. Toast content sizing and clickable Duplicate/background-link feedback are freshly installed as Native `E0B2948D…` / UI `A0F00B8C…`, pending Nick’s confirmation. Five live checks passed and Personal Aven was normally restarted as PID 11472 with loaded hashes and foreground verified; see `.local/windows-action-toast/`. Private/auxiliary copy, remaining common menu/shortcut/tab/folder routes, auxiliary Find and broader environment qualification remain open. |
| R03 | Settings-led feature parity. | **Current priority, 7 December:** [Settings map](windows-settings-parity.md). Nick requested all Settings sections first, including honest placeholders for partial/missing features, followed by feature-by-feature implementation and confirmation. This explicitly supersedes hiding disconnected controls. |
| R04 | Remaining split workflows. | Preserve the implemented resize model and primary results; qualify supported owners and fix concrete pane-action gaps. |
| R05 | Library, downloads and Media. | Reuse existing implementations; close one actual input, focus, file-action or continuity gap at a time. |
| R06 | UX and motion within each feature. | Compare with Aven macOS, preserving native Windows input/accessibility and reduced-motion behavior. No separate decorative batch ahead of correctness. |

**Back-to-opener completed for the delivered regular-window scope — Nick confirmed “works. let's go to the next one” on 7 December.** Native `6526F694…` passed five live Windows cases and was normally relaunched as PID 2308 with loaded hashes and foreground verified. The extra Back step follows normal history and close consent, returning to the exact live opener. Evidence and acceptance are recorded in `.local/windows-opener-back/`. Resume R02 with fixed page-zoom keyboard routes; existing Page Actions zoom is already implemented, while configurable shortcuts and private/auxiliary qualification remain open.

**Shared hotkey controller and delivered Windows editor completed — Nick confirmed “confirmed” on 7 December after the toolbar/scroll follow-up.** Core now owns platform defaults, resolution and platform-specific overrides; Windows Settings, dispatch and menu hints consume it. Unsupported actions are hidden. The delivered scope passed 4 controller, 8 bridge and 3 actual-source tests plus 20 initial Windows runtime checks. Mac consumer integration was delivered by the macOS chat; its native recorder/global-hotkey checks and Linux integration remain separate work.

**Shortcut scrolling and toolbar availability completed for the reported scope — Nick confirmed 7 December.** The accepted build is Native `7A093976…` / UI `0599E948…` / Core `99984954…`, normally relaunched as PID 4952 with loaded identities verified. The list applies fractional, DPI-calibrated wheel input without an additional tail; Copy Link/Page Actions refresh after tab presentation and visibility changes. The previous toolbar failure was reproduced and the final candidate passed tab switching, Settings focus return, popup/clipboard and minimize/restore checks. Page/list calibration at 200% DPI, both scroll boundaries, capability filtering and recording cancellation also pass. Nick's confirmation accepts the reported physical trackpad feel; mixed-display DPI and broader touch/accessibility/architecture coverage are still separate. Evidence: `.local/windows-page-actions-focus/`, `.local/windows-e2e/windows-page-actions-focus/` and the [behavior contract](../docs/UI_BEHAVIOR.md#windows-toolbar-availability-and-direct-wheel-scrolling--7-december-2026). Continue R02 with existing private/auxiliary command routes before larger new features.

**R02 private-window Copy Link — completed for the delivered scope; Nick confirmed 7 December 2026.** The button sits before the private address field; Ctrl+Shift+C and the shared Copy Current URL override/disable/reset now work in both regular and private windows. Eight Windows ARM64 runtime checks and 13 shared Swift tests pass; the disposable fixture closes normally. The private toast's repeated backdrop replacement was corrected and verified before delivery. Native `A9D7CC62…` / UI `FD68BCA9…` / Core `979FECE9…`; see [behavior and verification](../docs/UI_BEHAVIOR.md#address-bar-and-loading) and `.local/windows-private-copy/`. Nick confirmed Copy Link and identified missing private Site Actions as the next correction; other private/auxiliary commands remain separate.

**R02 private Site Actions and sidebar — completed for the delivered scope; Nick confirmed 7 December 2026.** Private Site Actions and regular/private sidebar layout are accepted after removal of the duplicate Private title label. The final UI `4877E449…` was freshly relaunched as PID 6488 with unchanged Native `50A2EDAD…` / Core `979FECE9…`, the regular profile and 1,250 other package files preserved. Five earlier focused source checks and 11 combined runtime checks passed; the label removal additionally passed the title-layout test, export checks and three focused runtime checks for identity, minimum-width layout and hidden-sidebar actions. Immediate working rollback retained. Evidence and conditional acceptance: `.local/windows-private-label/final.json`; full native UI suite and physical hardware/accessibility were not rechecked.

R07–R09 and the explicitly deferred features retain the newer plan's conditions.
This queue does not authorize changing SDK/protection providers or publishing a
release. The existing user profile, running build, working rollback and active
failed reproduction remain protected during each successor build.

### Current-source reconciliation — 5 December 2026

The December 1 audit remains a historical baseline. This targeted recheck uses
Aven's own current source and the linked build/install records; it does not
establish complete Windows parity or Nick's acceptance.

| Audit IDs | Current evidence | Remaining work / acceptance |
| --- | --- | --- |
| F45, U07, A13 | Divider resizing, proportions, snapping and keyboard controls exist in [SplitResizeControls](../platforms/windows/WinUI/SplitResizeControls.h), the [native adapter](../platforms/windows/chromium/window.cc) and [Core sizing bridge](../core/Sources/AvenCoreDesktopBridge/DesktopSplitSizing.swift). The latest paired candidate is installed. | **Regular-window layout and motion fixes accepted by Nick on 6 December** on Native `3D7070FA…` / WinUI `1C452BC5…`. This confirms the reported pointer interactions; keyboard/accessibility, private integration and broader owner/architecture qualification remain separate. |
| F44, F46, A14 | Native release handoff and queued UI capture-loss cancellation preserve the committed layout; hover recovers without a click. Fixed preview canvas removes repeated native-surface resizing during morphs. | **Regular-window fix accepted by Nick on 6 December** on Native `3D7070FA…` / WinUI `1C452BC5…`. This is not acceptance of all split owners, architectures or animation rows. |
| F28, F29 | Current [tab-window drag bridge](../platforms/windows/chromium/tab_window_drag_bridge.h) and native `PreviewTabWindowDrag`/`CommitTabWindowDrag` routes exist. | **Confirmed by Nick on 16 December.** The [round trip](../docs/UI_BEHAVIOR.md#moving-between-existing-regular-windows) preserved both drafts, the live page and history. Escape and refused drops kept both selections. Check stale destinations, capture loss and empty-source handling separately. General tear-off remains later in the queue. |
| F49, A11, A12 | [QuickView](../platforms/windows/WinUI/QuickView.h) has entry/exit motion, promotion and lifetime handling. [Current behavior](../docs/UI_BEHAVIOR.md#quick-view) records focused regular-window qualification and installation. | Reuse it. Private/auxiliary, interruption, accessibility, DPI and broader current-build acceptance are still separate; the historical unchecked motion batch is not a new implementation request. |
| F03 | [BeginScopedApplicationQuit](../platforms/windows/chromium/application_quit_native.h) is now delivered through regular app menus, including secondary windows, and title-bar X on the last regular window, using optional UI98. The prompt stays above live Chromium content without hiding it, and the 6 December shadow follow-up removes the hard clipped edge; extra-window close retains its normal path. Nick confirmed this bounded delivery on 6 December: “yup, confirmed. go to the next gap”. Private windows, ordinary Glances and regular Quick Views participate. Actual consent/veto/normal exit and final cold restore checks pass; the corrected Native/WinUI pair is freshly installed with the unchanged qualified Core. | **Completed for the delivered menu/last-window warning and live-page prompt scope — Nick confirmed 6 December.** Configurable Quit shortcuts, updater restart, private/Glance Close Current Tab alternatives and absent private/auxiliary previews remain separate gaps. Runtime and installation evidence (`.local/windows-app-quit-delivery/STATUS.md`). |
| F39 | Existing Windows connection classification was already present. Added **View Certificate** through Page Actions for eligible HTTPS documents in primary and secondary regular windows, using the Windows inspector without edit/install controls. Fixed the secondary owner’s Page Actions update/close route. Final ARM64 tests verified two distinct certificates, source-only modality, HTTP exclusion, live document/draft retention, zoom/Escape and normal Quit; installed Native `06F53AF5…` / WinUI `E1D72A33…` with unchanged Core `F5B7705A…`, fresh PID 3104. | **Completed for the delivered regular-window certificate scope — Nick confirmed “works” on 7 December.** The 16 December run verified a regular split certificate, HTTP sibling and private HTTP case. Private HTTPS, dangerous/internal states and broader coverage remain open. Implementation, provenance and fresh-build evidence (`.local/windows-page-security/STATUS.md`). |
| F55 | The pinned regular client had no complete Aven permission presentation or attached request manager. Added originating-page registration, a Chromium prompt adapter and the existing Page Actions popup’s permission state in primary and secondary regular windows. Final ARM64 tests verify notification Allow/Don’t Allow, separate origins, persisted decisions, background hiding without a decision, quiet indicator/manual open/Escape and retained document/draft. Installed Native `C01D7821…` / WinUI `CB96C914…`, unchanged Core `F5B7705A…`, fresh PID 12672. | **Completed for the delivered regular-window prompt scope — Nick confirmed 7 December.** The 16 December follow-up verified requests across two regular panes and a secondary window. The 17 December device run below extends that coverage. Geolocation and physical device grants still need testing. Implementation, provenance and fresh-build evidence (`.local/windows-site-permissions/STATUS.md`). |
| F56 | Existing Autofill settings/manager routes were present, but regular desktop pages lacked Chromium Autofill/password-client attachment and an Aven save/update path. Added secure top-level HTTPS/profile-store admission and the existing Page Actions popup’s credential state. Final ARM64 fixtures verify restart fill, explicit update and restarted updated fill, Cancel, inactive owner hide/reopen, distinct-origin secondary save/fill and preserved page/draft. Freshly installed Native `E3655E65…` / WinUI `299B01A7…`, unchanged Core `F5B7705A…`, PID 4464. | **Completed for the delivered regular save/update/fill scope — Nick confirmed 7 December.** Existing settings/manager routes are unchanged; the 17 December follow-up below covers local multi-login, private and split workflows. Real-site and Windows reauthentication checks remain. Implementation, provenance and fresh-build evidence (`.local/windows-password-prompts/STATUS.md`). |
| F68 | Guarded Open/reveal/preview existed; double-click activation was added. Nick then reported completed rows disappearing in the full drawer. Reproduced with the VM’s Mac-shared Downloads path and corrected UNC capture/verification plus Repository path admission. Final ARM64 checks verify running-to-completed retention, recovery of a previously hidden original, preview/default-app Open after restart, replacement refusal and normal fixture exit. Fresh Native `48D1EF40…` / Repository `2AF96791…`, unchanged UI `1A225C4E…` / Core `F5B7705A…`, PID 12328 and loaded hashes verified. | **Completed for delivered regular Downloads completion and activation — Nick confirmed 7 December, including double-click.** Other network providers, private/secondary owners, permission errors, host-side race stress and broader architectures remain unqualified. Implementation, provenance and fresh-build evidence (`.local/windows-download-completion/STATUS.md`). |

The 5 December paired installation (`.local/windows-e2e/windows-tab-window-drag/split-release-handoff-resize-frame-pair-install.json`)
and its retirement proof (`.local/windows-e2e/windows-tab-window-drag/split-release-handoff-resize-frame-pair-install-retirement.json`)
supersede the older R00 handoffs below. A fresh read-only VM check matched PID
8208, birth ticks `639320803741406501`, a nonzero primary window and the installed
Native/UI/Core hashes above; the process was responding. The release-handoff,
commit-cleanup and resize-UI host suites passed all six tests. These are controlled
regressions, not physical Windows interaction or performance tests.

Fresh-build verification, 6 December: Nick suspected an old runtime. The running
process and desktop shortcut both targeted `C:\Users\nick\Aven Dev\chrome.exe`
with the latest 5 December pair. The fresh host rebuild (`.local/windows-fresh-build/receipt.json`)
recompiled the Native window object, relinked Chromium, and recompiled/relinked
WinUI in the fixed output slots. All phases exited zero; the 137 Native and 1,831
WinUI/provider inputs and pinned tools remained unchanged and compilers retired.
Native/launcher output is byte-identical; WinUI differs only in its two PE
timestamp fields (comparison (`.local/windows-fresh-build/pe-difference.json`)).
The installation continuation (`.local/windows-e2e/windows-fresh-build/finish-install.json`)
verified fresh PID 13196, birth ticks `639321093567378313`, a visible responding
window and loaded Native `B80FC3AD…` / WinUI `D361814D…` / Core `B717731C…`.
Profile data was not inspected or modified by the installer. The initial receipt
write failed before shutdown; the next normal close completed but its retained
`Get-Process` object exposed no exit code. The failed receipt is preserved and
does not establish an abnormal exit. Continuation verified process absence and
unchanged files before replacement. Feature acceptance remains pending.

Split release and hover correction, 6 December: the isolated fixture reproduced
WinUI capture loss arriving before the matching grip release, which canceled the
native drop. The queued, serial-checked capture-loss handler now lets release
finish and still cancels genuine loss. Native hover retries publication when its
pane-control cache is missing. Eight targeted host tests passed. The final
host build (`.local/windows-split-focus/final-build.json`) removed temporary
tracing, preserved the pinned SDK/provider inputs, and retired its compilers.
The final Windows fixture saved a three-column → wide-bottom drop (`.local/windows-e2e/windows-split-focus/drop-final.json`),
retained the prior layout across restart (`.local/windows-e2e/windows-split-focus/final-persistence.json`),
and showed hover controls after restore before clicking a pane (`.local/windows-e2e/windows-split-focus/hover-final.json`).
The exact reported hover failure was not reproduced live; its missing-cache path
is covered by the actual-source regression. The earlier two-pane swap (`.local/windows-e2e/windows-split-focus/drop-release.json`)
passed with the same release fix in the diagnostic candidate.

The final installation (`.local/windows-e2e/windows-split-focus/install-final.json`)
compared all 1,249 unchanged package files, closed the old browser normally (exit
0), and verified fresh PID **11960**, birth ticks `639321124344700450`, and loaded
Native `B66E9500…` / WinUI `97003736…` / Core `B717731C…` from the installed app.
It left the app responding and foreground; the installer did not read or modify
the personal profile. The disposable browser exited normally with its saved
layout intact and its loopback server stopped. **Nick's acceptance is pending.**

Nick's test path: swap two panes; change three columns into two panes above one
wide bottom pane; resize continuously and release; check proportions after a
layout change and restart; click each pane and revisit its grip/hover controls;
cancel one drag with Escape. Report acceptance or the specific failing action.
**No gap has been marked complete by this recheck.**

### Split acceptance and animation follow-up — 6 December 2026

**Latest acceptance:** Nick confirmed the delivered split follow-up on `3D7070FA…` / `1C452BC5…`: “ok, it's fine now. let's continue forward”. R00 is complete for the tested regular-window scope; continue with R01. The dated investigation below records earlier unaccepted states.

- **Completed, Nick confirmed:** top-grip drag keeps the changed split layout.
- **Completed, Nick confirmed:** hover controls work without first focusing a pane.
- **Open:** tile resizing and layout morphing stutter in the delivered Windows build;
  Nick reports Aven macOS is smooth while also resizing Chromium views. Compare the
  actual frame scheduling, native view/layout work and presentation cadence. Keep
  live documents, input ownership, cancellation and reduced motion intact.

Nick's confirmation is “works now”; his immediate follow-up identifies animation
smoothness as the next issue. Keep this Windows Split follow-up ahead of R01.

Follow-up candidate, 6 December: divider handles hide throughout tile dragging
and return after drop/cancel. Escape now cancels while page focus is retained.
Native avoids repeatedly showing an already-visible preview widget; WinUI avoids
resetting unchanged slider limits. Physical cancellation/drop/handle checks and
continuous resizing pass on Native `52F3A33D…` / WinUI `1C452BC5…`.
The fresh paired build is installed and running; the install receipt (`.local/windows-e2e/windows-split-motion/install-final.json`) verifies loaded DLL hashes, normal restart and 1,249 unchanged package files.
Measured callback cost is lower, but frame intervals remain uneven; **smoothness
is still open, and these new fixes await Nick's confirmation**. The clock experiment
that worsened timings was removed. [Behavior and evidence](../docs/UI_BEHAVIOR.md#windows-split-drag-visibility-and-motion-follow-up--6-december-2026).


Aspect-ratio follow-up: Nick confirmed that pointer-following pane dragging is
smooth on `52F3A33D…` / `1C452BC5…`; the placeholder, floating page and other
panes still stutter during wide/short ↔ tall/narrow morphing. This remains R00.
The new candidate keeps a fixed transparent native preview canvas while resizing
the live page inside it. Matched VM traces show median submit-to-presentation
52.85 → 18.73 ms, with 39 → 0 compositor display-size changes; physical and
visual checks pass. **Await Nick's confirmation before closing this gap.**
[Platform comparison and evidence](../docs/UI_BEHAVIOR.md#windows-split-aspect-ratio-morphing--6-december-2026). Fresh Native `3D7070FA…` is installed and its loaded hash verified; installation (`.local/windows-e2e/windows-split-motion/install-canvas-final.json`).

### R01 producer reconciliation — 6 December 2026

The source audit (`.local/windows-split-focus/r01-reconciliation.json`) matched
the mapped Native window and WinUI entry source hashes against the successful
final-build receipt. The delivered Native path still uses `RequestWindowClose`,
which preserves private owners, finishes the Space editor and delegates normal
window close. The app-wide `BeginScopedApplicationQuit` / `ApplicationQuitUi`
candidate is absent from those exact producers. The existing shell lifetime flag
`regular_window_application_quitting` is not that all-owner consent transaction.

The candidate's existing Parts lifecycle and exact private/preview-source host
checks passed on 6 December. These controlled peers exercise ordering, veto,
membership, lease lifetime, retirement and source identity; they neither prove
real Windows beforeunload/UI behavior nor cover the missing private/Glance close
alternative. Preserve and integrate that work instead of writing a second quit
coordinator. Its coherent Core/Native/WinUI dependency and build boundary must be
qualified before offering the next user-test build. The current SDK/provider and
profile protections remain in force. This audit makes no feature-completion or
acceptance claim, and the installed split test build is unchanged.

The Windows Core prerequisite is now qualified on the macOS host using the
existing Swift 6.4.2 host toolchain and matching Windows ARM64 SDK/runtime.
The rebuilt baseline retains all 172 delivered exports and imports. A disposable
Windows fixture passed navigation, exclusive workspace ownership, refused layout
saves and cold layout restoration against both the installed and rebuilt Core.
The existing atomic quit slice then built as Core `8E855E38…`; a Windows fixture
passed private-generation checks, stale membership rejection, real file-write
refusal, atomic save receipts and replay rejection. Its three additional exports
preserve the delivered ordinals. No SDK or protection-provider upgrade was made.

These checks do not qualify Native/WinUI consent, page retirement or browser quit.
The new Core has **not been installed**. The next work remains integrating the
existing coordinator with the delivered window/UI owners, followed by a fresh
paired build and real Windows quit/restore tests. Evidence and provenance:
Core delivery notes (`.local/windows-app-quit-delivery/STATUS.md`).

### Earlier R00 handoffs

The first delivery uses the complete rebuilt Chromium cohort. A pre-install
comparison found 550 non-primary files that also differ from the installed
baseline, including the executable, base library and resources. Replacing only
Native/UI/Core was rejected before execution. Install the coherent candidate
with normal shutdown and a reversible same-volume directory swap; preserve the
separate persistent profile and exact previous app. No mixed-cohort runtime is
an accepted baseline.

Current handoff, 4 December: installation and relaunch (`.local/windows-e2e/windows-tab-window-drag/first-parity-whole-cohort-install-r3.json`)
left installed Aven PID 9560 running with Native `AA95ED37…`, WinUI `31282951…`
and Core `B717731C…`. The previous app closed normally; the complete candidate
and previous-package file, directory and access checks passed. The previous app
remains retained for Nick's test. The earlier launcher-policy failure was restored
and then corrected by invoking the verified existing launcher source in memory;
Windows execution policy was unchanged. This is delivery evidence, not Nick's
visual or feature acceptance.

Nick's subsequent test reported that the top grip cannot drag, hover controls
disappear after focusing a pane, and the divider and Chromium pages jitter during
continuous resizing. The next check must exercise those actions directly and
sample geometry during movement, rather than relying only on settled endpoints.

Manual handoff, 4 December: Nick chose to test the rebuilt candidate after the
automated runs stopped during setup without reaching those three interactions.
The manual-preview installation (`.local/windows-e2e/windows-tab-window-drag/split-interaction-manual-preview-install.json`)
left PID 13248 running with Native `8B30AA0F…`, WinUI `BAC2C6C2…` and unchanged
Core `B717731C…`. Normal shutdown, loaded modules, the two-file replacement and
the 1,249 unchanged files passed their checks; the prior pair and known rollback
are retained. Automated interaction and visual-smoothness acceptance remain
unverified. Nick's follow-up confirms that resizing still lags and that pane
dragging animates between slots rather than following the pointer; the reported
lost state is pane size/layout. R00 remains open and R01 has not started. The
next Native-only successor reuses Aven's own live-page drag preview, keeps that
preview current across repeated moves, and flushes pending native page layout
before publishing the resize indicator. Host Core sizing regressions and focused
ASan/UBSan drag/resize peers pass; installed interaction acceptance remains open.

Latest R00 handoff: the Native-only follow-up (`.local/windows-e2e/windows-tab-window-drag/split-pointer-native-preview-install.json`) is installed and running as PID 12372, Native `EB198A29…`, with the existing WinUI and Core. It adds the live-page drag preview and native page-layout flush before divider publication. The other 1,250 portable files and the separate working rollback are preserved; the preceding Native is retained for reversal. Host regressions, Native compilation and static/load compatibility checks pass. Nick reports that both swapping panes and changing three columns to a bottom-wide arrangement revert on release. The release/commit failure is the current R00 priority; proportion retention and resize smoothness remain unaccepted. R01 remains held.

Prepared **30 November 2026** from the user's requested order and Aven's own source.
This is a source-derived implementation/provenance record, not a new live-observation report.
Implementation order is **Quick View motion → finish Split View → Traffic Control → hover link preview → all Settings**.
Browser-data import and onboarding are excluded. Aven backup export/restore, including scheduled-restore cancellation,
are included. No macOS or Linux source changes, private-Space crypto changes, or Hello/API2 promotion are authorized
by this plan. Shared Core additions must preserve existing persistence and other-client contracts.

## Original scope, baseline and status vocabulary

- **E — existing:** an applicable implementation is present; its exact coverage is stated separately.
- **S — source-only:** prepared code, model or optional capability exists without matching Windows delivery proof.
- **M — missing:** the pinned Windows UI, adapter or operational behavior is absent.
- **U — runtime unverified:** source review does not establish the current runtime's behavior.
- A control is complete only when its saved value changes the intended working feature and survives the appropriate
  refresh/restart. Do not ship display-only toggles, fabricated success, or enabled controls over absent adapters.
- Unsupported platform facilities, such as drag haptics, require an honest capability difference with an explanation;
  do not quietly omit them or simulate their success. Preserve native input, accessibility, system dialogs and colors.
- Follow `AGENTS.md`, `DESIGN.md`, `docs/CODE_STYLE.md` and `docs/UI_BEHAVIOR.md`. Each implementation batch updates its
  observable behavior and provenance documentation; this planning change writes only this file.

The qualified installed starting tuple is Windows ARM64 **WinUI A4986FCD… / Native E9040C0B… / Core 4BB7C13D… /
SDK BEBBAD21… / shared font E9B78086…**, with the existing API1 boundary. Installed process 15368 was left running
by the preceding footer-menu delivery; process identity must be checked again before any operation.
The source-cohort authority is F7083A21… (`.local/windows-e2e/windows-footer-space-menu/source-plan-editor-close.json`)
and the 79B7D0E1… installation receipt (`.local/windows-e2e/windows-footer-space-menu/actual-footer-ui-install.json`).
The earlier complete rollback and independent F1B7785F… UI rollback remain distinct assets.
Current canonical files can contain unpromoted Hello/API2 drafts, and a later producer tuple is not this baseline.
Resolve the exact E904 native source/overlay closure before a native rebuild; do not reconstruct it by guessing.
No settings inventory claim establishes that a canonical source file was compiled into E904.

Reuse the existing fixed Windows ARM64 producer and `aven-build/staging/windows-arm64-release` staging locations.
Keep one current testable runtime, one known-working rollback and only the still-needed failed reproduction.
Record source/input hashes, compile/ABI/runtime receipts and deliberate retirement decisions instead of growing
per-feature runtime, SDK or source mirrors. Never replace live files, weaken ACL/independence checks, or touch profiles
to simplify installation. Refresh only the cohort components changed and qualified by the batch.

## Original batch specifications

These original test cases retain their historical checkbox states. Use the [current workflow table](#status-by-workflow) and [Settings decisions](windows-settings-parity.md#feature-map) before reusing a scenario. Omit Documents and profile archive controls, and leave import and restore for onboarding.

### 1. Quick View motion and presentation lifetime

- [ ] Keep source ownership, regular/profile/private boundaries, layout admission, unload approval and live-page
  transfer rules. WinUI `QuickView::Open` currently shows immediately and `Close` destroys immediately; the native
  retire path destroys the Chromium widget before UI close, so a shell-only fade is not the complete fix.
- [ ] Integrate a bounded UI/native presentation phase and compositor motion so the live source remains mounted,
  dimmed and inert; the preview becomes visible/focusable at the correct phase and closes in reverse only after
  unload approval. Cancellation, owner retirement and callback reentry must finish exactly once.
- [ ] Preserve live-page maximization/promotion and source focus return. Publish and verify a real click origin if
  supported by the bridge; the existing RECT alone does not prove click-origin parity. Do not claim it until tested.
- [ ] Record Windows values at their implementation. Aven's own Mac `QuickViewPresentation` reference uses 240 ms
  cubic `(0.22, 1, 0.36, 1)`, a 75% × 95% source-area card, origin scale 0.08, and source scale/opacity 0.96/0.6;
  these are Mac source values, not measurements from imagery or implicit Windows acceptance numbers.
- [ ] AC/tests: physical entry, close, unload refusal, rapid/repeated entry/close, close before entry completes,
  source draft/identity retention, live preview input, maximize, owner move/resize/DPI, modal interruption and normal
  teardown. Reduced motion has no spatial interpolation and preserves the same outcomes. Capture the actual
  Chromium content and shell together; a compositor/unit test or final still image alone cannot qualify motion.

### 2. Finish Split View

- Existing E/S/U: `SplitBoard` and native `ReadPinnedSplitRequest`, `PreparePinnedSplit`, `CommitPinnedSplit`,
  `PublishPinnedSplitControls`, `ObservePinnedSplitPointer`, `PreTranslateSplitShortcut` plus `DesktopSplit` already
  implement layout/menu/move/rotate/detach/dissolve/close, command-bar Add Split and a 120-ms HUD.
- [ ] Preserve and qualify 2–4 live panes, compatible horizontal/vertical/column/spanning/grid layouts, selected
  focused pane, pane-local navigation/tools and sidebar group/segments. Keep identities and drafts intact.
- [ ] Complete missing grip drag, incoming sidebar-tab drop over web content and prospective arrangement/slot
  preview before release. Aven's Mac source starts grip drag after 5 points; record the Windows client threshold.
- [ ] Complete layout rearrangement motion; the Mac reference is 160-ms ease-out, with immediate reduced motion.
  Unsplit retains the tab; Save/unload veto must refuse the whole operation without partial mutation.
- [ ] AC/tests: every supported 2/3/4-pane layout, add/move/reorder/cancel, existing group plus new tab, keyboard and
  pointer controls, refusal without partial mutation, minimum window, left/right sidebar, reduced motion, profile
  isolation, close/unsplit and restart persistence. Distinguish source/compile checks from real multi-page input.

### 3. Traffic Control and external link routing

[Windows Settings L06](windows-settings-parity.md) was confirmed on 14 December 2026.
The Windows editor omits the URL tester at Nick's request. The
[verification notes](../docs/UI_BEHAVIOR.md#windows-traffic-control--14-december-2026)
distinguish the confirmed flow from additional edge cases below.

- [x] Reuse `TrafficRule`, `TrafficRulesDraft`, `Workspace.trafficSpace` and the existing Glance/profile routes.
  Provide the working Windows external-URL/default-browser activation adapter as well as the Settings editor.
- [x] Add enabled rules; Host/URL contains/URL starts with/URL equals; pattern and destination Space; up/down/remove;
  ordered first-match behavior; fallback Glance/current/named Space; draft save/cancel/validation.
- [ ] Preserve exact-host Website Profile rules separately from Traffic Control's host/subdomain match. Ordered
  first enabled matching rules are case-insensitive and precede Glance/chord/fallback decisions. Save/Return validates
  every draft, including disabled rules; Cancel discards; missing saved targets are filtered when loading the draft.
  Locked/profile admission remains authoritative; stale targets never silently select another Space.
- [ ] AC/tests: external activation reaches the chosen profile/Space, first-match ordering, disabled rules,
  case-normalization, all match modes, missing/locked destinations, fallback, invalid/non-web URL, cancellation,
  concurrent Space removal, restart and existing Glance behavior.

### 4. Modifier-held hover link preview

- Starting status M/U: no Windows hover card/backend was found; this is distinct from existing Quick View and Glance.
- [ ] Reuse `HoverPreviewTarget`, existing page ownership and corrected Quick View lifetime. Observe eligible HTTP(S)
  links, configured modifier and dwell; recheck real pointer, focused source window/document/profile and modal state.
  The Mac source uses 400 ms and a maximum 348 × 204 + 32-point title card; record Windows values in its client.
- [ ] Present an inert, edge-clamped cursor card with loading/failure/live states, no pointer or accessibility page
  interaction, and no page focus/selection/action. Retire for link/source/window/modal changes. Modifier release alone
  may retain the existing card; do not replace that behavior with unconditional release cancellation.
- [ ] Shift-click or Shift plus the configured modifier promotes the same live page into Quick View without reload;
  a drag or more than 2 points of press movement cancels promotion in the Mac reference. Preserve profile/network
  Space and cross-profile confirmation/reopen boundaries.
- [ ] AC/tests: modifiers/off, dwell/recheck, movement/leave/release semantics, source navigation/tab/Space/owner loss,
  stale callbacks, edges/DPI, inertness, same-page promotion/no reload, press/drag cancellation, failure and reduced
  motion. Use synthetic owned pages and retain the explicit accessible Quick View command path.

### 5. Settings shell, preference bridge and General

- [ ] Expose all ten Settings sections with native navigation, independent scrolling, headers, errors, keyboard
  dismissal and locked-profile gates. Reuse current `SettingsWindow` and its owner/profile/lifetime patterns.
- [ ] General and Site Transparency controls in the [Settings map](windows-settings-parity.md#feature-map) must change real persisted preferences and
  runtime effects. Keep the working sidebar/full-URL behavior and regular-child capability differences.
- [ ] Extend existing shared preference/intents only as needed. `DesktopBrowserPreferences` currently exports only
  `showFullURL` and `quickViewShiftClick`; decoded Core fields alone do not provide a Windows operational adapter.

### 6. Profiles, Passwords & Autofill, Links

- [ ] Retain working custom providers and optional native Search/Downloads; complete profile management, profile
  preferences, archive/data actions, managed autofill and Chromium management destinations. The 30 November
  Profiles93 source candidate connects these controls plus guarded automatic archive and regular/private
  New Document effects; Core/host checks and prepared fixtures are recorded in the task receipt. Windows build,
  actual browser/profile/policy/restart and accessibility qualification remain pending; this checkbox stays open.
- [ ] Expose the completed Glance/Quick View/Website Profiles/Traffic Control behavior in Links. Never count the
  old non-pinned prototype's Links screen as pinned-client parity.
- [ ] AC/tests: exact selected profile throughout async operations and dialogs, managed/unavailable/loading states,
  effective-native readback after success/refusal, composition, cancelled destructive actions, old callbacks after
  profile/owner replacement, background refresh preserving drafts/focus, durable save and actual browsing effect.

### 7. Shortcuts, application icon and Advanced

- [ ] Reuse shared shortcut normalization/catalog/conflict rules; add native recording and complete operational
  rebinding. Keep persisted keys/modifier compatibility while displaying Windows conventions.
- [ ] Connect icon variants to the Windows window/taskbar capability; state any genuine platform limitation.
- [ ] Complete debugging permissions/status, profile Chromium settings, export/backup restore/cancel/recovery-folder
  actions and capability-aware haptics. Import Browser Data and onboarding remain excluded.
- [ ] AC/tests: shortcut conflict/disable/reset/restart and actual dispatch; session-only debugging with approvals
  and policy limits; no fake endpoint; correct profile destinations; file-dialog cancel/failure, private-data export
  exclusion and recovery-safe restore. Do not change private-Space encryption or credential formats.

### 8. Privacy, content blocking and web transparency effects

- [ ] Connect shared blocking policy to the existing licensed filter engine on Windows, then expose working global
  controls/exceptions. Connect transparency/CSS application and style-update fetch/cache before enabling their UI.
- [ ] AC/tests: known owned ad/tracker requests with independent categories and exact-host exceptions, different
  profiles, reload effect, CSS inheritance/reset/invalid-size handling, update failure/offline/cancel, persisted
  automatic-update policy, attribution and missing-runtime capability handling.

### 9. Live Folders, then Dynamic Essentials

- [ ] Reuse shared service/configuration/parser/reconciliation policy. Supply Windows profile/account-checked
  session reading, fetch/scheduling and credential storage adapters; do not port Mac Keychain calls or show token
  fields that cannot safely save/use their value. Existing ordinary folder/tile rendering is not service support.
- [ ] Complete Live Folders before reusing the same scoped data for Essential previews. Keep partial website lists
  partial; preserve user order, dismissed state, unrelated pins and opened pages. Preview cache stays session-only.
- [ ] AC/tests: all advertised services in the checklist, signed-in/signed-out/token/feed paths, profile/account
  isolation, locked/private refusal, server changes, pause/refresh/disconnect, incomplete pagination, stale replies,
  source removal, retained cached entries, restart rules, hover without actions and explicit item/media actions.

### 10. Space VPN

- [ ] Reuse shared route/conflict/disconnected-traffic policy; independently implement Windows configuration,
  OpenConnect/helper lifecycle, OS credential storage, browser authentication and profile/Space routing adapters.
  Keep browser profile ownership intact and fail closed where required; connection UI alone is insufficient.
- [ ] Complete all VPN controls below only when their transport capabilities exist. Keep this work independent of
  protected-Space crypto/Hello and record vendor/component redistribution questions before publishing.
- [ ] AC/tests: scoped TCP/UDP/DNS, supported IP families, conflicting shared-profile requirements, disabled/missing
  connection, auth cancel/failure/expiry, reconnect/disconnect, network/sleep/owner changes and stale flows. Record
  unsupported capabilities honestly; a connected status or successful login is not routing/leak qualification.

## Complete Settings control and feature checklist

Use the [Windows Settings feature map](windows-settings-parity.md#feature-map) for the current controls, status and exceptions. The [crosswalk](#settings-crosswalk) maps it to the desktop ledger. This replaces the duplicate November control list, whose entries predated the Documents decision, Space-scoped Essential preferences, the Windows integration batch and the onboarding deferral.

## Common acceptance and delivery gate

- [ ] Each batch has a small task-owned change, focused shared/native/component checks and actual Windows browser
  verification for live-page/input/effect claims. Extend existing fixtures instead of adding a parallel framework.
- [ ] Exercise keyboard/pointer, names/roles/focus, cancellation, unavailable/managed/loading/error/empty states,
  light/dark, minimum window, left/right dock and reduced motion where applicable. Test current DPI and transitions;
  retain x64/minimum-Windows/private/full-assistive-technology gaps until separately verified.
- [ ] Settings async operations retain the original profile, owner and current permission; stale callbacks refuse.
  Destructive prompts default to cancellation. Save/refusal rereads effective state, never invents rollback success.
- [ ] Match source hashes, optional-table ABI/exports, native/Core/WinUI/assets/SDK before staging and after install.
  Native builds use the verified source cohort, excluding unrelated drafts. No broad format/fix or unrelated edits.
- [ ] Confirm normal previous-browser exit, verified successor modules and visible usable startup, retained profile
  identity, independent rollback and no unfinished test actors. Do not read/reset real profiles to manufacture proof.
- [ ] Retain failed/partial proofs separately from later passes; update docs with the actual evidence and limits.
  Required copyright/license/asset/trademark/dependency/vendor checks remain a separate pre-publication gate.

## Source and provenance register

Research date: **2026-11-30**. All sources below are Aven-owned source/documentation or its own build/test receipts.
No proprietary internals, extracted third-party implementation, REA, copied UI assets or image measurements were used.
The inventory was read-only; the only planning artifact written is this file. Hashes below are SHA-256 prefixes of
the inspected canonical files; the F708 cohort receipt separately records exact qualified build inputs. Hash drift
requires a fresh scoped review and does not authorize rebuilding unrelated canonical changes.

| Aven source | Inspected identity | Functions/types used as behavioral or implementation reference |
| --- | --- | --- |
| `platforms/macos/Sources/AvenUI/QuickView.swift` | `5ee709bc6eaa` | `QuickViewLayout`, `QuickViewPresentation.beginPresentation`, presentation phases |
| `platforms/macos/Sources/AvenUI/LinkHoverPreview.swift` | `a9740afb71bd` | Mac hover presentation/ownership reference |
| `platforms/macos/Sources/AvenUI/Glance.swift` | `f9e01f9949ea` | Auxiliary page ownership and live-page promotion reference |
| `platforms/macos/Sources/AvenUI/SplitBoard.swift` | `fd651290c8c8` | `SplitBoard`, `SplitTileControls`, pane hover/drop/layout behavior |
| `platforms/macos/Sources/AvenUI/SplitGeometry.swift` | `8ac9794742e3` | Compatible layouts, prospective arrangement and geometry |
| `core/Sources/AvenCore/SplitLayout.swift` | `53526df9d754` | Shared layout and mutation policy |
| `core/Sources/AvenCore/PageNavigation.swift` | `56da41b50b88` | Shared page/link routing policy |
| `core/Sources/AvenCore/AuxiliaryBrowsing.swift` | `dc893f1ec04f` | `externalDestination`, `HoverPreviewTarget`, promotion decisions |
| `core/Sources/AvenCoreDesktopBridge/DesktopSplit.swift` | `4b302c1be268` | Existing desktop split operations/projections |
| `platforms/macos/Sources/AvenUI/SettingsWindow.swift` | `5f3758186141` | `SettingsWindowController`, `AvenSettings.general/links/advanced/sidebar`, settings primitives |
| `platforms/macos/Sources/AvenUI/ProfileSettings.swift` | `e38f3481ddfb` | `ProfileSettings`, `ProfileEditor`, `TrafficSettings` |
| `platforms/macos/Sources/AvenUI/AutofillSettings.swift` | `d1436c2b6db3` | `AutofillSettings.preference/manager` |
| `platforms/macos/Sources/AvenUI/ContentBlockingSettings.swift` | `0a3ca9e6c392` | `ContentBlockingSettings`, `SiteBlockingControls` |
| `platforms/macos/Sources/AvenUI/VPNSettings.swift` | `8e131dc3f6d1` | `VPNSettings`, `VPNConnectionEditor`, `SpaceVPNControls`, auth fields |
| `platforms/macos/Sources/AvenUI/SiteTransparencySettings.swift` | `bdba268e4653` | Site list, `SiteTransparencyEditor` |
| `platforms/macos/Sources/AvenUI/StyleUpdateControls.swift` | `9d13187caed5` | `StyleUpdateControls` |
| `platforms/macos/Sources/AvenUI/WebsiteProfileSettings.swift` | `0fe4416a33c0` | Exact-host rule sheet |
| `platforms/macos/Sources/AvenUI/LiveFolderSettings.swift` | `50bbb520780d` | Settings and connection editor |
| `platforms/macos/Sources/AvenUI/DynamicEssentialSettings.swift` | `bf49f1098b91` | Profile preview/service settings |
| `platforms/macos/Sources/AvenUI/DynamicEssentialPreview.swift` | `c65799fa2fab` | `EssentialPreviewEditor`, preview panel and media actions |
| `platforms/macos/Sources/AvenUI/ShortcutSettings.swift` | `ddd358993dbe` | `ShortcutSettings`, `ShortcutRecorder`, `IconSettings` |
| `platforms/macos/Sources/AvenUI/DebuggingSettings.swift` | `4294566a94e6` | Session debugging controls and presentation |
| `platforms/macos/Sources/AvenKit/SettingsStore.swift` | `7f4c743a5b5d` | Preference/profile mutations, settings destinations, archive clear and traffic routing |
| `platforms/macos/Sources/AvenKit/LiveFolders.swift` | `f2ef72ce8c84` | Refresh/discovery/configure/disconnect/profile-source adapters |
| `platforms/macos/Sources/AvenKit/DynamicEssentials.swift` | `9f2e36f83ad3` | Reconcile/refresh/source ownership and per-Essential settings |
| `platforms/macos/Sources/AvenKit/SpaceVPN.swift` | `6ae43f558c06` | Settings/connect/disconnect/route reconciliation/authentication adapters |
| `core/Sources/AvenCore/SettingsPresentation.swift` | `3a5c1041a43f` | Ten sections, profile/traffic/validation/debugging projections |
| `core/Sources/AvenCore/Preferences.swift` | `a8fa88621782` | Browser/Profile preferences, TrafficRule and hover modifier compatibility |
| `core/Sources/AvenCore/ContentBlocking.swift` | `59a1e6a8532d` | Blocking preferences and normalized exceptions |
| `core/Sources/AvenCore/PreferenceEffects.swift` | `e295874c3d5e` | Preference effect decisions |
| `core/Sources/AvenCore/SpaceNetworkPolicy.swift` | `dd675eb04a89` | Per-Space/shared-profile network policy |
| `core/Sources/AvenCoreDesktopBridge/DesktopBrowserPreferences.swift` | `67f43ea17203` | Current two-key desktop preference bridge |
| `platforms/windows/WinUI/SettingsWindow.h` | `ed9350fbc18d` | `Open/Build/Apply`, provider and legacy Website Profile controls |
| `platforms/windows/WinUI/ProfileSearchSettings.h` | `888dcd0b44bd` | Native search snapshot/actions/readback |
| `platforms/windows/WinUI/ProfileDownloadSettings.h` | `32eed0ece44e` | Native Downloads snapshot/actions/pending/managed states |
| `platforms/windows/WinUI/QuickView.h` | `9eb71c4980e0` | Existing immediate Open/Close and live-page shell |
| `platforms/windows/WinUI/SplitBoard.h` | `b8e9fbdc6836` | Existing pane controls/layout menu and guarded actions |
| `platforms/windows/chromium/ui_bridge.h` | `bbf836b0d9da` | Current settings capability and optional callback contracts |
| `platforms/windows/chromium/window.cc` | `19d594a31aca` | Settings admission/bindings, native profile adapters; canonical snapshot, not E904 identity proof |
| `platforms/desktop/chromium/desktop.cc` | `da53aee33176` | Shared desktop native Search/Downloads/profile/page facilities |

Existing tests to extend include `platforms/windows/Tests/sidebar_spaces_test.cpp`,
`pinned_settings_general.ps1`, `pinned_settings_providers.ps1`, `pinned_settings_native_search.ps1`, the existing
Quick View/Split native fixtures, and Core preference/routing/layout/service suites. Mac tests and source define
permitted Aven behavioral references; they do not establish Windows runtime results or authorize Mac edits.
