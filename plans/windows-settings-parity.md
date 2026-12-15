# Windows Settings parity map

## Current position

**15 December 2026.** The window and all ten sections are in place. Nick confirmed the integrated header, compact caption controls and dragging. The remaining feature work in the original Settings queue is **three groups** across seven rows. Live Folders and Dynamic Essentials have Windows candidates to test. Space VPN still lacks a Windows data path. Import and restore stay with onboarding.

[Windows work order](windows-desktop-parity.md#next-windows-work) · [Desktop audit](../docs/DESKTOP_PARITY_AUDIT.md#feature-and-workflow-matrix) · [Test the candidates](#windows-arm64-batch-test-checklist)

### What to pick up

| Order | Rows | Next decision or test |
| --- | --- | --- |
| 1 | F01–F03 · Live Folders | Start with a controlled feed, then a signed-in provider. Verify attaching the same connection to a second Space with the same profile, switching to a different profile, failed refresh, pause and disconnect. Record the provider and result separately. |
| 2 | E01–E03 · Dynamic Essentials | Test two Spaces sharing a profile. Change service and badge preferences in only one, then change its profile. Check stale data, sign-out, customization, item opening and an already playing music page. |
| 3 | P01 · Space VPN | Separate configuration acceptance from network behavior. Keep enablement unavailable until authentication, a Windows helper, browser route acknowledgement and disconnected-traffic enforcement work together. Verify direct, blocked and tunneled traffic in separate Spaces, including restart and loss of the helper. |
| When the provider is available | G09 · Your Aven | New finding outside the original 55 rows. Establish the supported Windows provider, packaging and credential custody before exposing identity controls. |
| With onboarding | D04a–D04d, D05 | Revisit accepted bookmark import in first run, then resume the deferred migration and recovery flows. Do not reopen these as standalone Settings work. |

### How to read the counts

The original 55 rows remain individually addressable. This review adds G09. The **56** rows count controls and workflows of different sizes.

| Status | Rows | Interpretation |
| --- | ---: | --- |
| Confirmed | 32 | Nick accepted the named Windows scope. Broader release and hardware checks still apply. |
| Confirmed* | 3 | L03b and L03c retain the held-modifier VM caveat. D04a covers standalone bookmarks only. |
| Baseline | 5 | Existing delivered controls to preserve. No new row-level confirmation inferred. |
| Awaiting test | 6 | Installed candidate with isolated checks. Awaiting Nick’s acceptance. |
| Partial | 1 | Only connection preferences are available for P01. |
| Onboarding | 4 | Deferred by request. D04a is counted above only once. |
| Omitted | 3 | Two archive controls intentionally absent from Settings and Documents removed. |
| Platform | 1 | Mac drag haptics omitted on Windows. |
| Conditional gap | 1 | Optional identity provider. No Windows Settings route found. |

## Evidence and status

Nick requested merging the full Windows work on 15 December. That includes the shared integrations and this audit. The merge does not count as hands-on acceptance of F01–F03, E01–E03 or P01.

The comparison uses Aven source and dated verification records. The original 7 December review inspected the ten Mac sections. This 15 December refresh traced the controls and their effects in code. It did not access live accounts or change a browser.

- **Pre-integration Windows baseline** at `eae28571` includes the confirmed Settings window and the earlier confirmed features. It contains fallback rows for the three unfinished integrations.
- **Local Windows ARM64 delivery** also includes the integration batch. The last recorded launch loaded native `3FCB06E5`, UI `8FF8DC5B` and Core `68A9C8F2`. The host cross-build uses separately tracked inputs. Neither the branch tip nor a source file alone proves what ran.
- **Mac reference** uses the Mac client at main `31e50bc9` plus the explicitly identified local library changes. The subsequent Mac handoff at `56ac2c36` includes the Gmail reader corrections. The identity and sync work stays outside this merge.
- **Identifiers** here are local to Settings. For example, F01 here means Live Folders, while desktop F01 means regular windows. Use the [crosswalk](windows-desktop-parity.md#settings-crosswalk) when moving between lists.

### Windows ARM64 verification by build

Each row describes an isolated run with its own installed UI binary. The totals overlap across builds. The original host records are `runtime.json` and `delivery.json` in the corresponding local directory under `.local/`.

| Local directory | UI hash prefix | Passing checks and limits |
| --- | --- | --- |
| `windows-integrations` | `3402358C` | 16 service checks, 7 after reopening, 6 hover and 3 session checks. Synthetic accounts and feeds. |
| `windows-vpn-ui` | `61F111A6` | 13 editor, 11 assignment and 9 reopen checks. Inactive configuration only. |
| `windows-vpn-scroll` | `AF165F41` | Repeated the 33 configuration checks and added 12 for scrolling with Advanced expanded. |
| `windows-settings-shell` | `4EAD2059` | 33 navigation and window checks before the caption revision. |
| `windows-settings-caption` | `8FF8DC5B` | 37 window and navigation checks plus 4 caption checks. Nick confirmed this revision. |

### Source comparison

| Area | macOS | Windows and shared behavior |
| --- | --- | --- |
| Window and General | [SettingsWindow.swift](../platforms/macos/Sources/AvenUI/SettingsWindow.swift) and [ManagedServicesSettings.swift](../platforms/macos/Sources/AvenUI/ManagedServicesSettings.swift) | [SettingsWindow.h](../platforms/windows/WinUI/SettingsWindow.h) mounts the controls. [SettingsHeader.h](../platforms/windows/WinUI/SettingsHeader.h) owns navigation and local search. [SettingsParity.h](../platforms/windows/WinUI/SettingsParity.h) shows fallback groups only for absent capabilities. G09 is distinct from the profile menu. |
| Privacy | [ContentBlockingSettings.swift](../platforms/macos/Sources/AvenUI/ContentBlockingSettings.swift) and [SpaceVPN.swift](../platforms/macos/Sources/AvenKit/SpaceVPN.swift) | [Blocking](../platforms/windows/WinUI/ContentBlockingSettings.h) and its [native adapter](../platforms/windows/chromium/content_blocking.cc) have separate coverage. In the local batch both clients use AvenCore `VPNConfiguration.swift`. `DesktopIntegrations.saveVPN` stores `enabled: false`. `SpaceVPNSettings.h` cannot establish a tunnel. |
| Profiles and autofill | [ProfileSettings.swift](../platforms/macos/Sources/AvenUI/ProfileSettings.swift) and [AutofillSettings.swift](../platforms/macos/Sources/AvenUI/AutofillSettings.swift) | [ProfileSettings.h](../platforms/windows/WinUI/ProfileSettings.h), [AutofillSettings.h](../platforms/windows/WinUI/AutofillSettings.h) and [profile routes](../platforms/windows/chromium/settings_profiles_bridge.h) use the chosen profile. R05 and R09 are intentional differences. |
| Links | [Mac Links](../platforms/macos/Sources/AvenUI/SettingsWindow.swift) and [Website Profiles](../platforms/macos/Sources/AvenUI/WebsiteProfileSettings.swift) | [Glance](../platforms/windows/WinUI/GlanceWindow.h), [Traffic Control](../platforms/windows/WinUI/TrafficControl.h) and [external activation](../platforms/windows/chromium/pinned_external_activation_parts.h) have separate entry paths. Glance expiry is independent of ordinary-tab archival. |
| Live Folders | [LiveFolderSettings.swift](../platforms/macos/Sources/AvenUI/LiveFolderSettings.swift) edits the selected Space’s profile. | The local `IntegrationSettings.h` and `DesktopLiveActions.swift` use profile-owned sources and Space-specific folder membership. `DesktopLiveSecrets.swift` handles Windows tokens. Website sign-in and tokens need separate tests. |
| Dynamic Essentials | [DynamicEssentialSettings.swift](../platforms/macos/Sources/AvenUI/DynamicEssentialSettings.swift) uses the Space’s current profile for sign-in. | Local `EssentialPreview.h` and `DesktopIntegrationReads.swift` use the shared [service catalog](../core/Sources/AvenCore/DynamicEssentials.swift). The 21 services include Fastmail. Shared `SmartPagePolicy.swift` and the page adapter support both clients. The settings belong to the Space. |
| Shortcuts, icon and Advanced | [ShortcutSettings.swift](../platforms/macos/Sources/AvenUI/ShortcutSettings.swift), [DebuggingSettings.swift](../platforms/macos/Sources/AvenUI/DebuggingSettings.swift) and [migration](../platforms/macos/Sources/AvenUI/WorkspaceMigrationView.swift) | [Command availability](../core/Sources/AvenCoreDesktopBridge/DesktopShortcuts.swift), [icon](../platforms/windows/WinUI/ApplicationIconSettings.h), [debugging](../platforms/windows/WinUI/DebuggingSettings.h), [bookmark import](../platforms/windows/WinUI/BrowserImport.h) and [workspace export](../platforms/windows/WinUI/WorkspaceExport.h) are separate. Opening a recovery folder does not restore a backup. |

## Feature map

| ID | Control or workflow | Windows evidence and remaining scope | Status |
| --- | --- | --- | --- |
| S00 | All ten sections, fixed headings, profile scope, scrolling and window controls | Confirmed 8 December. **Nick confirmed the integrated header, search, Back, compact controls and dragging on 15 December 2026.** [41 Windows ARM64 checks](../docs/UI_BEHAVIOR.md#windows-settings-header-and-search--15-december-2026) on UI `8FF8DC5B`. Acceptance covers the window and navigation only. | Confirmed |
| G01 | Restore browsing windows when Aven opens | Implemented in the fresh startup slice: shared saved preference, enabled/disabled cold-window restoration checked. **Confirmed by Nick, 8 December 2026.** | Confirmed |
| G02 | Warn before quitting | Implemented in the fresh startup slice: shared saved preference, prompt synchronization and enabled/disabled quit checked. **Confirmed by Nick, 8 December 2026.** | Confirmed |
| G03 | Make Default… | Windows registers the current executable/profile, opens Aven’s Windows Default Apps page and preserves user choices. Ordinary-tab cold/warm URL activation and the real Aven HTTP/HTTPS page pass disposable verification. **Confirmed by Nick, 8 December 2026:** Make Default works. | Confirmed |
| G04 | Sidebar Left/Right; Show full URL | Working delivered controls; preserve owner capability gates. Secondary owners may lack sidebar control. | Baseline |
| G05 | Make supported websites transparent | Delivered 8 December: shared switch applies to regular tabs and Glance. Focused/runtime checks passed; **Confirmed by Nick, 8 December 2026** (transparency correction). | Confirmed |
| G06 | Site Transparency search/list; current site; add/edit host; enabled; CSS; Save/Cancel/Reset | Delivered 8 December: searchable catalog, current-site/custom-rule editor and confirmed reset. **Confirmed by Nick, 8 December 2026** (transparency correction). | Confirmed |
| G07 | Community styles, automatic updates, Update Now, status/errors | Delivered 8 December: automatic/manual controls and status/error flow. Shared update/cache checks and Windows runtime checks passed; **Confirmed by Nick, 8 December 2026** (transparency correction). | Confirmed |
| G08 | Download updates automatically | General → Updates shows the saved switch, status and manual check or staged restart. Development builds explain disabled actions. Public release distribution and Windows replacement remain unverified. [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-app-updates--15-december-2026). Confirmed 15 December 2026. | Confirmed |
| G09 | Your Aven · provider-backed identity and device management | macOS shows this group only for an included provider. Windows has no corresponding Settings host. Keep separate from browsing profiles and from browser sync. | Conditional gap |
| P01 | Space VPN: saved connections, add/edit/remove; protocols/server/auth; per-Space configuration, connect/disconnect, status; disconnected traffic policy | The local Windows build lists and edits connections, validates HTTPS gateways, stores protocol, TLS-only and keep-alive options, and saves an inactive per-Space assignment. Both editors now scroll with Advanced expanded. Sign-in, credential storage, connect, routing and traffic blocking are unavailable. **Browsing stays on the normal network.** [Network boundary](../docs/SPACE_VPN.md). | Partial |
| P02 | Block ads; Block trackers | Implemented and delivered 8 December; independent Settings switches and actual request blocking verified. **Confirmed by Nick, 8 December 2026.** | Confirmed |
| P03 | Exact-host exceptions: add/validate/remove; allow ads and/or trackers | Implemented and delivered with P02; exact-host, cross-profile/private and restart behavior verified. **Confirmed by Nick, 8 December 2026.** | Confirmed |
| R01 | Browsing profile selection and scope | Working delivered profile picker for search/downloads. R02 management/status is confirmed; its card-free grouped header is confirmed. | Baseline |
| R02 | Manage Profiles: create/edit/remove, names/icons, Spaces count, protected-profile lock | Delivered: create/edit/remove, emoji/name picker labels, Space usage count, locked metadata/guard integration. 11 shared tests and 13 Windows workflow/cold-start checks pass; Nick confirmed the functionality on 9 December 2026. Card-free grouped header confirmed by proceeding on 10 December 2026. | Confirmed |
| R03 | Search engine; Search Settings…; include search suggestions | Working delivered profile engine controls. Preserve managed/unavailable/failure behavior. | Baseline |
| R04 | Command bar providers: name/query URL, add/remove, validation and Tab activation | Working delivered editor. Preserve IME, profile ownership and validation. | Baseline |
| R05 | Archive inactive tabs after | Omitted on 10 December. The automatic archive pass still reads the profile setting. A per-Space editor would require a separate scope and migration decision. There is no new Space-level Windows control in this delivery. | Omitted |
| R06 | New documents provider | Removed from product scope on 8 December. Keep stored data intact. Do not bring back the File command, shortcut or provider picker. | Omitted |
| R07 | Download location; choose folder; ask where to save | Working delivered profile controls. Download completion/open was user-confirmed separately. | Baseline |
| R08 | Profile browsing-data launchers: Privacy & Security, third-party cookies, passwords, cards, notifications, clear Chromium data | Delivered: six profile-bound launchers, owned Settings handoff and safe read-only Chromium account status. Fourteen shared tests, five native policy checks and nine Windows runtime checks pass. The checked launch preserved the profile. Nick confirmed on 10 December 2026. | Confirmed |
| R09 | Clear Aven Archived Tabs | Removed from Windows Settings at Nick’s request on 10 December 2026. No replacement placeholder; saved archive and backend remain intact. | Omitted |
| A01 | Profile picker; show built-in password suggestions; offer to save; automatic sign-in | Delivered: five independent profile preferences and three exact-profile managers; seven focused tests and nine isolated Windows checks passed, including cold restart. Confirmed 10 December 2026. | Confirmed |
| A02 | Manage saved passwords | Delivered: five independent profile preferences and three exact-profile managers; seven focused tests and nine isolated Windows checks passed, including cold restart. Confirmed 10 December 2026. | Confirmed |
| A03 | Fill addresses/contact; Manage Addresses | Delivered: five independent profile preferences and three exact-profile managers; seven focused tests and nine isolated Windows checks passed, including cold restart. Confirmed 10 December 2026. | Confirmed |
| A04 | Fill payment methods; Manage Payment Methods | Delivered: five independent profile preferences and three exact-profile managers; seven focused tests and nine isolated Windows checks passed, including cold restart. Confirmed 10 December 2026. | Confirmed |
| L01a | Open Glance from Links Settings | Delivered: focused independent Glance uses its Space profile and one integrated profile/address/Space/Close bar. Two isolated five-case runs, narrow/wide geometry, real caption drag, destination menu and close-veto/page-retention checks pass. Live baseline Native `8257E6EB…` / UI `22EB0A61…`. Compact 32-DIP header, centered text, focus styling and joined Space control are qualified in Native `F15B7E65…` / UI `C541BC8E…`, including live-page promotion and restart checks. Installed and verified running as PID 11436 after Nick manually closed the old browser; profile and immediate Native/UI rollback preserved. Old Quit stall cause remains unconfirmed. Evidence `.local/windows-glance-surfaces/`. Confirmed 11 December 2026. | Confirmed |
| L01b | Use the Glance shortcut in any app | The Windows Links switch uses the effective New Glance key. An isolated ARM64 run verified restart, reassignment, recording, reset, conflict recovery, disable and current-desktop focus. [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-global-glance-shortcut--12-december-2026). Confirmed 13 December 2026. | Confirmed |
| L01c | Ctrl+Alt-click opens Glance | Enabled by default in Links. Isolated Windows ARM64 checks covered regular and new-tab links, assigned profiles, Shift priority, draft retention, the disabled fallback and restart. [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-ctrlalt-click-in-glance--13-december-2026). Confirmed 13 December 2026. | Confirmed |
| L01d | Links from other apps open in Glance | Implemented and qualified: shared destination/profile policy, saved Links toggle, ownerless current-desktop Glance, warm/cold entry, repeated URLs and minimized-main behavior. Independent source clicks and foreground/desktop traces pass; cold promotion retains the live page and actual Close exits normally. Seventeen Core checks and final Native/UI/Core builds pass. Evidence `.local/windows-external-glance/`. Installed and normally relaunched as PID 11128, exact Native `40AB093E…` / UI `5BCD3C41…` / Core `812FBBDA…` loaded; original profile and immediate rollback preserved. [Repeated links](../docs/UI_BEHAVIOR.md#windows-repeated-external-links--13-december-2026) now reuse the live Glance on the same desktop and profile. Nick confirmed the follow-up. The isolated VM did not reproduce the original intermittent 10–15 second delay. Confirmed 13 December 2026. | Confirmed |
| L02 | Archive inactive Glance windows after | Windows Links picker and minute timer. An isolated ARM64 run with simulated inactivity archived one quiet page in its assigned profile, left the foreground and close-protected pages open, and retained the entry after restart. [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-glance-auto-archive--13-december-2026). Confirmed 14 December 2026. | Confirmed |
| L03a | Shift-click opens Quick View | Delivered: existing saved preference connected to the native Settings control. Two focused Core tests and five isolated Windows checks pass, including source-document retention, ordinary clicks and cold restart. Confirmed 10 December 2026. | Confirmed |
| L03b | Regular-window link hover previews; modifier selection | Delivered modifier control, passive live preview, profile-aware adoption and Alt-release guard. User reported Shift/Alt activation failure; reproduced when browser controls keep keyboard focus. Native admission corrected; Shift/Alt checks preserve control focus and open previews. All 15 isolated runtime/restart checks pass; the correction was installed. Confirmed 13 December 2026. | Confirmed* |
| L03c | Private-window link hover previews | Uses the Links modifier and the current private session. Shift-click reuses the page in Quick View. Maximize promotes it to a private tab. [Behavior and Windows ARM64 checks](../docs/UI_BEHAVIOR.md#windows-private-link-hover-previews--14-december-2026). Confirmed 14 December 2026. | Confirmed* |
| L04 | Preview new-tab/window links from pinned tabs | Delivered: saved Pinned links toggle connected to existing Quick View policy. Two focused Core tests and five isolated Windows checks passed, including source-document retention, ordinary-tab behavior and cold restart. Fresh build running; broader Essential policy is unchanged and not separately qualified here. Confirmed 10 December 2026. | Confirmed |
| L05 | Website Profiles: exact-host assignment, add/change/remove, validation | Delivered: existing editor connected, exact-profile routing and cookie isolation verified. Three focused Core tests and seven isolated Windows checks passed, including cold restart. Confirmed 10 December 2026. | Confirmed |
| L05a | Restore an existing tab after its host is assigned to another profile | Fixed page creation to resolve, load and atomically accept the assigned profile before restoring the saved URL; navigation isolation stays enforced. Selected/first-click tabs, destination/source cookie isolation and another cold start pass in the Windows VM. Fresh Native `306A04D3…` / Core `D217F90D…` delivered; evidence `.local/windows-profile-restore/`. Confirmed 11 December 2026. | Confirmed |
| L06 | Traffic Control | Settings → Links → Traffic Control → Manage opens an adaptive editor with ordered rules, enable and disable, destination and fallback selection, Save and Cancel. [Windows ARM64 editor, restart and external link checks](../docs/UI_BEHAVIOR.md#windows-traffic-control--14-december-2026). Confirmed 14 December 2026. The Windows editor omits the URL tester by request. | Confirmed |
| F01 | Space/profile scope; automatically add signed-in services; automatic refresh; 1/5/15/30-minute interval | Windows candidate. Choose a Space to use its attached profile. Profile preferences control discovery, manual refresh and periodic updates. Awaiting user confirmation. | Awaiting test |
| F02 | GitHub, GitLab, Linear, Jira, Feeds connections; add existing to Space; manual refresh; status/error | Windows candidate. Five service editors, attach an existing connection, refresh, pause and status. Signed-in providers still need verification. | Awaiting test |
| F03 | Connection editors: website/account/token or feeds; service filters/activity period; pause; restore dismissed; disconnect | Windows candidate. Website, token and RSS/Atom sources, service filters, GitHub period, pause, restore and disconnect. Tokens use Windows Credential Manager for unprotected profiles. Awaiting user confirmation. | Awaiting test |
| E01 | Space scope and current profile; hover previews; refresh open previews; badges; interval | Windows candidate. Space preferences, attached-profile reads, hover, timed refresh and item counts. Awaiting user confirmation. | Awaiting test |
| E02 | Per-service enablement: Google Meet/Calendar/Gmail/Fastmail/Docs/Sheets/Slides/Drive, Outlook Mail/Calendar, Teams/Microsoft 365/Kontur Talk, GitHub/GitLab/Linear/Jira/Notion/Figma, Spotify/YouTube Music | Windows candidate. Switches use the shared Aven service list including Fastmail. Live provider coverage remains unverified. | Awaiting test |
| E03 | Customize Preview entry from Essential: view, limit, account; session-only data, expired sign-in/errors, music open-player behavior | Windows candidate. Settings and Essential menu customization, session-only results, sign-in and stale states, and existing-player reads. Awaiting user confirmation. | Awaiting test |
| K01 | Search, record/reassign, disable, reset one/all; conflict/invalid/reserved handling; platform filtering | Working and user-confirmed shared Core controller + Windows editor. Preserve fractional direct scrolling and supported-action filtering. The command exclusions in `DesktopShortcuts.swift` are tracked separately in desktop F34. | Confirmed |
| I01 | Ivory/Cobalt/Midnight/Ember app appearance | Settings → App Icon previews all four choices and applies the saved choice to running windows. Windows may cache pinned shortcuts. [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-app-icon--15-december-2026). Confirmed 15 December 2026. | Confirmed |
| D01 | Haptic feedback when dragging tabs | Platform capability difference: no qualified haptic adapter in this Windows client. Omit the Mac haptic setting from Windows Settings; track the capability here. Actual Windows hardware support is not established. | Platform |
| D02 | Session-only remote debugging | Advanced → Developer tools shows opt-in, endpoint, Copy Endpoint and connection status. Each local client needs approval. [Windows ARM64 behavior and checks](../docs/UI_BEHAVIOR.md#windows-session-debugging--14-december-2026). Confirmed 14 December 2026. | Confirmed |
| D03 | Chromium settings by profile | Advanced → Chromium settings → More Settings… opens the selected profile’s Chromium page. [Windows ARM64 behavior and checks](../docs/UI_BEHAVIOR.md#windows-chromium-settings-by-profile--14-december-2026). Confirmed 14 December 2026. | Confirmed |
| D04a | Import Browser Data — bookmarks | Advanced → Workspace data opens a source and Space chooser with review, cancellation, import and results. [Windows formats](../docs/MIGRATION.md#windows-bookmarks) · [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-bookmark-import--14-december-2026). Confirmed 15 December 2026. Recheck the first-run handoff with onboarding. | Confirmed* |
| D04b | Import Browser Data — history | History import was tested with synthetic Windows profiles and shelved locally without user confirmation. | Onboarding |
| D04c | Import Browser Data — passwords and cookies | Revisit category-specific consent, profile storage and count-only results. | Onboarding |
| D04d | Additional browser sources and organization | Revisit additional browser sources, sessions, Spaces and other organization. | Onboarding |
| D05 | Restore Aven Backup: validation, replacement consent, scheduled status/cancel, restart/recovery | Handle backup restore alongside onboarding, including preview, replacement consent, cancel and recovery on restart. | Onboarding |
| D06 | Export Aven Data | Advanced → Workspace data saves portable JSON with the native Save dialog. Private Spaces and their profiles are excluded. [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-workspace-export--15-december-2026). Confirmed 15 December 2026. | Confirmed |
| D07 | Show Recovery Backups (when present) | Advanced → Workspace data → Recovery backups → Show in Explorer opens the existing folder. Hidden when unavailable. [Behavior and checks](../docs/UI_BEHAVIOR.md#windows-recovery-backups--15-december-2026). Confirmed 15 December 2026. | Confirmed |

## Windows ARM64 batch test checklist

These tests concern the local integration batch. Its first Windows build used UI `3402358C` and Core `6B498BFD`. Later deliveries changed the VPN editor, then the Settings header. The latest window checks do not requalify all providers.

All 32 disposable VM checks passed, including synthetic mailbox and website-session cases, RSS, restart and inactive VPN configuration. The shared library and Mac consumers passed 88 selected tests and an AvenUI release build. The Mac VPN helper built and the loopback race suite passed. See [UI behavior and test coverage](../docs/UI_BEHAVIOR.md#windows-integration-settings-and-shared-page-reads-15-december-2026). No live third-party accounts or Windows VPN traffic were tested. The Mac app was not installed or restarted in this Windows task.

Use a regular window. Import and restore stay on the onboarding list. Confirm each item separately after testing.

| Area | What to try | Expected behavior |
| --- | --- | --- |
| Privacy → Space VPN | Add a named HTTPS gateway. Change its name or protocol, choose a Space, save its preferences, then reopen Settings. | Saved details can be edited and removed. Windows does **not** send traffic through a tunnel or block disconnected traffic. Authentication and routing remain open under P01. |
| Live Folders | Choose a Space and connect a feed or a supported signed-in site. Try a second Space with the same profile. | The second Space can add the existing connection. Refresh updates managed pins. Pausing or disconnecting retains existing pins. Changing to an unrelated profile does not expose the connection. |
| Live Folder editor | Change the filters and restore dismissed items. Try a broken feed. | The selected filters persist. A failed refresh reports an error without deleting existing pins. |
| Dynamic Essentials | Enable badges and hover a supported Essential. Switch Spaces that share a profile and change one service switch. | Badges follow available items. Only the edited Space changes. A music preview never launches another player. |
| Customize Preview | Use the Essential menu or Settings. Try a view, item limit and account URL. | Save persists the settings and invalidates the previous preview. Cancel discards the edit. Selecting an available item opens it in a tab. |

## Settings-first implementation contract

Keep the ten-section order, fixed heading, native focus and keyboard behavior. Show unavailable groups only when the capability is relevant to Windows. Never offer an ineffective protection switch. Prefer the working route over a duplicate placeholder. Keep OS-only differences and the deliberate omissions out of the user interface.

## Windows onboarding follow-up

On 15 December 2026 Nick deferred all import work until the Windows onboarding port. Resume D04b–D04d and the backup restore flow (D05) there. Recheck the history candidate against the current branch before asking for confirmation. Export stays separate.

Nick confirmed D04a with an asterisk on 15 December 2026. Revisit bookmark
import when Windows onboarding starts. Check the first-run path alongside
the standalone Settings flow, including destination choices in a new
workspace, skipping or cancelling import, and the handoff after review.
The confirmation covers the current Settings bookmark importer only.

## Acceptance and next steps

Keep unconfirmed changes separate from confirmed work. Record the tested scope, any limitations and Nick’s decision in the feature map, then follow the [Windows worktree and publication rules](../docs/PLATFORM_DEVELOPMENT.md). Use the queue at the top for the next item.

## Historical delivery notes

The dated entries below describe earlier builds. Later decisions in the feature map supersede old priorities, PIDs and pending states. In particular, the R05 and R09 experiments were withdrawn.

Current status (8 December): audit, S00 surface and requested Windows-native design refinement are implemented. The final host Windows ARM64 UI build and 18 disposable interaction checks pass; dark regular/narrow captures were reviewed. Fresh personal delivery completed: UI `935373D9…`, PID 12936, loaded identities verified and 1,250 other package files unchanged. The theme-matched native title bar, icon sidebar, grouped rows and macOS group order are included. Current and immediate previous verified build are retained. S00 and its refined design await Nick’s confirmation. Feature rows above remain open unless explicitly described as already working; light/high-contrast rendering, screen-reader narration and physical hardware remain unverified. See `.local/windows-settings-design/` and `.local/windows-e2e/windows-settings-design/`.

Follow-up delivered 8 December: fixed top-level section titles, a persistent Profiles header gap, native close without a footer button, and omission of the Mac haptic capability row. Host Windows ARM64 build and 23 disposable checks passed; dark regular/narrow captures were reviewed. Fresh personal UI `6A247C52…` is running as PID 1552 with loaded identities verified and 1,250 other files preserved. The current build and immediate previous verified UI are retained. S00 and this follow-up still await Nick’s confirmation; missing feature-effect placeholders remain in scope. Evidence: `.local/windows-settings-header/` and `.local/windows-e2e/windows-settings-header/`.

Confirmation, 8 December: Nick accepted S00 and its design/header follow-ups. Documents was removed from the requested product scope; R06 is retired rather than counted as an implemented feature. G01/G02 are the next bounded parity slice; they remain pending until the fresh build is tested and confirmed.

Startup slice delivered 8 December: Documents UI removed, G01/G02 connected to shared preferences. Native `0196EACA…` and UI `F5612D6F…` are loaded in fresh personal PID 4676, with profile preserved and 1,249 package files unchanged. Fifteen selected Core tests, 27 Windows Settings checks and four cold-start assertions pass. Current and immediate working rollback retained. G01/G02 await Nick’s confirmation; G03 is next. Receipts: `.local/windows-settings-startup/` and `.local/windows-e2e/windows-settings-startup/`.

Nick confirmed G01/G02 on 8 December 2026. Continuing with G03 default-browser setup.


G03 qualification, 8 December: native/UI builds `B8DDC0F5…` / `635BA1E6…`, two actual-source host tests, ten disposable Windows runtime checks, two registered cold-start checks and launcher decision checks pass. The Windows Default Apps page lists Aven’s HTTP/HTTPS handlers; existing defaults remain unchanged. A missing qualified singleton route was fixed, with ordinary-tab delivery while the richer Links/Traffic Control policy remains pending. Temporary registration and test actors are retired. G03 is delivered in visible personal PID 9540 with exact loaded identities verified, regular profile preserved and immediate rollback retained; Nick confirmed Make Default works on 8 December 2026. Next: G05/G06/G07 transparency, priority 2. Receipts: `.local/windows-settings-default/` and `.local/windows-e2e/windows-settings-default/`.

G05/G06/G07 qualification, 8 December: seven shared policy tests and eleven disposable Windows runtime checks pass, including actual computed page styles, retained documents on toggle, unsupported-navigation cleanup, regular Glance, private-page exclusion, draft validation/cancel, reset, and automatic/manual update controls. Native/Core/UI builds are terminal 0; final loaded identities are `0798AFD8…` / `4C1775F1…` / `87DD23B4…`. Installed and normally relaunched as personal PID 6548 after exact old PID 9540 retired with exit 0. Regular profile preserved; previous confirmed default-browser cohort retained as rollback. Licensed catalog assets ship beside the executable. Full canonical WinUI suite and physical trackpad scrolling were not run. Confirmation remains pending. Receipts: `.local/windows-settings-transparency/`, `.local/windows-e2e/windows-settings-transparency/`. The shared native producer now consumes the explicitly qualified style-interface graph transition; no additional runtime DLL or SDK change.

8 December follow-up: G05–G07 are still pending. Nick reports no visible web transparency on YouTube or GitHub. The disposable page reproduces a transparent CSS background rendered over solid black; the earlier CSS-only qualification did not establish composited transparency. The Windows native/XAML backdrop correction is being qualified with real pixel comparisons before another delivery.

8 December correction qualified: the controls keep their native page aperture; an inert sibling paints the existing background below Chromium. Windows uses Aven's macOS adopted-stylesheet ordering so YouTube's important root background no longer wins. Native `A95C67F1…` / UI `8A6D2864…` pass physical regular/Glance click and typing, private exclusion, command-bar dismissal, late-author-style and navigation/Back checks. On/off/on screenshot samples match the Space background, white, then the same Space color without replacing the page. GitHub Explore and populated YouTube search results were visually verified. Full canonical WinUI, high contrast, touch and physical trackpad checks remain unrun. G05–G07 stay pending user confirmation; see the correction/provenance record in `docs/UI_BEHAVIOR.md`.

Correction delivered for testing: fresh visible Windows PID 308, exact loaded native/UI/Core/repository identities verified after normal retirement of PID 6548. Profile preserved, immediate rollback retained, older rollback retired; G05–G07 still await Nick’s confirmation. Final receipt: `.local/windows-settings-transparency/backdrop-final-verification.json`.

Nick confirmed the corrected transparency delivery on 8 December 2026. G05–G07 are complete. A separate reported startup issue is under investigation: an already-selected restored tab can appear blank until clicked again; first-selection behavior will also be checked.

8 December blank-page follow-up: opening Settings reproducibly hid the loaded YouTube page and left it hidden after closing. The Windows page-paint admission now permits a separate Settings window while retaining input/focus restrictions. Actual-source regression fails before the change and passes afterward; fresh WinUI `C97AA3F6…` passes six disposable runtime checks, including repeated Settings cycles, retained page/input, selected startup and first selection of a background YouTube video. Launch-only failure was not independently reproduced. This correction awaits Nick’s confirmation; transparency G05–G07 remain confirmed. Evidence: `.local/windows-restored-page/` and `.local/windows-e2e/windows-restored-page/`.

Settings blank-page correction delivered: normal exit of exact installed PID 2800, fresh visible/foreground PID 10768 with loaded WinUI `C97AA3F6…`, unchanged native/Core/repository, preserved regular profile and previous working rollback. The initial handoff guard detected that the earlier personal PID had changed and stopped before touching the app; current process/profile/build were verified before retry. Final receipt: `.local/windows-restored-page/final-verification.json`. Nick confirmed the correction on 8 December 2026. Next: P02/P03, independent ad/tracker blocking and exact-host exceptions (priority 3).

P02/P03 delivered, 8 December: the shared content-blocking preferences and existing licensed Rust engine now drive Windows requests and Privacy controls. Three Rust tests, eight selected Core tests, 15 disposable Windows request/UI checks and three restart/cross-profile checks pass. The real request checks cover independent categories, normalization, duplicate preservation, exact hosts versus subdomains, embedded frames, redirects, top-level navigation, private browsing and Glance. Initial fixture failures were an omitted local hostname mapping and a missing test-window activation before profile switching; retained receipts record both. No browser code change was needed for those failures.

The fresh host-built native/UI/Core/blocking modules were installed and verified in personal Windows PID 6128 after normal exit of PID 10768. The initial installation check ran before lazy loading of the blocking DLL; a separate follow-up verified all five loaded modules in the same replacement process. The regular profile and immediate working rollback were preserved. Evidence: `.local/windows-content-blocking/` and `.local/windows-e2e/windows-content-blocking/`. Live YouTube ad formats, x64 runtime and the full canonical WinUI suite remain unverified. Nick confirmed P02/P03 on 8 December 2026; Windows page-action counters are outside this slice. Next: R02, profile management.

### R02 delivered for confirmation — 8 December 2026

Settings → Profiles → Manage Profiles now creates, renames and removes unused profiles through the existing shared drafts. Removal preserves site data and refuses references; the picker/header remain fixed. Shared dismissal now closes the profile picker/dialog before Settings, menu/dialog handoffs preserve focus, and new profiles load their native search/download settings immediately. The complete preference/manager callback group remains separate, so later profile and Autofill gaps remain placeholders.

Eleven selected shared profile tests and nine Windows workflow checks plus four cold-start checks pass. Clean native `E099B9C1…`, UI `F2FDF1D7…` and Core `970AD7B4…` were built on the macOS host and tested in the owned Windows ARM64 candidate, then installed after normal exit of PID 6128. Replacement PID 2492 loaded all five expected modules and is visible/foreground. The personal profile and immediate working rollback are preserved. Source/build/runtime/retirement receipts are in `.local/windows-profile-management/` and `.local/windows-e2e/windows-profile-management/`. Nick confirmed R02 functionality on 9 December 2026; the header refinement below is separate. Physical input/IME, Narrator, x64 and the full canonical WinUI suite were not run.

### R02 grouped header — 9 December 2026

Nick confirmed profile-management functionality and requested a grouped header. Windows now places the Browsing profile label and picker together, with Manage Profiles at the trailing edge and the Space usage count below, directly on the Settings surface without a surrounding card, per Nick's clarification. The group remains fixed above scrolling preferences. Narrow layouts put the label above the controls. The menu uses the native dropdown indicator. Profile actions, persistence and protection are unchanged. Fresh Windows ARM64 UI build and six owned-candidate layout/menu/keyboard checks passed; normal/narrow screenshots reviewed. The final card-free revision passed all six checks and visual review, then was installed and normally relaunched as PID 12900 with UI `FEA2A996…`; all five loaded module identities were verified. Personal profile data and the immediate user-confirmed profile UI were preserved. Nick accepted the final layout by requesting the next settings item on 10 December 2026.


### R05 delivered for confirmation — 10 December 2026

Profiles → Tabs now offers Never, 12 hours, 24 hours, 7 days and 30 days. A regular-primary timer runs each minute without requiring Settings to be open. It archives eligible inactive tabs through the shared transaction, preserving navigation and retaining protected selections, pins, splits, unknown/recent visits and native page/media/unload/ownership exclusions. Failed persistence leaves the tab and live page intact.

Fourteen selected shared tests, the actual native method under ASan/UBSan, fresh host cross-builds and scoped style checks pass. Eight Windows ARM64 checks verified all periods, independent profiles, Never, restored/absent tab archival, retention exceptions, history preservation and scheduling/readback across a cold restart. The final candidate exited normally; all fixture actors retired. Earlier startup stalls and test-helper failures are retained as evidence, with successful post-restart qualification recorded separately.

Native `5985D9CE…`, UI `E8534C01…` and Core `48981930…` are installed in personal Windows PID 6048, visible/foreground with all five expected modules verified. The existing profile and immediate verified rollback are preserved. Evidence: `.local/windows-auto-archive/` and `.local/windows-e2e/windows-auto-archive/`. Real-site media/form retention, physical input/IME, Narrator, x64 and the full WinUI suite remain unverified. Nick confirmed R05 on 10 December 2026; continuing with R08 browsing-data launchers.

### R08 confirmed — 10 December 2026

**Settings → Profiles → Browsing data** now exposes all six managers for the selected accessible profile. The shared transaction reuses or creates that profile's Space and opens a selected ordinary tab; the original Space, tabs and archive stay intact. Settings hides after the owned-page handoff and reopens without a stale read error. Opening Chromium's clear-data dialog performs no deletion; R09, **Clear Aven Archived Tabs**, is a separate Aven operation, delivered below.

Qualification found and fixed two underlying native gaps: the saved-tab navigation gate previously allowed only Search Settings, and Chromium's card/data pages expected read-only account-status messages despite Aven's disabled Chromium profile handlers. The fixed gate admits only Core's known destination for the exact saved tab/profile. The account bridge registers only sync-status/stored-account reads and reports Chromium sync unavailable, with no accounts or account-management commands. Aven's profile protections remain in place.

Fourteen shared routing/profile tests pass, including a profile with no Space, regular-child routing, stale owner/selection and failed persistence. Five actual-source native policy tests pass, including the read-only callback allowlist, malformed requests and disabled status. Nine Windows runtime checks pass on the final candidate: six rendered managers; notification preference isolation between two actual Chromium profiles; retained preference after switching back; and Settings reopening without a stale error. The disposable browser quit normally and its fixture server retired. Scoped Swift/Python style checks, direct checks of the three owned native headers, exact Core/UI exports and module/source identities passed. The repository style wrapper excludes these Windows C++ paths; unrelated whole-file native formatting was not applied.

Native `8902664A…`, UI `D0583EA8…` and Core `EBC13169…` are installed in Windows PID 2396, visible/foreground with all five loaded modules verified. Previous personal PID 6048 quit normally; the existing profile and the immediately preceding confirmed Auto-Archive build are preserved. Evidence: `.local/windows-profile-pages/` and `.local/windows-e2e/windows-profile-pages/`. Full WinUI suite, encrypted-profile UI flows, physical input/IME, Narrator and Windows x64 remain unverified. No destructive clear-data operation was performed. Nick confirmed R08 on 10 December 2026.

Provenance: Nick's written settings-parity requirements; Aven-authored macOS Profiles controls, shared profile transaction and Windows owned-window contracts; official Chromium source in the pinned Windows checkout (`settings_ui.cc`, `people_handler.cc`, and Settings account/data components), inspected 10 December 2026. Implementation references: `DesktopProfileSettings.swift`, `desktop.cc`, `ProfileSettings.h`, `SettingsWindow.h`, and `protected_profiles.patch`. No third-party proprietary implementation material was used.
### R09 delivered for confirmation — 10 December 2026

**Settings → Profiles → Aven archive** now clears only the selected profile's archived tabs. The native confirmation names that profile, defaults to Cancel and explains that open tabs/session history remain separate. Cancel/Return/Escape preserve the archive; completion updates the count, disables the empty action, announces the result and returns keyboard focus to Manage Profiles. The existing Core draft refuses stale profile/archive state and inaccessible profiles, and failed persistence leaves the transaction unchanged. Other profiles' archived records and referenced navigation remain intact. The available draft capability replaces the placeholder independently of the unfinished autofill controls; Library/Settings refresh after a successful save.

Twelve selected shared tests pass, including a new cancellation/blocked-persistence check and the existing stale-confirmation/profile-isolation test. The tested Core draft open/save bodies match the already-qualified Windows source exactly; no Core rebuild or ABI change was needed. Seven Windows checks pass on the fresh host-built native/UI candidate: named confirmation and safe default/focus return; Escape; selected-profile deletion with other archive/open-tab/navigation preservation; empty-result state; switching profiles; unchanged live document and real Back/Forward history; and persistence across normal restart. Confirmation/result screenshots were reviewed. The test browser and loopback server retired normally before delivery. Scoped Swift style, direct owned-header formatting, source identities and loaded-module checks pass.

Three test-fixture corrections are retained with the results: compare archive records independently of JSON field order; avoid a test-only scroll that moved focus after successful clearing; and create actual browser history before testing Back/Forward rather than assuming seeded JSON creates Chromium history. No additional product change was needed for those corrections. The first new Core test expected an I/O status for a directory occupying the workspace path; the existing path-validation boundary correctly returned invalid, and the test now asserts that boundary plus unchanged state and a successful retry.

Native `621EBD9C…` and UI `C1011FBF…`, with unchanged Core `EBC13169…`, are installed in personal Windows PID 5860. Previous PID 2396 quit normally; all five loaded modules and 1,256 unchanged package files match the verified candidate. The personal profile is preserved and the immediately preceding confirmed R08 build remains the rollback. Evidence: `.local/windows-clear-archive/` and `.local/windows-e2e/windows-clear-archive/`. Full WinUI, Narrator, physical input/IME, encrypted-profile UI and Windows x64 remain unverified; user confirmation is pending.

Provenance: Nick's written settings-parity request and confirmed continuation, plus Aven-authored Core archive drafts, Windows Settings and Library callbacks inspected 10 December 2026. Implementation references: `DesktopProfileSettings.swift`, `DesktopProfileSettingsTests.swift`, `ProfileSettings.h`, `SettingsParity.h`, `SettingsWindow.h` and `window.cc`. No third-party implementation research or copied assets.

### L03b delivered for confirmation — 10 December 2026

Settings → Links → Hover previews exposes the shared Shift/Alt/Control/Windows/Off preference. The passive card retains source focus, can hand its loaded page into Quick View and then a tab, and respects assigned profiles through safe redirects. Native host admission and the qualified Core promotion guard now preserve distinct source and preview profiles. Alt used to present a preview no longer enters the hidden native menu loop on release; explicit system-menu requests remain available.

Three selected Core tests, the native policy suite under ASan/UBSan, host cross-builds, 19 changed-range formatting checks, nine Windows ARM64 workflow checks and one cold-start check pass. The exact disposable browser/server retired. Fresh native `192E0001…`, UI `304D2D6B…` and Core `5D5D39D8…` were installed after normal exit of PID 11548; successor PID 11016 is visible/foreground and all five loaded module identities match. Personal data and the immediately preceding working build are preserved. Evidence: `.local/windows-hover-settings/` and `.local/windows-e2e/windows-hover-settings/`.

L03b awaits Nick’s confirmation. L05a is the next repair: qualification separately reproduced a restored tab becoming blank after its own host was assigned to another profile. Final hover tests use distinct source/target hosts and retain the separate failure evidence; they do not claim that restore case is fixed. Private previews remain L03c. Real secondary-window interaction, Windows-key input, Narrator, minimum-version/x64 runtime and the full canonical WinUI suite were not run.

### L03b hover activation correction — 10 December 2026

Nick reported neither Shift nor Alt opening previews. Both failures were reproduced in a disposable Windows ARM64 browser while browser controls retained keyboard focus; both worked after focusing a page field. Regular hover admission now follows the hit-tested page without requiring keyboard focus in that page. Native and accessible focus stay where they were. Owner, source/document/profile, capture and competing-UI checks remain intact.

The focused before/after cases, Settings dismissal, the existing nine-case modifier/profile/adoption suite, and an Alt cold-restart case pass (15 successor checks). Fresh native hash `F447C3F9…`, unchanged UI `304D2D6B…` and Core `5D5D39D8…` are loaded in Windows Aven PID1348 after normal retirement of PID11016. The profile and immediate rollback are preserved. Receipts/provenance: `.local/windows-hover-activation/`, `.local/windows-e2e/windows-hover-activation/`. Scoped lint and changed-method formatting pass; whole-file formatting reports unrelated existing findings. Physical modifier input awaits Nick; this does not close L03b or advance L05a.

### Source-tab Quick View correction — 11 December 2026

Nick requested independent retained Quick Views per tab, tab switching while a preview is open, and a persistent source-row indicator to the right of the close action. The Windows regular-window candidate implements that ownership and presentation, includes retained children in close consent and profile teardown, and routes configured tab-switching shortcuts from previews. Seven focused Core/bridge tests, host cross-builds and seven isolated Windows runtime checks pass, including configured Ctrl+2 from the preview, independent draft/document retention, close/quit vetoes and cold restart. The fresh build is installed and normally relaunched with loaded identities verified; the original profile and immediate working rollback are preserved. User confirmation remains pending. L03b’s earlier modifier confirmation and L05a’s separate restore repair are not marked complete by this request. Provenance and implementation references are in `docs/UI_BEHAVIOR.md`; receipts are `.local/windows-quick-view-tabs/`.

Essential indicator follow-up, 11 December 2026: the persistent Quick View control is now framed in the Essential’s upper-right corner. Three isolated Windows checks and visual review pass for the four-tile layout, restoring the retained draft, and removing only the badge after preview close. The fresh UI build is installed and normally relaunched; user confirmation remains pending. See the follow-up in `docs/UI_BEHAVIOR.md` and `.local/windows-e2e/windows-quick-view-tabs/essential*`.

Favicon/restoration follow-up, 11 December 2026: Nick requested the preview page’s favicon in the Essential badge and immediate restoration without unloading. Both are implemented, including live hidden-preview favicon updates. Isolated qualification also reproduced a concurrent quit interrupting preview exit; prompt admission now preserves that exit completion. All 13 isolated final-candidate checks pass, and the fresh native/UI build is installed and normally relaunched with its loaded identities verified. The original profile and immediate working rollback are preserved. User confirmation remains pending.


### Essential selection appearance confirmed — 11 December 2026

Nick confirmed favicon-colored selected Essential fills/outlines, multicolor gradients and neutral unselected hover on the fresh Windows UI `833212AC…`. Light/dark and retained Quick View checks passed; personal PID 8292 was verified after normal relaunch. This confirms the color refinement; earlier modifier and broader Quick View acceptance are not inferred. Source/provenance and verification limits are in `docs/UI_BEHAVIOR.md`; receipt `.local/windows-quick-view-tabs/colors-final.json`. Continue with the separately recorded L05a restored-profile routing regression.

### L05a restored-profile repair delivered — 11 December 2026

The old Windows cohort reproduced both blank cases with no page request. The successor follows the existing shared `createdPage` / `acceptPageBinding` policy before page adoption and rejects changed tab/Space/URL/profile/assignment inputs. Existing live pages are retained, cross-profile history/title/favicon are cleared, and tab identity, pin/layout/selection and the Space profile stay intact. Six new bridge checks plus five existing shared profile checks pass. The real Windows candidate loaded both restored pages with only the assigned profile cookie, while the control tab retained the source cookie; both final five-check runtime runs pass, including a further cold process start. An initial harness label assumed the old tab title, and a nested parameter reused the cold receipt name; both fixture issues were corrected and the final separate cold receipt passed. These were test-runner issues, with no additional product changes.

The verified build was installed and relaunched normally: old PID 8292 retired, new PID 7104 is foreground/visible with Native `306A04D3…`, Core `D217F90D…` and unchanged UI `833212AC…`. The original profile, other package components and immediate working rollback are preserved; disposable actors are retired. Nick confirmed this repair on 11 December 2026. Earlier L03b physical modifier acceptance remains separate. Implementation/provenance and focused verification limits: `docs/UI_BEHAVIOR.md`; receipts `.local/windows-profile-restore/` and `.local/windows-e2e/windows-profile-restore/`.


### L03b confirmed with a VM limitation — 13 December 2026

Nick accepted regular-window hover previews with a caveat. The VM did not
reliably pass held modifier keys through to Windows, so manual Shift and Alt
input remains unverified. The isolated checks recorded on 10 December
passed after the focus correction. This acceptance excludes private
previews (L03c).

### L03c private link previews confirmed with a caveat — 14 December 2026

Nick accepted private previews with the same caveat as L03b. The VM
does not reliably forward held modifier keys from the host. Fifteen
isolated Windows ARM64 checks passed with input generated inside Windows.
Physical Shift and Alt forwarding remains unverified.
