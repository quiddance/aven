# AvenUI migration inventory

This inventory covers all 66 Swift files under `platforms/macos/Sources/AvenUI`, plus the preview entry point. Each row identifies the data or behavior a shared client can consume, and the macOS implementation that keeps rendering and platform behavior intact. File anchors describe the 12 November 2026 working tree. Keep existing `@testable AvenUI` entry points and `EngineSmoke.swift` compatible throughout.

## Window, lifecycle, and routing

| Source | Core work | Client and compatibility |
|---|---|---|
| `AvenWindow.swift:218,256,427,475,550,877,970,1114` | Startup/onboarding/restore choices, ordered replay of pending external links, private-session create/cancel, mirrored-window restore policy, close and quit preflight, restart receipt commit/discard, command priority and capabilities, dynamic menu item data. Preserve 32-window cap, dedup, scoped state and stale private engine cleanup. | Keep AppKit entry exports, NSWindow/NSApp activation, screen/frame validation, native menu identifiers and selectors, responder/IME priority, keyboard monitors, share picker and Cocoa termination. EngineSmoke constructs the existing controller. |
| `AvenView.swift:42,345,400,409,547,656,709,762` | Project visible mode and action availability, route Space edit/delete/drop commands by stable ID, share validated edit commit/debounce where it affects persisted state, decide which context changes cancel capture and previews. | Local drafts, UI layout and clips, hover corridors/timing, pointer frame hit tests, effects/animation, view mounting and hidden input/AX behavior. Library hides a live page without recreating it. |
| `AvenPrompt.swift:4,23,38,117` | Quit opt-out preference, typed confirmation outcome and request lifetime; normalize prompts that are product-owned. | Preserve `warnBeforeQuitting` preference, exported JavaScript prompt entry point, native keyboard/default button/sheet and trusted origin presentation. Chromium stays authoritative for renderer dialogs. |
| `WindowControls.swift` | Consume window capability and commands where shared. | Native window controls, AppKit-specific rollover, titlebar and accessibility. |
| `WindowControlsPanel.swift` | Consume semantic window control state. | Geometry, top hover, opacity/transition and Reduce Motion. |

## Command, address, and page actions

| Source | Core work | Client and compatibility |
|---|---|---|
| `CommandBar.swift:4–50,62–106,183–278,314–320` | Session intent, active profile/provider, privacy and split exclusions, recency, dedup, stable result identity and selection, debounce/cancel and stale result guard, typed submit. Keep separate comparison URL, redacted display URL, and original navigation URL. Preserve consent, no-cookie request, payload limits and query/request revalidation. | Keep view, width and height helpers, scroll and focus, keyboard selectors, row AX, and animation. Preserve `CommandBarResult` and helpers through compatibility forwarding. Supply lookup transport and image resources through adapters. |
| `CommandBarInput.swift:54` | Send semantic field edits and commands after IME processing. | Native field editor, selection, marked-text precedence and key dispatch. |
| `AddressBar.swift:74` | Display and copy address selection, connection security classification and control eligibility from typed page state. | Render icons, loading progress, hover and context menu. Chromium evaluates TLS. |
| `PageFindBar.swift:11` | Query/result/active match, session ownership, clear/next/previous and dismiss commands. | Text field, binding compatibility and focus restore. |
| `SearchProviderBadge.swift:35,49` | Share provider/favicon lookup policy when source and privacy scope match; identity and cancellation belong to the service. | Native image decode, representative color and treatment of transparent pixels are rendering. Preserve tested color helper. Do not conflate provider icon HTTP with Chromium profile favicon lookup. |
| `WebsiteFavicon.swift:25–42` | Lookup order for live/archive/cache/profile, stale URL/profile completion guard, return bytes or an asset key. | Platform image conversion and rendering. |
| `PageActions.swift:82–129,184–245,295` | Action descriptors, display capability, site and profile targeting, host rules and action dispatch, zoom/transparency/extension state. | Menu/popover presentation, native print/save/share/cert dialogs and local focus. Chromium enforces permissions and valid actions. |
| `PermissionBubble.swift:15–41,73–77` | Quiet/active and current-request state, shown and one-shot answered states, request ID/generation and response routing. | Keep request object at trusted adapter. Preserve origin, real activation and one-shot semantics. Render accessible prompt, then return ID and user response. |
| `ExtensionActions.swift:6–40,167–198` | Validate extension metadata and badge values, profile pin state, current page/profile/action eligibility, stale invocation checks. | Native image and popup surface, positioning/lifetime glue. Chromium authorizes the active extension and private mode. Preserve `ExtensionActionItem` compatibility. |
| `TabMediaControls.swift:20–82` | Media rows, effective mute, available playback commands, return-to-source action. | Render controls, native playback bridge. Actual media session remains Chromium. |
| `DeveloperToolbar.swift:8–63,191,321–346,502–550` | Developer tool/capture eligibility, stable request identity, stale result suppression, normalized crop rules where reusable, command routing and screenshot library registration. | Native capture and image processing/pasteboard/save panel, canvas geometry and render. Chromium owns approval for remote debugging. Keep capture geometry helpers test-visible. |
| `ReaderView.swift:73` | Article identity, translate eligibility, request lifecycle/result/failure/cancellation, display mode and read commands. | Typography, scroll and Apple Translation task/availability/languages. Unsupported platform capability is explicit. |
| `ScreenshotWallpaper.swift` | Share semantic apply-wallpaper eligibility and request result where a client supports it. | AppKit desktop update, image/video capture/encoding, temporary artifacts, display selection and OS capability. |

## Live pages and auxiliary sessions

| Source | Core work | Client and compatibility |
|---|---|---|
| `Glance.swift:39–95,125–267,268–328,335–401` | Route and own auxiliary sessions, stable source/page/profile IDs, persisted records, age archive, dedup/single Quick View, link priority, pending loads, committed identity, renderer Escape, subtree close order and veto, same-profile promotion transfer vs cross-profile reopen. | Native Glance windows, screen positioning, Carbon registration, pointer modifiers, host focus, animation completion and view geometry. Keep `GlanceCoordinator`, `GlanceSession` and EngineSmoke hooks. |
| `QuickView.swift:5–21,98–136` | Source/preview/session identity, semantic open/dismiss/promote, committed URL and loading/error/available actions. | View phase, origin geometry, transform, opacity, input/AX gating, retention of source page and native host. Keep tested layout helpers. |
| `QuickViewTabButton.swift:15–49` | Derive back/forward/load/close/action availability and dispatch by active preview ID. | Styles, hover, action ordering and accessible control names as currently rendered. |
| `LinkHoverPreview.swift:6–16,49–218` | Normalize trigger intent, dwell policy and revalidation, URL/profile eligibility, one preview, stale create and redirect handling, separate preview load mode, expand by adopting identical live page. | NSEvent, pointer distance/native hit test and coordinates, display and attachment. Revalidate current owner after every async event. |
| `PageHost.swift:19–130` | Consume attach, visibility and focus intents; relay observed host events if needed. | Preserve live `AVPage`/`NSView` attachment, resize, clipping, opacity, hit testing, native focus, coordinate conversion and one active physical host. |
| `SplitBoard.swift:23–107` | Semantic ordered panes, selection, drag/drop proposal, eligibility and commit. | Page host layout, divider, grip, preview visuals, actual viewport and pointer capture. |
| `SplitGeometry.swift:4,52` | Reuse deterministic pane/slot geometry and preview layout functions where inputs are platform-neutral. | Maintain tested types and Cocoa geometry adapters as needed. Caller supplies available rect, spacing and scale. |

## Tabs and Spaces

| Source | Core work | Client and compatibility |
|---|---|---|
| `TabSidebar.swift:77–126,189–213,266–414,691–915` | Ordered section/folder tree, visible split anchor, capacity/placement and drop eligibility, folder query and recency, menu actions/capabilities, editor requests and pinned name/address/icon validation. Preserve same-Space whole-split reorder, pane detach on successful commit and private restrictions. | Display cells, popovers, context menus, accessibility, hover timing, focus and drop geometry. Shared backend rechecks any captured IDs at commit. |
| `TabDrag.swift:6–65,115–188` | Share drop candidates and intent resolution, specific-target precedence, cue identity, canceled/once-only commit. Expose pure policy separately from gesture sampling. | Native pointer capture/coordinates, drag ghost, haptics, escape monitor and animation completion. Keep `TabDragSession` registration hooks used by tests and EngineSmoke. |
| `TabDropLocation.swift:4,18,44` | Deterministic drop target/insertion decision from ordered rows and normalized geometry. | Actual view rects, insertion indicator and measured rows are presentation. |
| `TabRowMotion.swift:4–39` | Reuse `TabStackOrder` and follower order as a projection. | Spring, stagger, offsets and row lifetime presentation. |
| `SidebarTabReveal.swift:55–70` | Optional shared offscreen edge decision if native clients reuse it. | Capture row anchors, scroll programmatically, render edge affordance. |
| `EssentialsLayout.swift:4` | Reuse grid order and drop preview placement. | Dimensions and rendering supplied by the client. |
| `SidebarSpaces.swift:4–21` | Share transition direction if needed, given ordered Space IDs. Selection belongs to core. | Pending pane rendering, coalescing/animation, drop/AX suppression and local timing. |
| `SidebarStyle.swift` | Consume palette, enabled state and semantic edge events. | Native hover corridor, global tracking, styles, native pointer behavior and drawing. |
| `SidebarControls.swift` | Consume semantic capability/navigation state. | Draw controls and progress, preserve labels, hit targets and animation. |
| `SpaceHeader.swift` | Consume selected Space identity and collapsed/action state. | Header layout, hover and focus effects. |
| `SpaceEditor.swift:5–12` | Typed editor target/actions and validated Space mutation, theme policy from core. | Draft text/focus/geometry and picker presentation. |
| `SpaceSettings.swift:5–23,37–68,116–167` | Semantic menu IDs and eligible Space/profile/rename/delete/export/folder operations. | Present native menu, icons and confirmation. |
| `SpaceThemeControls.swift:134–161,284–302` | Share presets, color count and validated theme mutations as model semantics. | Canvas/wheel coordinates, native color wells and sliders, drawing/drag feedback. |
| `SpacesManager.swift:13–48` | Stable selection, available actions and ordered Space/tab projections; use same mutation path as sidebar. | Layout, reordering gestures, editor placement and scrolling. |
| `BrowserBackground.swift` | Read effective Space/theme, tint/opacity/grain and private defaults from shared state. | Blur, grain generation, Core Animation, OS appearance and compositor. |
| `FolderIcon.swift` | Read folder state and icon token. | Render and animate glyph and disclosure. |
| `EmojiField.swift` | Reuse saved icon validation and semantics. | Native emoji field, editing/focus and picker. |

## Settings and capability panels

| Source | Core work | Client and compatibility |
|---|---|---|
| `SettingsWindow.swift:70–108,235,416–446` | Typed section/navigation request and data projections, validated preference commands, export/restore state and outcome. Preserve export omission of session history. | Native fixed window, `NSWindow` state and navigation, path picker/reveal, rendering. |
| `ProfileSettings.swift:14–22,138,170–208,234–389` | Profile selection/fallback, stale refresh guards, validation and action eligibility, traffic rule ordering/matching and preview, captured profile ID for async results. | Panels and profile picker, input drafts and display. Chromium controls managed prefs and canonical writes. |
| `ShortcutSettings.swift:5–42,90–165,183–216` | Command catalog/categories, current/default/disabled state, conflict validation, restore and malformed warnings. | Physical capture, platform glyphs, native accelerator and Dock icon presentation. |
| `SearchProviderSettings.swift:10–15,36,61–67` | Provider duplicate/name/template rules, destination selection, validated add/remove. | Draft input, picker and confirmation visuals. |
| `WebsiteProfileSettings.swift:24–57,81` | Effective hostname list, assignment validation, add/update/delete, scope. | Render editor and table, target by stable profile ID. |
| `AutofillSettings.swift:9,46–60` | Typed value, managed/available flags and permitted actions per profile. | Present controls; Chromium retains credentials and authoritative PrefService. |
| `DebuggingSettings.swift:8–10,20–24,31–56` | Availability, enable/request state, startup timeout and status. | Clipboard and native approval UI. Keep Chromium validation and data directory restrictions. |
| `ContentBlockingSettings.swift:48–88` | Exception normalization, validated host and global switches, action eligibility. | Local drafts and settings view. |
| `SiteAppearanceControls.swift:11–17,89–117` | Effective mode/override, restore/default eligibility and validated mutation. | Popover, switches and local animation. |
| `SiteTransparencySettings.swift:10–22,79–101,133–148` | Catalog and custom rule list/search, effective fallback and validated save/reset. | Render site list and edit controls. |
| `StyleUpdateControls.swift:4–24` | Consume shared update status, availability and trigger command. | Button, text, progress and navigation. |

## Onboarding, imports, updates, and library

| Source | Core work | Client and compatibility |
|---|---|---|
| `OnboardingView.swift:5–50,55–74,335–382,411–449` | Source IDs/categories and default selection, async discovery identity, one import job, ordered category outcomes, stable destination, skip/resume/finish flow. | Browser discovery through OS adapter, copy/icons, tour layout, settings prompts and animations. Preserve `ImportBrowser.installed(using:)`. |
| `OnboardingTourPreview.swift:3–55` | Share feature step IDs/order and semantic data if reused. | Tour demonstration rendering and motion. |
| `OnboardingIntro.swift` | Consume intro phase and skip/complete intent. | Artwork and timeline animation, reduced motion. |
| `WorkspaceMigrationView.swift:5–84,219–305` | Mode/category, parsed payload/preview/destination/availability, guarded read/apply, consent and summaries, duplicate restore guard. | Native picker/security-scoped access. Keep credential file reference inside trusted import job. |
| `BrowserUpdates.swift:7–109` | App-wide `AvenAutomaticallyUpdates` default, four-hour cancellable schedule, offer/stage validity, preview single consumption, approval, restart and receipt lifecycle, failure. | UserDefaults/process/installer adapters and local badge visuals. Keep preview entry point and update-signing trust in existing helpers. |
| `WhatsNewView.swift:27–100` | Release notes parsing into typed blocks, preserve code indentation and list/heading semantics. | Fonts, rich layout and preview fixture. Keep `ReleaseNotesLayout` compatibility. |
| `DownloadViews.swift:55–129,145–205` | Search/filter/reset/load-more eligibility, stable action IDs and statuses, file/media/action availability, date grouping if shared. | Native preview/thumb/icon rendering, flight animation and near-end scroll detection. Use verified identity in service before open/reveal. |
| `DownloadPreview.swift:12–36` | Semantic empty/progress/blocked/missing/available preview state and verified file reference. | Quick Look, thumbnails, native open, screen layout. Preserve `AvenFilePreview` identifier. |
| `LibraryView.swift:49–53` | Archive search/order/selection and library navigation, page visibility intent. | Draw navigation and transitions, measure scrolling. |
| `ToastView.swift:26–38` | Identity-based expiry/replace/dismiss policy; optional semantic hold signal for hover. | Render and announce via AX; pointer detection and fade. |

## Native support and frozen harness

| Source | Core work | Client and compatibility |
|---|---|---|
| `AvenPopover.swift:28,125,177,222,260` | Typed action result and dismissal reason where useful. | Native click consumption, placement, window events, focus, AX and animation. Keep `AvenPopoverLayout.frame` behavior for tests. |
| `AboutWindow.swift` | Pass product/version and other display metadata when already available from a common service. | Native About window, links, license acknowledgement and bundled artwork. |
| `EngineSmoke.swift` | Existing driver exercises the actual core through compatibility types. | Freeze the entire file. It reads native view trees, drives windows and inputs, compares page identity, and checks current AX/menu and data contracts. |
| `platforms/macos/Sources/AvenPreview/main.swift:1–16` | Same core rules through the existing nil-engine client path. | Keep the native preview launch and isolated preview workspace path. |

At the end, search `AvenUI` for writes to `store.workspace`, `store.*Presented`, direct `store.engine` usage and calls on `store.selectedPage`. Every production instance should be a command, a platform adapter, or documented local presentation state. Tests and the smoke driver can retain their existing compatibility access. Do the same sweep for duplication of input validation, private/profile rules, and action-eligibility branches. A projection supplies UI state. The core or trusted engine revalidates on commit.
