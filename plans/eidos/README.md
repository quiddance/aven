# Desktop coverage and gap register

See the [case-by-case Eidos UI coverage](ui-coverage.md) for a count of interactions with a rendered control and the limits of that estimate.

## Main reconciliation on 2 January 2027

QUI-533 brought main `48abdcf5` into draft `92cca75c` in `8ab231cb`.
The first-party [Armour name](https://github.com/quiddance/aven/pull/341)
and [folded shield](https://github.com/quiddance/aven/pull/345) change
setup, Privacy, search, page controls and the icon catalog. Both combined
probe lockfiles now follow main's Lorica `144896ff`. Use fresh reference
objects, fonts and bundles from this main for new preset and sidebar
comparisons. Preserve prior capture identities. The shared views still
need the new labels and artwork. Keep QUI-525 and QUI-529 open for
browser and engine verification.

The [host guard](https://github.com/quiddance/aven/pull/342) now covers
the desktop suite and Mac Find builder through owned build sessions.
Check the [reviewed Chromium pin](https://github.com/quiddance/aven/pull/344)
before qualifying a new engine. No browser activation, smoke suite
changes or visual parity claims accompany this sync.

QUI-533 updated the draft from `9c2e8c68` (main `40c5a02f`) through
main `271a93bc` in `03f9f3cc`. The [graphics and audio](https://github.com/quiddance/aven/pull/337)
and [fingerprint signals](https://github.com/quiddance/aven/pull/339)
changes move both combined test probes to Lorica `e871f315` in `cd21f26b`.
Keep main's smoke cases and fixtures intact. Recheck Site protection,
Page Actions and the matching Chromium build under QUI-525, QUI-529 and
QUI-508 before accepting the new reference. Older visual comparisons
remain tied to the engine and Swift inputs they recorded.

[Build sessions](https://github.com/quiddance/aven/pull/338) replace
the previous shared Cargo target for local checks. Follow the [session
guide](../../docs/BUILD_SESSIONS.md) and the [single Chromium pin](https://github.com/quiddance/aven/pull/340)
when preparing new comparisons and qualifying Dev under QUI-511.
No engine or live browser change was exercised by this reconciliation.


[Lorica sessions #332](https://github.com/quiddance/aven/pull/332) brought
main `4c7d4e1c` into the draft under QUI-533. Use Lorica `6b96591b`
for the Swift preferences module and both combined probe lockfiles.
Keep the new main versions of `EngineSmokeCosmetic.swift` and
`tools/smoke.py` intact. The shared Glance interval check coexists
with the new preference effects. Recheck privacy controls and Page
Actions under QUI-525 and QUI-529. Dev needs a matching engine and
UI build. The [picker results](profile-icon-grid.md) still describe
main `1e654a7d`. Requalify changed package, core and native inputs
before counting fresh comparisons against this revision.

[Windows ARM64 installer rehearsal #331](https://github.com/quiddance/aven/pull/331) entered the integration branch at main `1e654a7d`. Its changes leave the standalone [preset comparison](profile-icon-grid.md) inputs unchanged. [Glance destinations](glance-promotion.md) add one partially rendered group on each desktop.

## Main reconciliation on 1 January 2027

From `f7c1719f` through `890f4ff2` in draft #293.

- [#322](https://github.com/quiddance/aven/pull/322) aligns Mac Site protection in Settings and Page Actions and selects Lorica UI `f24b8ce3` for both combined probe lockfiles. Recheck `mac.blocking`, `mac.shields` and Windows equivalents under QUI-525, QUI-529 and QUI-539.
- [#323](https://github.com/quiddance/aven/pull/323) updates the Mac smoke path and adds opt-in DNS alias filtering and WebGL evaluation with the separate Lorica engine revision `0e0310de`. Require an exact engine for QA. Repeat relevant visual and E2E baselines against `1fb482d6` before activation. This sync records source changes only.
- [#324](https://github.com/quiddance/aven/pull/324) connects Mac Lorica controls and Space VPN alias filtering. The two combined probes used Lorica UI `6e080122` at that point. [#327](https://github.com/quiddance/aven/pull/327) supersedes that revision with `8327788f` in the main Folio manifest at `618b8344`. The migration aligned both probe lockfiles in `3f07bc78`. Reuse its controls when composing Settings and Page Actions. Keep the upstream smoke changes intact. The next paired comparison must include main `890f4ff2` or later. The prior main remains a historical baseline.

QUI-507 · 30 December 2026 · [Migration plan](../eidos-desktop.md)

| Application | Interaction groups | No mapped test | Reference |
| --- | ---: | ---: | --- |
| [macOS](macos.md) | 209 | 14 | SwiftUI, AppKit and Mac Chromium integration |
| [Windows](windows.md) | 172 | 2 | WinUI, desktop bridge and Windows Chromium integration |

These are discovery records for Aven `298ad260`, based on the linked sources, [UI behavior](../../docs/UI_BEHAVIOR.md), [design](../../DESIGN.md), [shortcuts](../../docs/SHORTCUTS.md) and the two Aven client backlogs. They group related interactions for assignment. The counts measure neither feature parity nor test passes. No live observation is implied.

## Business rules before UI changes

QUI-537 compares [shared decisions and contract tests](rules-shared.md), [Mac and AvenKit call sites](rules-macos.md) and [Windows and bridge call sites](rules-windows.md). Join the three tables by the component ticket, then trace every related interaction above. The examples identify responsibilities, not a complete list of assertions. QUI-538 owns shared extraction and headless replay before each component uses a rule.

For example, the host supplies the current window and editing context. Shared code determines the eligible target and whether the command is available. When a close request needs a browser confirmation, the adapter returns the answer with its request identity. Shared code handles veto, stale delivery and the next effect exactly once. The Eidos view reflects the resulting state. Test both callers with the same capability inputs before changing either view.

## Inactive components under review

As of 31 December 2026 these slices run without the browser switch. The [activation requirements](../eidos-desktop.md#implementation-and-activation) still apply to every row.

| Surface | Shared source and delivery | What still needs a real browser |
| --- | --- | --- |
| Downloads · QUI-524 | [Scoped owner](download-owner.md), [transfer rows](download-view.md) and [native checks](download-view.md#isolated-native-checks--qui-586) | Verify playback availability, focus, artwork, previews, file actions and the separate private experience. |
| Page Actions · QUI-529 | [Connection owner](connection-owner.md), [indicator](connection-view.md), [permission decisions](permission-owner.md), [transfer](permission-transfer.md) and [choices](permission-view.md) | Verify private page admission, native inspection, request presentation and dismissal on both platforms. |
| Toolbar · QUI-515 and QUI-536 | [Selection owner](toolbar-owner.md) and [shared controls](toolbar-view.md) | Verify real page changes, view placement and host delivery on both platforms. |
| Address · QUI-515 | [Live selection and edit action](address-owner.md) and [Eidos address control](address-view.md) | Preserve native placement, warning indicators, keyboard focus, accessibility and edit behavior in regular and private windows. |
| Page navigation · QUI-515 | [Back, Forward, Reload and Stop](page-navigation.md) and [Eidos controls](navigation-view.md) | Retain each native toolbar, verify private windows, load and unload transitions, and compare presentation and input under QUI-539. |
| Find · QUI-513 | [Session](find-session.md), [intents](find-intents.md), [controls](find-component.md), [retained commands](find-commands.md) and [two-document check](find-exchange.md) | Bind renderer replies, composition input and focus. Recheck late callbacks, palette transitions and [pixel differences](desktop-snapshots.md). |
| Spaces Manager · QUI-519 | [Reset pins in the invoked Space](space-reset.md) | Check live document identity, unsaved forms, focus, announcements, page retirement and selection in every affected window. |
| Library · QUI-686 | [Active Folios list](folios-list.md) | Verify opt-in availability, editor handoff, focus and management actions with QUI-532. |
| Library · QUI-684–685 | [Search](library-field.md) and [Media and Clipboard](media-list.md) | Check retained editing across sections, host focus, permissions and file actions. |
| Workspace navigation · QUI-680–683 | [Shared footer, Library drawer and Spaces board](workspace-navigation.md) | Verify horizontal overflow, Windows flyout and live access changes before activation. |
| Sidebar · QUI-518 and QUI-520 | [Projection](sidebar-rows.md), [access](scoped-sidebar.md), [transfer](sidebar-transfer.md), [controls](sidebar-view.md) and [commands](sidebar-intents.md) | Verify native delivery, protected Spaces, placement, real split targets, keyboard operation, scrolling, accessibility, drag and motion. |
| Recent Tabs · QUI-516 and QUI-525 | [Hold and ownership](tab-switcher.md), [scoped transfer](tab-switcher-transfer.md), [shared list](tab-switcher-list.md), [menus](tab-switcher-view.md) and [preference delivery](tab-switcher-settings.md) | Resolve Windows default behavior. Check native keyboard and pointer interaction, private access, preview ownership, spoken feedback and both layouts. |
| Command bar · QUI-516 | [Selection and results](command-rows.md), [transfer](command-transfer.md) and [controls](command-view.md), [selection validation](command-selection.md) and [submission](command-submission.md), [editor](command-editor.md), [keyboard owner](command-keyboard.md) and [field keys](command-field-keys.md) | Bind execution. Check native editing, focus, replies, disabled results, private sessions and dismissal. |
| Library · QUI-523 | [Selected-profile archive](library-archive.md), [eligible profiles](library-scope.md), [result controls](library-results.md) and [single-use selections](library-intents.md) | Preserve all-profile search and qualify restore, privacy, dismissal and accessibility. |
| Settings · QUI-694 | [Passwords and Autofill](autofill-controls.md) | Verify picker, management links, live policy, persistence and host behavior. |
| Settings · QUI-691–693 | [Profile search, downloads and browsing data](profile-controls.md) and [selection checks](profile-owner.md) | Verify the picker, profile changes, managed settings and live page routing on each host. |
| Settings · QUI-688–690 | [Window composition](settings-panes.md), [Links](links-view.md) and [preference owner](links-owner.md) | Verify host effects, focus, menu interaction, speech and paired visuals. |
| Settings · QUI-525 | [Navigation and availability](settings-navigation.md), [Startup owner](settings-startup-owner.md), [Startup controls](startup-view.md), [Eidos controls](settings-view.md), [search owner](settings-search.md), [header transfer](settings-search-transfer.md), [Mac on-demand search](settings-demand.md), [Mac catalog](settings-catalog.md), [heading delivery](settings-reveal.md), [shared results](settings-results.md), [AppKit suggestions](settings-appkit.md), [local menu exercise](../../tools/eidos-settings-probe/native/MacSettingsCommand.md), [Windows Back](settings-header.md), [WinUI suggestions](settings-suggestions.md) and [native navigation probe](../../tools/eidos-settings-probe/README.md) | Bind pane content, history and search in both clients. Verify keyboard operation, focus, motion and platform capabilities. |
| About · QUI-528 | [Version details and action scope](about-model.md) and [selectable controls](about-version.md) | Verify selectable text, copied content, spoken status, artwork changes, feedback availability and acknowledgment presentation in both native windows. |
| Regular window · QUI-536 | [One Eidos root for sidebar, Find and command results](desktop-view.md), [frame delivery](window-frame.md) and the [Swift owner](window-owner.md) have shared fixtures for the AppKit and WinUI probes (QUI-575) | Connect both clients, host Chromium, retain platform chrome and qualify multiple real windows. QUI-510 is still open. |

Run the [component checks](component-check.md) for reviewed non-window behavior and Windows ARM64 compilation. They can run while the native E2Es are blocked.

## How to use this register

Each section names the responsible migration ticket. Match by capability and outcome across the two catalogs. IDs stay stable when labels change. Expand each group into separate case IDs for every reachable state, input, transition and exit under QUI-509. Record both reference and candidate evidence using [the parity checklist](../eidos-desktop.md#how-to-prove-parity). A test link can cover only part of a group. Resolve every unmapped case and identify missing assertions in linked tests too.

When main changes, add rows for new cases, retain prior IDs and record replaced cases. Review gates, configurations, offline states and private contexts independently. Check for interaction between features. For example, repeat Find in a split, after a tab change and with an overlay dismissing. A source match, static check or closed issue alone cannot establish runtime parity.

## Differences to close under QUI-539

The maintainer requires all feature gaps closed in **both** directions. The following differences come from comparing source entry points. Recheck against current main before implementing. Preserve both clients’ existing flows and add the missing path in the shared component. Keep availability conditions, user consent and service gates intact. Ask the maintainer about uncertain behavior or an OS constraint. A gap remains open until both hosts have evidence.

| Capability and current source difference | Required comparison and owner |
| --- | --- |
| Windows [Settings search and Back](../../platforms/windows/WinUI/SettingsHeader.h) span sections. [Mac Settings](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift) has pane-specific search and local Back navigation. | QUI-525. Search across panes, navigate a result, return with query, focus and selection intact. Cover no matches. |
| Windows [reset from Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h) accepts a target Space. The [Mac menu](../../platforms/macos/Sources/AvenUI/AvenWindow.swift) acts on the current Space. | QUI-519. Verify noncurrent target, confirmation, stale target and unload cancellation. Keep the active Space unchanged. Recheck QUI-197. |
| [Windows bookmark file import](../../platforms/windows/WinUI/BrowserImport.h) offers standalone Chromium bookmark JSON. [Mac links import](../../platforms/macos/Sources/AvenUI/WorkspaceMigrationView.swift) accepts HTML, ZIP and Markdown. | QUI-527. Test explicit file selection separately from installed profile detection. Compare folders, order, invalid data and cancellation. |
| Mac [sidebar feedback](../../platforms/macos/Sources/AvenUI/SidebarFeedback.swift), Help and About expose reporting. The [Windows Help menu](../../platforms/windows/WinUI/TitleBar.h) lacks that action. | QUI-518 and QUI-528 with QUI-440. Compare dismiss, manual reopen, consent, error, retry and success with a test transport. |
| [Mac Recent Tabs preferences](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift) cover layout, count and scope. Windows has a [chooser](../../platforms/windows/WinUI/RecentTabs.h) but lacks the same preferences in the reviewed settings. | QUI-516 and QUI-525. Compare ordering, limits, scoping, modifier release, Escape and persistence. |
| Mac can expose a configured Account pane. The standalone [Windows section list](../../platforms/windows/WinUI/SettingsParity.h) omits it. | QUI-526. Verify configured, unavailable and signed-out states separately. Preserve the current availability policy. |
| [Windows protection settings](../../platforms/windows/WinUI/ContentBlockingSettings.h) include ad and tracker switches. [Mac protection settings](../../platforms/macos/Sources/AvenUI/ContentBlockingSettings.swift) can expose additional Lorica controls. | QUI-525 and QUI-529 with QUI-430, QUI-447, QUI-458 and QUI-460. Check manual refresh, status, regional filters, exceptions, failures and recovery. |
| Windows offers copying and sharing web links. [Mac collection sharing](../../platforms/macos/Sources/AvenUI/CollectionSharing.swift) also supports publishing and revoking a configured snapshot. | QUI-519 and QUI-520 with QUI-271. Compare eligible Space, folder and tab selections, protected exclusions, cancel, retry and revocation using isolated fixtures. |
| The [Windows Folio panel](../../platforms/windows/WinUI/FolioPanel.h) points to a sharing-enabled version for some operations. [Mac sharing](../../platforms/macos/Sources/AvenUI/FolioSharePanel.swift) has owner controls when configured. | QUI-532 with QUI-269. Verify publication, approvals, participants, errors, retry and stopping sharing with a synthetic provider. |

## Further comparisons

Check these existing work items against the actual build. A backlog can include future work absent from both clients. Keep future proposals separate from existing functionality. Reuse earlier evidence and coordinate with active work before changing code.

- **Command bar and workspace** · QUI-300, QUI-345, QUI-357, QUI-380, QUI-237 and QUI-238. Verify autocomplete, empty states, folder motion, live previews, shared Essentials and nested hierarchy.
- **Data transfer** · QUI-310 through QUI-316 and QUI-245. Compare source choices, history limits, groups, pins, split restore, review and drag-out.
- **Services and page tools** · QUI-248, QUI-257, QUI-250, QUI-254, QUI-262 and QUI-303. Verify capability gates, device handoffs, extension panels and local scripts.
- **Media** · QUI-229, QUI-263, QUI-348, QUI-350, QUI-435 and QUI-497. Compare playback continuity, call windows, private contexts and fullscreen exit. Provider qualification stays separate.
- **Folio** · QUI-225, QUI-228, QUI-484 and QUI-491. Verify Library operations, file exchange, link previews and presence. Check QUI-249 and QUI-256 for tab organization and QUI-266 and QUI-273 for web captures before inferring support on either client.

Keep Windows caption controls, top bar and address field placement. Keep Mac traffic lights, Dock and application menus. Compare OS-specific handoffs by outcome. Preserve each platform’s motion and accessibility. Document evidence for every intentional difference.

## Main reconciliation on 31 December 2026

From `b7301222265b934d67a709e79e81441bc461de66` through `8c70288d5fbf1fefc63fb77cd334813762c9291e` in draft #293, reviewed from Aven source.

- QUI-495 [#316](https://github.com/quiddance/aven/pull/316) moves signed Intel rehearsals onto Apple silicon. QUI-534 retains packaging and signing verification. The rehearsal unit tests cover the workflow logic. No signing rehearsal or release was run for this sync.
- QUI-549 [#320](https://github.com/quiddance/aven/pull/320) replaces the embedded Mac disclosure with a separate Site protection panel. Reopen `mac.page-actions` and `mac.shields` under QUI-529. Verify eligibility, focus, forward and Back motion, unavailable recovery, counts, repair, original link and reload on the committed document. Compare Windows availability under QUI-539. See [current behavior](../../docs/UI_BEHAVIOR.md) and [Mac inventory](macos.md).
- QUI-532 tracks the combined pilot lockfile update to Lorica `80230623` and its page panel factory. The host factory test and Windows ARM64 library check cover linking inputs and type compatibility. Both clients still need paired runtime evidence. Previous Find captures retain their recorded main revision.
- QUI-550 [#321](https://github.com/quiddance/aven/pull/321) adds Mac profile defaults and site exceptions for cookies, JavaScript and HTTPS upgrades, plus forgetting. Recheck Settings, Page Actions and focus restoration under QUI-525 and QUI-529. Windows parity remains open under QUI-551 and QUI-539. QUI-532 now uses Lorica `414f42cc` for both combined probe lockfiles. The [permission prompt checks](permission-view.md) concern browser requests and do not validate site privacy settings. Repeat the affected visual and smoke baselines against `f7c1719f` before activation.
