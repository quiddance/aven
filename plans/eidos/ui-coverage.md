# Eidos UI coverage · 2 January 2027

This is a manual count of groups with at least one rendered control in the migration draft through QUI-889. Rendered includes controls inspected in headless Eidos trees. Some have yet to appear in a native window. Each row in the original [Mac](macos.md) and [Windows](windows.md) inventories has equal weight. The inventory includes host behavior and native-only work. The count describes how far the new views reach, without estimating engineering hours, pixels or completeness. Partial work counts once, even when many tickets built or fixed the control. Exclude logic alone, unmounted data models, pre-existing Folio UI and toolkit features without an Aven view. No group is signed off for cutover.

| Inventory | With a control | Without a mapped control |
| --- | ---: | ---: |
| Mac | 71 of 209 (34.0%) | 138 |
| Windows | 66 of 172 (38.4%) | 106 |

At `116404ee` the same inventory had 30 Mac and 23 Windows groups. QUI-680 through QUI-683 brought the totals to 34 and 26 at `7dc7a608`. QUI-685 adds Media on Mac and separate Media and Clipboard rows on Windows. QUI-684 extends the existing Library search group. That brought the totals to 35 and 28 at `43f6682e`. QUI-686 adds the active Folios list on each platform. At `69f97690` there were 36 and 29 groups. QUI-688 through QUI-690 add Links and the separately inventoried Windows archive interval and global shortcut controls. At `476af3a9` the totals were 37 and 32. QUI-691 and QUI-692 add profile download and browsing-data controls. At `04fe9be8` the totals were 38 and 34. QUI-693 extends the same pane with search engine settings. At `e05c8513` the count was 39 and 35. QUI-694 adds the five Autofill switches on both desktops. QUI-699 reuses the Profiles page button for three Autofill managers in the same group. QUI-700, QUI-701 and QUI-704 add compact Recent Downloads rows to each platform. QUI-702, QUI-725 and QUI-726 add the [Space disclosure](space-heading.md) on both desktops. Only Mac has a dedicated heading group. The Windows Space menu remains outside this count. At `2f72986d` there were 42 and 37 groups. QUI-729 adds the empty browser search action on both platforms. QUI-730 adds passive and actionable notifications. QUI-731 mounts keyboard shortcut rows for both hosts. QUI-733 adds two Privacy switches on Windows and the Mac fallback. Mac builds using Lorica do not use this group. QUI-737 extends Links. QUI-738 and QUI-739 add Website Profiles rules and host entry on both platforms. QUI-740 adds Traffic Control ordering and default destinations. QUI-747 adds the Diagnostics switch and retry action on each platform.

Use the case suffixes below with the platform prefix `mac.` or `win.`. When adding a view, update this mapping from Aven source and the component tests. Keep real-browser and parity results separate.

| Rendered component | Mac case IDs | Windows case IDs |
| --- | --- | --- |
| [Web Quick View actions](quick-view.md) | `quick`, `quick-promote` | `quick-view` |
| [Glance header and destinations](glance-promotion.md) | `glance`, `glance-promote` | `glance`, `glance-promotion` |
| [Loading badge](page-loading.md) | `progress` | `loading` |
| [Find](find-component.md) | `find`, `find-query`, `find-exit` | `find` |
| [Profile](profile-removal.md) and [provider](provider-removal.md) confirmations and [Reset All](shortcut-reset.md) | `prompt` | `prompt` |
| [Notifications](notifications.md) | `toast` | `toast` |
| [Empty browser](empty-browser.md) | `empty` | `empty` |
| [Toolbar](toolbar-view.md) | `address`, `navigation`, `reload` | `address`, `navigation` |
| [Command and Recent Tabs](command-window.md) | `command`, `command-input`, `command-tiles`, `command-rank`, `command-select`, `command-provider`, `command-actions`, `recent` | `command`, `results`, `recent` |
| [Add to Split guidance](command-editor.md#add-to-split-guidance-qui-876) | `command-split` | `command-split` |
| [Edit Pinned Page](pinned-url.md) and [submenu](pinned-menu.md) | `pin-address` | — |
| [Sidebar tab context menu](sidebar-view.md) | `tab-menu` | `tab-menu` |
| [Inline tab title](sidebar-view.md#inline-tab-title--qui-812) | `tab-rename` | `rename` |
| [Copy Link in the row menu](sidebar-view.md#copy-link--qui-810) | `copy-link` | `copy` |
| [Dynamic Essential preview](sidebar-view.md#dynamic-essential-preview--qui-824) | `essential-live` | `essential-preview` |
| [Folder preview contents](sidebar-view.md#folder-preview--qui-816) | `folder-preview` | `folder-preview` |
| [Clear on the divider](sidebar-view.md#clear-on-the-divider--qui-815) | — | `clear` |
| [Workspace rows](sidebar-view.md) and [Move to](move-menu.md) | `tab-row`, `essential`, `folder`, `split` | `rows`, `essentials`, `folders`, `split`, `move` |
| [Footer and Space selection](sidebar-footer.md) | `sidebar-footer`, `space-select`, `space-header` | `footer` |
| [Library rail](library-rail.md) and [Manage Spaces](spaces-board.md) | `library`, `space-manager` | `library`, `manager` |
| [Archive and downloads](archive-field.md) | `library-search`, `archive`, `downloads`, `transfer` | `library-search`, `archive`, `downloads`, `transfers` |
| [Profile History](history-view.md) | `history` | — |
| [Library download actions](download-view.md#library-actions--qui-848) | `file-actions` | `download-actions` |
| [Recent Downloads](recent-downloads.md) | `recent-downloads` | `recent-downloads` |
| [Media and Clipboard](media-list.md) | `media-library` | `media-panel`, `clipboard` |
| [Active Folios list](folios-list.md) | `folio-library` | `folios` |
| [Getting Started choices and navigation](setup.md#native-page-actions--qui-885) | `preferences` | `setup-options` |
| [Ready](setup.md#ready-choices--qui-886) and [tour lessons](setup.md#tour-lessons--qui-887) | `onboarding`, `tour` | `tour` |
| [Settings and About](settings-view.md) | `settings`, `general`, `switch-settings`, `styles`, `updates`, `about` | `settings`, `settings-search`, `general`, `default`, `transparency`, `updates`, `about` |
| [Privacy switches](settings-panes.md#privacy-controls) and [site exceptions](settings-panes.md#add-site--qui-906) | `blocking` | `privacy` |
| [Diagnostics](settings-panes.md#diagnostics-controls) | `diagnostics` | `diagnostics` |
| [Application icon presets](icon-presets.md) | `dock-icon` | `icon` |
| [Shortcuts](shortcut-controls.md) | `shortcut-settings` | `shortcuts` |
| [Traffic Control](traffic.md) | `traffic` | `traffic` |
| [Website Profiles](website-rules.md) and [row menu](website-profile-menu.md) | `website-profile` | `website-profiles`, `row-profile` |
| [Links settings](settings-panes.md) | `links-settings` | `links-settings`, `glance-archive`, `global-glance` |
| [Set Profile](space-profile.md) | `space-profile` | `space-profile` |
| [New Space form](space-creation.md) | `space-create` | `space-editor` |
| [New and Edit Profile](profile-editor.md) | `profile-edit` | `profile-editor` |
| [Profile picker](profile-picker.md) and [preferences](profile-controls.md) | `profiles`, `search-settings` | `profiles`, `download-folder`, `profile-data`, `providers` |
| [Passwords and Autofill](autofill-controls.md) | `autofill` | `autofill` |
| [Page controls](permission-view.md) | `trust`, `permission` | `page-actions`, `site-permission` |

## Limits of the count

- QUI-851 through QUI-866 extend existing Recent Downloads, Library, file action, search, Media and archive groups. The [workspace](workspace-navigation.md#downloads-in-the-workspace--qui-861) uses one [header](library-field.md#shared-search-header--qui-863) and [shared result messages](library-results.md#shared-empty-results--qui-862). The [restore rows](library-results.md#composed-restore-rows--qui-864), [shared globe](library-results.md#shared-tab-artwork--qui-865) and [restore proposal](workspace-navigation.md#restore-proposals-in-the-workspace--qui-866) extend the existing archive group. The [empty Downloads comparison](download-view.md#header-spacing-and-compact-filter--qui-860) still differs from main. These changes add no new inventory group.

- [Workspace navigation](workspace-navigation.md) covers fitting Spaces, the Library rail and card actions. Overflow, press timing, gestures, card editing and live profile access remain open.
- QUI-845 reuses [sidebar artwork](window-owner.md#sidebar-artwork-in-the-window--qui-845) in the regular window. The Essential and tab groups already include these icons.
- QUI-844 attaches the existing [folder menu](window-owner.md#ordinary-folder-menu-in-the-window--qui-844) inside the shared window and adds no new group.
- QUI-843 delivers [counts and shortcut help](window-owner.md#essential-badges-and-new-tab-help--qui-843) to the shared window. The existing Essential and New Tab controls still count once.
- QUI-842 adds [ordinary folder commands](sidebar-view.md#ordinary-folder-commands--qui-842) to the existing folder groups. QUI-840 and QUI-841 remain local visual experiments.
- QUI-839 measures [ordinary tab rows](sidebar-view.md#paired-regular-tab-rows--qui-839) in the same groups. Both clients still have visual differences.
- QUI-835 and QUI-836 verify [decorated tab titles](sidebar-view.md#tab-titles-and-selection--qui-835-and-qui-836) inside the existing tab groups. QUI-837 adds a Close proposal only.
- QUI-832 through QUI-834 compare the [New Tab row](sidebar-view.md#new-tab-corrections--qui-833-and-qui-834) at rest. Windows matches all four samples. The matching Mac experiment requires an unpublished SDK.
- QUI-830 adds shortcut help and styling to [New Tab](sidebar-view.md#new-tab-row--qui-830). QUI-831 draws [plain folder disclosure](sidebar-view.md#plain-folder-disclosure--qui-831) at rest. Both extend existing groups.
- QUI-829 reuses [tab artwork](sidebar-view.md#pinned-and-regular-artwork--qui-829) on visible regular and pinned rows. The existing row groups already include them.
- QUI-826 through QUI-828 add [tab artwork](sidebar-view.md#shared-tab-artwork--qui-826-and-qui-827), legacy Mac image support and native checks to existing tiles. Live sources and full tile visuals remain open.
- QUI-825 adds counts to the existing Essential tiles. Live updates and native appearance remain unverified.
- QUI-824 adds the ordinary service preview controls. Hover, placement, media, two-line labels, native focus and browser actions remain open.
- QUI-822 checks populated Essentials in both native guests. QUI-823 adds passive hints to the existing sidebar groups. Drag handling remains open.
- QUI-821 arranges the existing Essentials controls in a grid above the Space heading. It adds no group. Later slices cover saved artwork and preview contents. Motion remains open.
- QUI-816 renders folder search, empty states and results. Hover transfer, popup geometry and motion are outside the count.
- QUI-815 renders Clear on both layouts. Only Windows inventories it separately. Hidden focus, reveal motion and actual closure remain open.
- QUI-813 carries Rename into the combined window. QUI-814 adds Change Icon to the existing ordinary tab menu group. Neither adds a group.
- QUI-812 opens the inline title field on an ordinary tab and retains failed Windows edits. Saving, native focus, keyboard and visual parity remain open.
- QUI-811 adds Change Icon, Rename and Mute or Unmute to the existing tab menu. Opening an editor or changing playback requires separate evidence.
- QUI-810 counts the row menu’s link commands only. The clipboard, global shortcuts, Markdown, quote, paste and other entry points remain separate.
- QUI-806 and QUI-807 add Pin and Move to Folder within the existing row menu on both layouts and Add to Essentials on Windows.
- QUI-804 and QUI-805 compose Website Profile and Open in Split View into the existing row menu. Neither adds a new inventory group.
- QUI-798 counts the Close and Maximize controls. QUI-802 refines the same controls during transitions and confirmation. QUI-792 and QUI-803 refine the existing profile and Space pickers. Overlay layout, motion, focus and page transfer remain native.
- QUI-795 adds the Glance destination buttons. QUI-796 combines them with the profile and address in one header. Page transfer, native window behavior and keyboard delivery are excluded.
- Find includes the field, count, arrows and dismissal. The Windows private-window journey remains separate. Two isolated [Mac Chromium runs](../../tools/eidos-find-probe/browser/MacFindBinding.md) checked projected field focus and positive results across two pages. Physical input, screen readers and live Windows page results remain open.
- The command editor, result rows, frequent sites and provider choices cover parts of several actions. Showing a target does not verify execution. [Recent Tabs](tab-switcher-list.md) is a separate list. The sidebar can select an existing pane. QUI-876 adds the command shortcut hint and refusal text for a navigation result. Split insertion, resizing and arrangement remain unverified.
- [Downloads](download-view.md) contributes transfer rows. [Library](library-results.md) covers selected-profile Archived Tabs and its filter. The [shared search field](library-field.md) also filters synthetic Downloads and Media rows. The opt-in Folios list includes New and selection. It excludes the existing editor and file operations. Reading the live clipboard, pasting, preview, file menus, other Library sections and cross-profile behavior remain outside this count.
- QUI-753 and QUI-754 render the same History sheet and search field in both configurations. Count only the Mac inventory group. The Windows inventory describes command bar history, which the new sheet does not exercise. QUI-757 exercised the sheet in both isolated native hosts without adding an inventory group.
- QUI-761 exercises native profile switching and preferences. QUI-762, QUI-763 and QUI-765 share the destructive confirmation on both platforms. [QUI-764 and QUI-766](profile-visual.md) record the remaining Profiles header differences. Other prompt types and native focus, keyboard and motion checks remain open.
- QUI-759 adds the Windows profile selection group. The Mac profile group already included preference controls. QUI-760 places the picker above the scrolling preferences in both configurations. Profile artwork and locked entries remain open.
- QUI-758 covers name entry, validation, submission and dismissal in the profile editor. QUI-788 adds [dialog keys](editor-keys.md) and QUI-789 adds [preset selection](profile-icon-grid.md) within that group. QUI-793 restores the Windows default. The [QUI-792 comparison](profile-icon-grid.md) found visual differences in all eight states per platform. QUI-794 adds custom profile icon entry. Native input, the emoji chooser and live saves remain open.
- Settings includes search, General, [Site Transparency](site-list.md), [Updates](updates-view.md) and [About](about-version.md) details. Mac update coverage is the automatic preference only. Profiles includes saved custom provider rows, entry, validation and removal requests. It excludes persistence, confirmation, profile management, picker results and live engine effects. Autofill covers switches and manager requests. Live page navigation and the vault remain open. Links includes preference controls and both routing launchers. Website Profiles covers entry and existing rules. Traffic Control includes ordering, pattern editing, matching, destination choices and URL testing. Global shortcut registration and archiving live windows are unverified. Page controls include the [connection indicator](connection-view.md) and permission prompt. None imply a complete panel.
- QUI-780 adds the Move to submenu, inventoried separately on Windows. Actual page movement and New Space creation from the menu remain native.
- QUI-777 adds the Website Profile menu for ordinary tabs and pins. Windows inventories it separately. Live rule changes, page prompts, and selection through the native context menu remain open.
- QUI-775 renders the saved address editor on both platforms. QUI-776 adds the two-action submenu to both and counts part of the Windows tab menu. QUI-799 attaches Duplicate and Show in New Window to ordinary sidebar rows. QUI-800 reuses Move to on those rows. QUI-801 connects those actions to the [regular window](window-owner.md) with Find open on both platforms. Count the Windows tab menu only once. Live replacement and actual browser commands remain native.
- QUI-774 reuses the name form for [New Folder and New Profile](space-items.md) in an addressed Space. Both extend groups already counted.
- QUI-773 covers the Set Profile choices and checked state. The native parent menu, profile artwork, changes to open pages and before-unload prompts remain outside this preview.
- QUI-770 and QUI-771 cover the New Space name, regular profile choice and inline Profile name. QUI-790 and QUI-791 reuse and exercise the [icon grid](space-icon-grid.md) in that same group. Editing an existing Space, emoji and protected creation remain separate.
- QUI-768 maps the preset controls on each platform. Saved designs, the custom editor added in #330 and live application are outside this count.
- New main revisions can expand scope. Reconcile the denominator when new inventory groups are added. Keep this dated comparison available when reporting changes.

- QUI-867 and QUI-868 mount and test the same [Space strip and footer](window-owner.md#regular-window-footer--qui-867) in the regular shared window. QUI-869 keeps it fixed during [tab scrolling](sidebar-footer.md#long-tab-lists--qui-869). QUI-870 adds the existing [Archived Tabs drawer](window-owner.md#archived-tabs-beside-the-page--qui-870) to the regular page window. QUI-871 adds the [paired footer comparison](sidebar-footer.md#paired-footer-captures--qui-871). QUI-872 updates [resting colors](sidebar-footer.md#idle-selection--qui-872) and QUI-873 binds [pointer feedback](sidebar-footer.md#pointer-feedback--qui-873). QUI-874's icon slot trial stayed local because both Windows captures were byte-identical to the prior comparison. QUI-875 reuses the [Downloads drawer beside the page](window-owner.md#downloads-beside-the-page--qui-875). These changes add no inventory groups.
