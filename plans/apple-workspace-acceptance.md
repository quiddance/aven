# Apple workspace and keyboard acceptance

This is the action ledger for the workspace and keyboard portions of [Apple feature parity](apple-feature-parity.md). The rest of the Mac product inventory stays in that plan. Each row states the result required to pass. **Pass** names a device or OS that witnessed the result. Other versions, widths and input methods remain open where applicable. **Pending** includes implementation whose evidence is limited to code or model tests. **Fail** means the documented action or result was absent in a valid run. A blank eligibility assumption cannot count toward the parity score.

Simulators are identified by their guest iOS or iPadOS version. Forwarded keys, native touch and accessibility invocation remain distinct observations. Model evidence is listed in the last column where it narrows the next native check. A new release candidate needs a regression run for affected rows.

## Workspace

| ID | Observable result | Mac | iPhone | Docked iPad | Compact iPad | Evidence |
| --- | --- | --- | --- | --- | --- | --- |
| W1.1 | Create, select and name a Space. The footer exposes and selects the named Space. | Pending | Pass 17 and 26 | Pass 26 | Pending | Workspace editor, footer and Space tests |
| W1.2 | Switching Spaces restores each Space’s last selected tab, including after relaunch. | Pending | Pass 26 | Pass 26 | Pass 26 | Prior parity receipt, Space ownership and reopening |
| W1.3 | Reorder a Space to both boundaries using Manage Spaces. Further movement is unavailable. | Pending | Pass 26 | Pass 26 | Pass 26 | Workspace manager and compact manager cases |
| W1.4 | Delete the selected Space. Select a survivor and protect the last Space. | Pending | Pass 26 | Pass 26 | Pass 26 | Deletion and compact manager cases |
| W1.5 | Deleting a Space removes only its incoming routes, retains the surviving profile and uses the next rule or current Space. | Pending | Pass 26 | Pass 26 | Pass 26 | Workspace route and fallback cases |
| W2.1 | Edit an inactive Space name and icon, including custom emoji. An empty name retains the old value. | Pending | Pass 26 | Pending | Pass 26 | Noncurrent Space case |
| W2.2 | Cancel an edit without affecting another Space or its saved icon. Save and reopen the intended Space after relaunch. | Pending | Pass 26 | Pass 26 | Pass 26 | Noncurrent and active-editor cases |
| W2.3 | A switch or interruption during editor presentation keeps the draft tied to its original Space. | Pending | Pending | Pending | Pending | Active and inactive editor checks cover ordinary save and cancel |
| W3.1 | Automatic previews follow system appearance. Fixed Light or Dark stays fixed. The other Space and live page remain intact. | Pending | Pass 26 | Pass 17 and 26 | Pending | Native system appearance and live form receipts |
| W3.2 | Default, solid and gradient choices update the visible browser surface. An opaque system fallback preserves readable controls and page selection. | Pending | Pending | Pass 26 | Pending | Light and dark Space material case |
| W3.3 | Real drags move the gradient handles under their two- and three-color rules. Opacity and grain preview and reopen with the saved Space. | Pending | Pass 26 | Pending | Pass 26 for all handles and persisted Grain. Pending compact opacity change through relaunch. | Compact theme gesture and relaunch cases |
| W3.4 | The editor remains usable with maximum text size and Reduce Transparency. | Pending | Pending | Pending | Pass 26 for maximum-text gradient controls, native opaque fallback and the combined maximum-text Grain workflow. | Exact narrow-iPad theme and native Settings cases |
| W4.1 | Drop a tab on the empty Essentials target, select the tile, then demote it to a pin. | Pending | Pass 26 | Pass 26 | Pass 26 | Workspace Essentials placement cases |
| W4.2 | The full grid rejects a thirteenth tab with an explanation. Existing tiles reorder and keep exact order across relaunch. | Pending | Pass 26 | Pass 17 and 26 | Pass 26 | Essentials capacity and ordering cases |
| W4.3 | Each tile exposes a name and selection. VoiceOver reorder refreshes actions and retains a usable focus target. | Pending | Pending | Pending | Pending | Native iPad XCTest proved names and selected traits. Spoken focus and action refresh stay open |
| W5.1 | Create, rename, edit the icon and collapse or expand a folder. The icon and disclosure belong to the named folder. | Pending | Pass 26. On 17, the native case reached folder name, emoji and disclosure checks before its later removal assertion. | Pass 26 | Pending | Workspace folder and current parity receipts |
| W5.2 | Move a pin in, within and out of a folder. Removing the folder keeps its children as pins through restart. | Pending | Pass 17 and 26 | Pass 26 | Pending | Workspace placement and folder search/relaunch cases |
| W5.3 | Group a tab with a loose pin. Cancel keeps its original placement and leaves no empty folder. | Pending | Pass 26 | Pass 26 | Pending | Loose-pin grouping case |
| W5.4 | Open an accessible search for children of a collapsed folder, show an empty result and select the matching child without unloading it. | Pending | Pass 17 and 26 | Pass 26 | Pass 26 | Native search, unchanged collapse state, and retained forms in both live pages |
| W5.5 | Edit a pin’s saved address while retaining the current live page, form and Back. Invalid input and Cancel leave the saved address alone. | Pending | Pass 17 and 26 | Pass 17 and 26 | Pending | Pinned address checks |
| W5.6 | Reset a loaded pin after confirmation. Cancel or failed save retains the live page. An unloaded pin can be archived. | Pending | Pass 17 and 26 | Pass 17 and 26 | Pending | Pin reset and removal lifecycle |
| W5.7 | A website requesting close leaves its pin visible and unselected. | Pending | Pass 17 | Pass 17 and 26 | Pending | WebKit close callback |
| W5.8 | A site close during an unrelated workspace confirmation preserves the pin and leaves that confirmation actionable. | Pending | Pass 17 | Pending | Pending | Background WebKit close scratch receipt |
| W6.1 | Drag-reorder regular tabs and restore exact order after relaunch. Same-profile changes preserve the live selected document and form. | Pending | Pass 26 | Pass 26 | Pass 26 | Workspace reorder and native invalid-drop cases |
| W6.2 | Reorder loose pins, folder members and a split group with its pane identities intact. Invalid split-to-folder drop does not move it. | Pending | Pass 17 and 26 for order, invalid drop and retained form in one pane. Pending independent identity check for both panes. | Pass 26 for order, invalid drop and retained form in one pane. Pending independent identity check for both panes. | Pending | Native folder, pin and split drag case |
| W6.3 | An invalid drop over WebKit leaves selection, form, cookies and navigation intact. A subsequent valid drop works. | Pending | Pass 17 and 26 | Pass 26 | Pass 26 | Native drop cases |
| W6.4 | Dragging auto-scrolls to a hidden vertical row and to an off-screen Space in the manager. | Pending | Pass 26 | Pending | Pending | Vertical and manager scroll cases |
| W6.5 | Each pane exposes its name and selected state. Direct activation updates that state with no duplicate selection. | Pending accessible name and selection. Signed smoke passed engine focus. | Pass 26 | Pass 17 and 26 | Pending | Sidebar split selection test and signed Mac split focus |
| W6.6 | Named accessibility move actions refresh after a successful move, with VoiceOver focus still usable. | Pending | Pending | Pending | Pending | Native host reported old actions on iPad after a successful move. Spoken behavior remains open |
| W6.7 | Pin or unpin a selected split member without moving the split or unloading a pane. A refused save retains existing placement. Private Browsing offers no pin action. | Pending native pane and failure evidence | Pass 17 for touch, live two-pane state and private restriction. Pending save refusal. | Pass 26 for native menu, pinned anchor, three live panes and save refusal. | Pending | Native Browser menu, Page Actions and shared transfer tests |
| W7.1 | Transfer within a profile or with an explicit binding. Retain the live tab, form, cookies and Back/Forward. | Pending | Pass 26 | Pass 26 | Pending | Same-profile and explicit binding test |
| W7.2 | Move an inherited live tab across profiles. Cancel or save refusal retains the source. Approved retry opens a fresh page in the target with isolated cookies. | Pending | Pass 26 | Pass 26 | Pending | Cross-profile move and save-refusal tests |
| W7.3 | A page or destination change can invalidate transfer or reassignment confirmation. Fresh consent affects only the original eligible scope. | Pending | Pass 26 | Pass 26 | Pending | Navigation, folder removal and same-document approval tests |
| W7.4 | Reassign a Space profile. Reopen only inherited live pages and preserve explicit bindings, or retain every prior page and binding on failure. | Pass signed smoke for reassignment. Pending save refusal. | Pass 26 | Pass 17 and 26 | Pending | Signed profile-reassignment smoke and native mixed reassignment |
| W7.5 | Private reorder stays in its own session. A regular drop target is unavailable. Exit resumes the exact regular document and form. | Pending | Pass 26 for menu and hidden regular pin target. Pending drag. | Pass 26 | Pending | Private native grip and regular-state restoration |
| W8.1 | Ordinary Space changes slide forward and reverse and preserve the selected WebKit document and form when returning. | Pending | Pending | Pass 26 | Pending | Native docked switch, recorded slide and live-form receipts |
| W8.2 | A second coordinate touch during the first real slide requests the next Space. Finish on that Space with one accessible sidebar and usable focus. | Pending | Pass 26 for an accepted in-flight touch in a native three-tap gesture | Pass 26 for the same gesture | Pass 26 for the same gesture in a real narrow window | Passively recorded native touches and unchanged Space selection |
| W8.3 | With native Reduce Motion, successive selections apply immediately, preserve final selection and keep controls usable. | Pending | Pass 26 | Pass 26 | Pass 26 | Native Reduce Motion and immediate selection receipts |
| W8.4 | At maximum text size, controls remain reachable, tab titles and drop cues are legible, and reorder retains selection. | Pending | Pending | Pending | Pending | Individual current and older layout checks passed. The combined maximum-text outcome remains open |
| W8.5 | A folder disclosure and Essentials reorder animate in ordinary mode and preserve outcomes under Reduce Motion. | Pending | Pending | Pending | Pending | Shared controls apply motion. Exact visible transitions and focus still need evidence |

Source cases and saved evidence descriptions are in the [workspace tests](../platforms/ios/UITests/WorkspaceParityTests.swift), [Space appearance tests](../platforms/ios/UITests/SpaceAppearanceUITests.swift), [workspace plan](apple-feature-parity.md#workspace-organization), [shared sidebar transition tests](../Tests/AvenUITests/SidebarControlsTests.swift) and [Mac smoke runner](../tools/smoke.py). An independent smoke check or a shared test covers its named action only.

## iPad keyboard and trackpad

The Mac defaults and supported mobile bindings are described in [Aven keyboard shortcuts](../docs/SHORTCUTS.md). Physical accessory checks stay open until run on an actual iPad. WebKit first-responder, native sheet, and menu cases have separate evidence.

| ID | Observable result | Docked iPad | Compact iPad | Physical iPad |
| --- | --- | --- | --- | --- |
| K1.1 | Forward Command-T from a live page. Escape dismisses the editor and the next typed key reaches the prior field. | Pass 17 | Pending | Pending |
| K1.2 | Command-L opens the selected page’s address in expanded or collapsed chrome and the editor accepts typing without a touch. | Pass 26 for the docked address through an app-targeted simulator key. On 17 the editor opened in one run, with typing still pending. | Pending | Pending |
| K1.3 | Shift-Command-T restores the last eligible tab and its eligible same-session Forward history. | Pass 26 | Pending | Pending |
| K1.4 | Command-F opens Find. Command-G and Shift-Command-G open it or cycle matches in their respective directions. | Pass 26 | Pending | Pending |
| K1.5 | Command-W closes only the intended tab. | Pending. Host intercepted earlier attempts. | Pending | Pending |
| K2.1 | Back, Forward and Reload address the selected pane. Stop applies only while loading. | Pass 26 for Back, Forward and Reload. Pending Stop. | Pending | Pending |
| K2.2 | Sidebar toggle, numbered tab and Space selection, and cycling work with the expected wrap and private eligibility. | Pass 26 for bracket cycling, last tab and two Space chords. Pending Sidebar and direct tab 1–8. | Pending | Pending |
| K2.3 | Recent tabs advance and reverse. Return activates the highlighted tab. Escape returns input to the original field. | Pass 17 keys and 26 menu | Pending | Pending |
| K2.4 | Pin and unpin preserve the selected live tab and immediate text entry. | Pass 17 keys for standalone tabs and 26 menu for standalone tabs and split members. Pending forwarded split-member key. | Pending | Pending |
| K2.5 | Add Split opens the editor. Unsplit detaches only a selected pane, keeps it live and selects the first remaining pane. | Pass 17 keys and 26 menu | Pending | Pending |
| K2.6 | Zoom changes only the selected pane. Downloads opens through its shortcut. | Pass 26 | Pending | Pending |
| K3.1 | Tab, Shift-Tab, native selection, undo and composition stay available in live HTML controls. | Pass 26. Pass 17 for Tab and Shift-Tab. | Pending | Pending |
| K3.2 | Normal keyboard focus can leave a page and reach an eligible browser control without touch. | Fail for the tested Tab path on 26. A temporary native target received keys from another native field. No target received a key after the page’s last field. | Pending | Pending |
| K3.3 | Full Keyboard Access navigates and activates toolbar, sidebar and sheet controls with visible focus. | Pending. Blue web ring observed without a confirmed key-delivery control. | Pending | Pending |
| K4.1 | Escape closes native Find and the next key reaches the previous live web field. | Fail 17 and 26. The original field remains unfocused. | Pending | Pending |
| K4.1a | Done closes native Find. If the original eligible editor stays active in the same document, the next key reaches its original caret. Changed pages, editors or modals retain control. | Pass 17 and 26 for native Done and focus-change cases | Pending | Pending |
| K4.2 | Escape closes an idle Downloads sheet and resumes same-field typing. Search and Quick Look keep their own keys. | Pass 17 for idle return and search. Pass 26 for Quick Look precedence. | Pending | Pending |
| K4.3 | Escape and other commands respect active Media, sharing and browser alerts; dismiss and resume the right context. | Pass 26 for tested profile/private alert gating. Pending Media and Share. | Pending | Pending |
| K5.1 | Manage a custom shortcut, close Settings and invoke it from a live page. Its old binding stops acting. | Pass 17. Native Settings persistence and collision verified on 26. | Pending | Pending |
| K5.2 | Disabling a key keeps the native action. The native discovery display updates its glyph after customization. | Pass 26 for menu action with disabled key. Pending live glyph change. | Pending | Pending |
| K6.1 | Use Magic Keyboard trackpad click, secondary click, scroll and drag with the same live browser session. | Pending | Pending | Pending |

The [keyboard receipts](apple-feature-parity.md#ipad-hardware-keyboard-and-magic-keyboard), [native menu test](../platforms/ios/UITests/MobileBrowserMenuUITests.swift), [shortcut settings test](../platforms/ios/UITests/MobileSettingsUITests.swift) and [WebKit input fixture](../platforms/ios/UITests/Fixtures/keyboard-focus.html) describe the evidence and input delivery limits.
