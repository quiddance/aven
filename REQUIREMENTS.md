# Aven product requirements

The product is named **Aven**, including public branding and our own modules and code. [AGENTS.md](AGENTS.md) governs research inputs and independent implementation.

## Product direction

Build a native macOS browser with Spaces, vertical tabs, and local profiles. The exclusions below define the product scope. Screenshots are optional examples of how an interface can be, never requirements or acceptance criteria (AC).

## Platform development requirements

Use one worktree, branch and pull request per task. When Linear is accessible, find or create a ticket for the requested platform first. Name the branch `<platform>/<TICKET>-<short-description>` and title the PR `<type>(<platform>): <TICKET> <description>` following the [task workflow](docs/PLATFORM_DEVELOPMENT.md#start-a-task). Implement shareable non-UI behavior once and include all affected clients in the same task. Each root agent must obtain independent higher-effort safety reviews, meet the applicable checks and confirmation requirements, then verify the PR has merged into `main` before starting the next task. Mark parity gaps complete only after user confirmation. See [Platform development](docs/PLATFORM_DEVELOPMENT.md).

## Required architecture

| Layer | Requirement |
|---|---|
| Engine | A Chromium fork |
| Browser framework | Our own middle layer between Chromium and the UI |
| Native UI | SwiftUI, with deliberate visual design, polished animations, and native interactions |

The middle framework should expose browser operations, state, events, and native page hosting to the SwiftUI layer. Design its API, ownership, and language boundaries independently using Aven's behavioral requirements, official Chromium source and APIs, and Apple platform APIs. Proprietary third-party interfaces are outside the implementation inputs.

## Excluded product features and machinery

Aven excludes AI features, cloud sync, and the following vendor services:

- No browser AI features.
- No cloud sync.
- No mandatory account or sign-in to use the browser.
- No behavioral telemetry, website tracking, session recordings, user or device identifiers, or raw crash and error data. A single [diagnostics](docs/DIAGNOSTICS.md) switch in onboarding and Privacy defaults off. All reports require revocable opt-in. Count the first installation once and each subsequent installation as an update, including same-version reinstalls. Relaunches send no counts. The same opt-in covers crashes and handled errors. Reports carry the platform and numeric OS and browser versions. Faults can include a fixed code, bounded Aven-only code offsets, a shared build ID and a coarse repeat band. Users can inspect each outgoing report in a local log.
- No promotions or upsells.
- No vendor account, promotion, or hosted browser services beyond the requirements below.

These are constraints on our browser's own product behavior. They do not prescribe a website's behavior. Optional account features, if any, have not been requested.

## Feature priorities

### First usable version

- Sidebar.
- Spaces.
- Profiles.
- Tabs.
- Pins.
- Command bar.

Spaces and profiles are separate. Each Space has a default profile, and several Spaces may share one. Users can change a Space’s default profile. Tabs assigned to different profiles have separate Chromium storage and logins even when they appear in the same Space.

### Next

Add extension support after the first usable version.

### Later

The pin-menu request brings basic two-pane split views into the current scope. More advanced split layouts and the remaining features can follow as their scope is agreed.

### Proposed order for the next features

| Order | Work | Rationale |
|---|---|---|
| 1 | Verify and complete password saving and autofill | Check save, update, and fill in real web tabs and confirm profile isolation. This also establishes what credential migration can support. |
| 2 | Local migration and Aven backup restore | Make switching browsers and recovering an existing Aven workspace practical. |
| 3 | First-run onboarding | Use the same tested migration flow available from the browser menu. |
| 4 | Multiple regular windows | Add a full browser window with ⌘N. Mirror the tab list across windows, with window-specific selection and one live host per tab. |
| 5 | Deeper session restore | Preserve per-tab Back and Forward history across restart and reopen. Build window restoration on the regular-window model. |
| 6 | Reader Mode, then translation | Add a local reading view first. Treat translation as a separate feature with its own provider and privacy choices. |

Onboarding recordings are deferred. Regular windows mirror the same Spaces, tabs, pins, and profiles. Opening the same tab in another window transfers its live page. Session restore preserves regular-window placement and selection and the Back and Forward stack of eligible pages. Reader Mode displays article text locally. Translation is an explicit action within Reader Mode using Apple’s on-device Translation framework on macOS 15 or later.

A public release requires a signed, notarized distribution build and a tested way to deliver Chromium security updates to installed copies. The release feed is a dependency for automatic app updates. See [Chromium update verification](docs/CHROMIUM_UPDATES.md).

## Onboarding and migration

Keep onboarding and migration local and skippable. Guide new users through Spaces and profiles, Essentials and pins, the command bar, Splits, and Glance. Make default browser registration optional. Existing workspaces open normally after an upgrade. Onboarding is available again from Help, and migration is also available from the Aven menu.

Offer direct import from supported browsers and file import through portable export formats. Use macOS app registration to highlight installed browsers without opening their profiles. Import compatible bookmarks, history, passwords, and cookies with a separate explicit confirmation for each category. Require a destination profile for history and credentials. Preserve source files and summarize what was imported or skipped without showing credential values. Play a short, skippable first-run intro and respect Reduce Motion. See [migration and backup restore](docs/MIGRATION.md).

## Passwords and Autofill

Provide profile-specific Passwords and Autofill controls in Aven Settings with the credential boundaries in the site controls guide. Aven presents preference switches and an origin-labelled save or update confirmation. Chromium owns the login matching, form filling, encrypted storage, and saved-item management. See [password and autofill behavior](docs/SITE_FEATURES.md#passwords-and-autofill).

## Picture in Picture

Picture in Picture is in scope. Video supports player/manual entry and automatic entry on leaving its tab or application, a resizable floating window initially at the screen's bottom right, dismissal, and return to the live source tab and its Space with browser activation. Meetings retain participants, microphone/sound/hang-up controls and chat when available. Prefer standard web APIs and generic detection over per-provider integrations, including for services beyond Google Meet such as Kontur Talk. Closing meeting PiP must not end the call. See [Picture in Picture behavior](docs/UI_BEHAVIOR.md#playback-controls-and-picture-in-picture).

## Decisions still open

- Detailed behavior beyond the written Aven requirements and initial implemented workflows.
- Platform and hardware support beyond the macOS installation used for the initial investigation.
- The framework API, module organization, and Chromium integration details.

The initial feature-priority order was agreed. The next-feature order is proposed, with implementation dates open.

## Development session cleanup

Close obsolete reference windows and task-created preview/browser instances. Reuse the current Aven instance where practical, and clean up processes and windows created by automated tests. Preserve existing browser windows and browsing sessions.

## Interaction and visual design

Implement the written browsing workflows with Aven's own visual design and motion. Observable browser behavior and public documentation may inform behavioral research under AGENTS.md. Screenshots do not establish required layout, dimensions, colors, typography, icon shapes, or animation timing, and must not be used for screenshot-matching acceptance tests. Respect the system's reduced-motion preference.

The reference screenshots are optional inspiration. The required controls are a sidebar, navigation and address entry, Space selection, pins and folders, a regular-tab list, and Downloads. Profiles belong in Space/profile controls. Website content, personal tab titles, and website links visible in screenshots do not become Aven features or fixtures. Choose the arrangement and appearance independently.

Icon buttons must not display a down chevron unless explicitly specified. This includes the ellipsis menu and bottom plus menu.

Provide a shared, nonmodal toast for brief confirmations, including copying a URL, opening a tab in the background, and duplicating a tab. Keep the current browsing focus and allow the same presentation to be reused for other actions.

Keep header controls legible, aligned, accessible, and usable at supported window sizes. Preserve native macOS window actions and fullscreen behavior. Choose dimensions for Aven's layout and accessibility needs independently of reference screenshots.

The page surface extends to the window's top, right, and bottom edges, and to the left edge when the sidebar is hidden. Remove the outer page padding, separate rounded-page mask, border, and shadow. Use the native window's clipping for matching outer corners and fullscreen behavior.

Provide a native translucent browser background with a locally saved opacity preference and a Space-color treatment chosen for Aven. Existing workspaces use the translucent default. Respect macOS Reduce Transparency with a solid background. Web page surfaces retain their normal opacity. No reference screenshot determines the exact tint, blur, or color composition.

⌘S toggles the pinned sidebar. When collapsed, hovering near its window edge temporarily slides the sidebar over the page without resizing the page. It stays usable while the pointer, an open menu/popover, or inline editing is inside it, then dismisses after leaving. Support left and right placement through the View menu and remember the side and collapsed state. Match the reveal direction, resize handle, folder popovers, and sidebar controls to that side. Respect reduced-motion settings.

The traffic-light window buttons and sidebar toggle belong inside the sidebar header. Hide them when the browsing sidebar is collapsed; edge-hover reveal brings them back with the panel. Do not leave a floating sidebar toggle or traffic lights over the page. Window controls follow a right-positioned sidebar as well. Keep real native window actions and the library rail's window controls.

The provided icon assets are in `assets/aven-icon/fold`. Use the approved ivory Fold master as the default app icon; preserve the supplied color variants. Ship this icon in the browser, interface preview, and both macOS notification-helper bundles, so notifications also use Aven branding.

The Space menu supports change icon, rename, theme color, a checked Set Profile submenu with profile creation, new folder, export into another space’s folder, manage spaces, and delete. Sharing is excluded. GitHub Live Folders are deferred. Assigning a profile must reopen that space’s pages in the chosen Chromium profile while retaining its tabs, pins, and folders; other spaces and stored profile data stay intact. Respect page unload cancellation, including during deletion, and preserve at least one space.

Pins have three placements: a favicon-only Essentials grid above the space heading, a pin list with folders below it, and the regular tab list. Essentials belong to each space separately. Drag tabs between these placements and into folders. Folders have emoji icons, expand/collapse on click, and show their contents in a hover popover. Pins and folders can be renamed. Pin names, icons, saved URLs, and placement persist independently of page navigation.

Rename tabs and folders inline, replacing the title with a plain input using the same font and layout. Return or leaving the field saves; Escape cancels. Dropping a tab on a pin-list tab prompts for a folder name, then groups both tabs; cancelling leaves them unchanged. Complete drops without briefly drawing both the drag image and the moved row.

Regular tabs show the destination page’s title after following a link or navigating with ⌘L. A custom name on a regular tab applies to its page. Opening and leaving the rename field without edits does not freeze the current title. Source: 11 November 2026 Aven title bug report and existing inline rename requirements. Implementation: `platforms/macos/Sources/AvenKit/Workspace.swift` and `platforms/macos/Sources/AvenKit/AvenStore.swift`.

Keep the command bar input and results area steady while typing and as history and search suggestions arrive. The results area scrolls and fits the browser window. Source: 11 November 2026 Aven command bar flicker report. Implementation: `platforms/macos/Sources/AvenUI/CommandBar.swift` and `platforms/macos/Sources/AvenUI/CommandBarInput.swift`.

Fit the command bar to the displayed results up to a window-relative height cap. Keep the input anchored while the list grows or shrinks and scroll long lists. Exclude the active tab from switch targets before ranking. Reduce avoidable wait before search suggestions appear. The 12 November 2026 follow-up and Aven screenshot `codex-clipboard-1b513801-06ae-4509-8535-6e89a5362462.png` identify the unused space. See [current command bar behavior](docs/UI_BEHAVIOR.md#command-bar).

The command bar enters with a short fade and a slight downward movement. It fades out faster on dismissal. Reduce Motion uses fades in both directions. Typing and dismissal work immediately. Source: 11 November 2026 Aven command bar animation request. Implementation: `platforms/macos/Sources/AvenUI/AvenView.swift` and `platforms/macos/Sources/AvenUI/CommandBar.swift`.

The folder hover popover supports search and shows tab titles, favicons, and real visit recency when available. Its appearance is an Aven design decision. Search filters the folder's tabs and Return opens the first match. Older tabs without a recorded visit show their host instead of an invented age.

Selected tabs retain a steady selection background without an added hover highlight. Regular tabs highlight as a whole row, with no separate favicon or title hover backgrounds. An unselected pin away from its saved URL has rounded hover backgrounds on its return and title controls. When selected, its return control remains hoverable with square right corners; the right side has no added hover background except Close.

When the selected tab row is outside the sidebar’s scroll viewport, show an arrow at the edge in its direction. Clicking scrolls the row flush to that edge. A focused split pane uses its shared row. Source: 11 November 2026 Aven sidebar navigation request. Implementation: `platforms/macos/Sources/AvenUI/TabSidebar.swift`, `platforms/macos/Sources/AvenUI/TabRowMotion.swift`, and `platforms/macos/Sources/AvenUI/SidebarTabReveal.swift`.

On a pinned row, X unloads the page and preserves the pin. An unloaded pin shows a minus in the same control. Clicking it closes the pin and sends the page to Archived Tabs, where it can be restored as a regular tab. This behavior follows the 9 November 2026 Aven product request and uses Aven's existing page lifecycle and archive.

Right-clicking a bottom space icon opens that space's editing menu. Manage Spaces opens an in-window, horizontally scrolling set of space columns with themes, profile labels, Essentials, folders, pins, and regular tabs. Columns support the usual tab actions and cross-space drops without changing the active browsing space. Opening a tab returns to browsing. Space creation, editing, profile assignment, ordering, and deletion remain available there. Sharing and Live Folders remain excluded/deferred as agreed.

The pinned-tab context menu implements Copy Link, native macOS Share, Change Icon, Rename, Mute/Unmute, Edit Pinned Page (replace saved URL with current or edit it), Open in Split View, Duplicate, Move to another/new Space, and Remove Pin. Removing a pin keeps it as a regular tab. Moves to another profile must respect unload cancellation and create a page in the destination profile. Splits show up to four live Chromium pages and track the focused tile for navigation controls. This menu shares individual links through macOS. Space sharing is outside scope.

## Split view

Show two tiles side by side or stacked, three tiles in columns or with one spanning a row or column, and four tiles in a grid. Add Split opens the command bar with a vacant tile and accepts an existing tab in the current Space, a URL, or a search. Dropping on the middle band of another tab row joins the tabs, including when the target is pinned or already has room for another pane. Hold Option on a root pinned row to group tabs in a folder.

The preview names the drop position and displays the dragged page at the placeholder’s size. Each tile has a compact top-center grip, an unsplit action that keeps its tab, and a close action that follows normal tab closing rules. Drag the grip into the sidebar to unsplit. The drag preview becomes a tab over the sidebar. Click the grip to choose a layout for the current tile count.

When a dragged tab reaches another sidebar row’s split target, the target animates into a dashed preview of the combined item. A split appears as one row in Tabs and keeps its members together when switching to another tab. Each member has a favicon and title within the shared row. Clicking a member opens the split and focuses that tile. Unsplitting restores each tab to its original sidebar placement.

An inactive split row uses the normal sidebar background with subtle dividers between panes. Hovering it highlights the whole row and shows one trailing close button for the group. A focused split row shows per-pane close buttons on hover. `SplitSidebarStrip` renders the two states and routes group closing through `AvenStore.closeSplitGroup`. The reference screenshots serve as visual inspiration.

Use the regular tab's fade for split close buttons. The button keeps its position and reserved space as it appears or disappears.

The sidebar drop preview divides the target row into equal horizontal slots for the resulting pane count. Two panes are side by side and three are in columns. Four panes use a 2×2 grid, with slots ordered top-left, top-right, bottom-left, bottom-right. The preview highlights the new pane’s slot and keeps the existing panes in order. Releasing commits that same preview. Dragging an existing split row continues to reorder the group in the sidebar. `TabDropTarget` computes the shared preview and drop order.

This behavior follows the 9 November 2026 Aven product request. The implementation uses Aven's existing command bar and tab drag, and AppKit mouse events for the grip above Chromium. See `SplitLayout`, `AvenStore`, `SplitBoard`, `SplitGeometry`, and `TabDragSession`. [AppKit mouse events](https://developer.apple.com/documentation/appkit/nsresponder)

Use an invisible 3×3 grid across the web area for dragging panes and dropping a tab into a split. For two panes, the entire top and bottom rows stack the pair and place the dragged pane in that row. The middle-left and middle-right sectors arrange panes side by side. The center retains an existing pair’s orientation.

For three panes, top-center and bottom-center make the dragged pane span that row. Middle-left and middle-right make it span that column. Center restores three columns with the dragged pane in the middle, and corners make three columns with the dragged pane on that side. The other panes retain their order when the layout changes. Dropping within the same layout swaps panes, and four panes use their existing 2×2 grid. `SplitGeometry` computes the preview from the pointer’s sector, and releasing commits that arrangement to the existing group.

Include four directional commands, clockwise rotation, and Unsplit Pane to Aven's shortcut recorder. A directional command moves the focused pane to the corresponding middle edge sector. In a four-pane grid it stays in the same row or column along the other axis. Rotation keeps the layout and cycles the live pages through its slots. A pair swaps, and three columns cycle left to right. In asymmetric layouts and the four-pane grid, pages advance clockwise around the layout and resize to fit their new slots. The focused page, split group, and sidebar position are retained. Unsplit keeps the tab. Close Tab (⌘W by default) closes the focused pane through the normal tab closing rules. The existing Unsplit binding is retained. New commands start unassigned. `SplitLayout` shares the sector mapping with the drag preview, and `AvenStore` applies the actions through the existing shortcut catalog and native menu.

Distinguish the focused pane with a high-contrast border at the edge of the page. A pane's grip, Unsplit, and Close controls appear only while the pointer is over that pane. The hidden controls leave the page clickable. The implementation is in `SplitBoard` and uses native window pointer events to track hover over Chromium.

## Private browsing

File → New Private Window and its customizable default ⌘⇧N open the shared browser layout with an opaque, darker background. Private pages use their ordinary Chromium rendering without Aven's website transparency styles. The sidebar opens on the configured side and shows a Private Browsing heading with an eye-slash icon above the tabs. Spaces, pins, folders, and Essentials are unavailable in private windows. The shortcut brings the current private window forward if it is already open. The layout and indicator use Aven's existing `AvenWindowController` and `AvenView`.

A private window uses the selected profile’s Chromium off-the-record context. Its tabs, archive, and downloads list live in memory. The command bar offers local navigation and search without history or network suggestions while typing. New tabs opened from private pages stay in the same private session. Closing the window closes its pages and releases its context. Downloaded files remain where the user saved them. Remote debugging and the private session are mutually exclusive. The implementation uses `AvenWindowController`, `AvenStore`, and Chromium’s profile APIs through the Aven bridge. [Pinned Chromium profile API](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/profiles/profile.h) · [Chrome’s Incognito behavior](https://support.google.com/chrome/answer/95464)

## Command-bar navigation

Accept plain searches, web addresses, Chromium internal pages such as `chrome://settings`, local file URLs, and source-view URLs. Resolve custom protocols such as `spotify://` through macOS's registered application handlers; do not maintain a fixed list of installed apps. Open those links in their registered app without adding or changing an Aven tab. The command-bar action must reflect whether submission searches, browses, or opens an app. Unregistered explicit protocols must show an unavailable action, while search operators such as `site:example.com` remain searches. Do not execute pasted `javascript:`, `data:`, or `vbscript:` input.

## Downloads and library

The Downloads button shows aggregate progress across active Chromium downloads. Hovering reveals recent entries with the latest nearest the icon, animated over a black-to-transparent gradient from the sidebar's bottom edge. Clicking replaces the browsing sidebar with the animated library and full download list. Use lazy, paged scrolling without a fixed history limit.

Search must respond as the user types, backed by a local indexed database. Support profile, transfer-status, and file-type filters. Keep the list synchronized with filesystem renames, moves, and removals; do not attach a different replacement file to an old download merely because its path matches. Chromium remains responsible for transfers, destination selection, download safety, quarantine, and pause/resume/cancel. Completed files can open or be revealed in Finder; removing a history entry keeps the completed file.

A click on a download link sends a file image along a curved path from that link to the Downloads icon. History restoration must not trigger this animation. Respect Reduced Motion.

The library rail retains Media, Downloads, Spaces, and Archived Tabs, with a return-to-browser control. Easels and Boosts are excluded. Media displays indexed downloaded images, video, and audio; Archived Tabs restores closed regular tabs in their original profile. Resetting a pin preserves the pin and does not create an archive entry.

## Protected content

Allow protected-content playback by default using Chromium's encrypted-media setting. Preserve explicit user and managed-policy choices. Retain H.264/AAC support, Aven branding and Chromium's media security checks. Omit Widevine from all desktop builds until licensed provisioning is configured.

Aven's Widevine product agreement remains pending. The owner withdrew the local development opt-in on 11 December 2026 and requested removal of the Arc-sourced component. Do not acquire a CDM from another browser or enable the former development switch. Reintroducing Widevine requires the owner's licensed provisioning. See [protected-content behavior and limits](docs/SITE_FEATURES.md#media-and-protected-content).

## Chromium updates

The fork must remain maintainable as Chromium releases and security patches arrive. Chromium updates must have a repeatable sync and verification process, rather than relying on a one-time engine build.

- Pin the upstream source revision and build-tool revision.
- Keep our Chromium changes small and separate from the upstream source.
- Put Chromium-specific implementation details behind our own framework boundary.
- Build candidate revisions separately from the accepted browser build.
- Verify patch application, native integration, framework compatibility, and actual browser behavior before accepting an update.
- Bind verification results to the source inputs and built artifacts that were tested. Missing, failed, or stale results must block acceptance.
- Sign local builds with the configured Apple Development certificate and preserve the browser's signing identity across rebuilds, including checks for unexpected identity changes.
- Retain the previous verified build for rollback.

Passing this verification reduces update risk; it cannot guarantee that every website or browser interaction is regression-free. Expand the regression checks with each implemented feature.

Daily UI development should run only the mandatory baseline-integrity/compatibility checks, Swift build and small framework tests, and signing/identity checks. Reuse the accepted Chromium engine. Renderer fixtures, update-tool tests, and repeated saved-copy testing are optional for UI iteration; keep the complete verification gates mandatory for Chromium updates. Changes to the engine, bridge, native build inputs, toolchain, or signing certificate require a newly verified baseline.

## Keyboard shortcuts

Use the documented Aven macOS shortcuts for implemented browsing actions, including tab/space navigation, the held recent-tab switcher, command bar, pins, sidebar, library, page navigation, Find, zoom, print/save, splits, and Developer Tools. Preserve native editing shortcuts. Unsupported features must not receive no-op bindings.

Keep stable command IDs and locally persisted, validated overrides so the native Settings window can customize, disable, and reset shortcuts. Reject conflicts without changing the existing assignments; update menus and displayed shortcut hints immediately. The native Settings editor is implemented. See [implemented defaults and scope](docs/SHORTCUTS.md).

## Behavioral research and provenance

- [Sources and release checks](docs/PROVENANCE.md)
- [Independent implementation policy](AGENTS.md)


## Refinement feedback, 7 November

Expose the native window's corner radius to Barbar through WindowServer metadata; preserve native clipping and the translucent appearance. Design the Page Actions controls and folder icons for Aven; the optional screenshots do not define acceptance criteria.

The address bar has separate Copy URL and Page Actions icons. Page Actions includes working page commands, real connection information and site settings. On macOS, the sidebar toolbar provides extension management for the current profile and independent pins for each Space. Add a subtle loading line centered over the content at the window's top, driven by actual Chromium progress.

Downloads, Media, Spaces management, and Archived Tabs belong in the sidebar. Hide web content during library mode while retaining its page state. Downloads and Media show the selected file in the content area using an embedded preview; Spaces shows only the manager across the available window. The bottom arrow animates back to the tabs list at its normal width and reveals the same web page. Support either sidebar edge.

Folders use a folder outline containing the user-picked icon, with an animated open/closed state. Sidebar hover backgrounds fade, with tab rows following the selection and grouping rules above. The tab divider has a right-aligned Clear action. Hover-revealed sidebars must tolerate the pointer crossing slightly outside the browser edge; moving away into the page or farther outside dismisses them after the usual delay.


Library file selection previews completed, unblocked local files inside Aven. Use native document/image/audio/video previews, without automatically starting playback. Selecting a download does not open another application; Open remains an explicit context action. Preview selection follows indexed file renames and clears when a file is removed, filters change, or the library section changes. Do not preview blocked or incomplete downloads.

## Settings, Traffic Control, and Glance

- Native settings provides navigation between related groups of controls, with an independently chosen layout. General, Profiles, Links, Shortcuts, Icon, and Advanced are present; no account or Max tab.
- Every exposed setting affects browser behavior and persists locally. Detailed profile and Advanced/More Settings actions open Chromium’s internal pages in the chosen profile.
- Automatic application updates are omitted until a release feed exists.
- The small browsing window is named **Glance**. It supports a customizable local/global shortcut, external links, modifier-click links, profile-aware page transfer to a Space, independent close confirmation, session restore, and timed archiving.
- Glance’s compact header provides native window controls, profile identity, site/security information, and an Open in Space action with a destination menu and ⌘O. Arrange these controls independently of the optional screenshot. Clicking the address or pressing ⌘L edits the full URL; Escape returns to the site display.
- Traffic Control routes incoming links to specified Spaces using ordered enabled rules, with a test URL and configurable fallback. Rules take priority over the external-link Glance preference.
- Website Profiles assigns an exact HTTP or HTTPS host to a profile. Use the tab context menu to assign its current host, and Settings → Links → Website Profiles to add, change, or remove rules. Traffic Control still chooses the Space for incoming links. The website rule chooses the profile within it.
- An open bound tab keeps its browsing context for destinations without a rule, including sign-in redirects. Removing a rule changes future openings. A navigation to a host assigned to a different profile starts in a fresh Chromium page with the destination URL. Cross-profile form submissions are blocked and can be retried from the assigned profile. Private browsing keeps its own off-the-record context.
- Quick View previews links above the source page: Shift-click opens it from regular tabs; in pinned tabs, links that would open another tab or window open Quick View, including same-site links. Ordinary same-tab links retain normal navigation. Explicit context-menu commands keep their requested destination.
- Quick View also shows a small, titled, scaled page preview by the link after a brief Shift-hover. Settings → Links → Quick View can change the modifier or turn hover previews off. The modifier triggers the preview. Once it appears, the preview stays open after the modifier is released and closes when the pointer leaves the link. The exact destination host’s Website Profile rule takes precedence, including on redirects. Otherwise the preview uses the source tab’s browsing profile, which defaults to its Space profile. Private previews use the private window’s off-the-record context. Hover previews do not add tabs or history entries.
- Shift-clicking the hovered link expands the live preview into full Quick View in the same profile. This works after releasing a custom hover modifier or while continuing to hold it. Both sizes of Quick View have an opaque background and display the site's own styles. Aven's transparency, cleanup, and custom CSS apply again if the page is opened as a regular tab.
- Quick View expansion and styling provenance, 2026-11-11. Implementation uses Aven's existing Quick View and Chromium page styling paths in `platforms/macos/Sources/AvenUI/Glance.swift`, `platforms/macos/Sources/AvenUI/LinkHoverPreview.swift`, and `platforms/macos/chromium/embedder/aven_engine.mm`.
- The small preview's live page fills the area below the title at a reduced scale. The implementation sizes the native view to the card in `platforms/macos/Sources/AvenUI/LinkHoverPreview.swift` and uses Chromium 158.0.8127.18's frame-specific temporary zoom in `platforms/macos/chromium/embedder/aven_engine.mm`. Expansion restores the site's usual zoom.
- Hover preview provenance, 2026-11-11. Behavior follows the written Quick View requirements. Implementation uses Aven’s Website Profiles and the Chromium 158.0.8127.18 target URL callback from `content/public/browser/web_contents_delegate.h` with mouse-only updates in `third_party/blink/renderer/core/exported/web_view_impl.cc`. See `platforms/macos/Sources/AvenUI/LinkHoverPreview.swift` and `platforms/macos/chromium/embedder/aven_engine.mm`. Verification uses local fixtures in `tools/smoke.py`.
- Web content uses rounded corners matching the native window and keeps that rounding while scaled down behind Quick View. The fade applies to the entire native page, reaching 0.6 opacity. Space exposed around the scaled page shows the window background without a rectangular backing.
- The centered Quick View page occupies 75% of the web content width and 95% of its height. An external vertical control block beside its top-right corner contains Close, Maximize, and a disabled Open in Split placeholder, in that order.
- The tab row hosting an active Quick View shows the preview favicon button next to Close, including when the row is not hovered.
- The Quick View background follows the system light/dark appearance. Its live web content is revealed only after the opening animation finishes, so the page does not visibly lag behind the panel.
- Close and Escape dismiss Quick View. A page that consumes the first Escape stays open and the Close control highlights; a second non-repeated Escape dismisses it. Unload cancellation preserves the preview.
- Opening scales and fades the source content to 0.6 opacity while the preview scales from the clicked link location into the center. Closing reverses the transition. Maximize expands the preview to the full web content area and adopts its live page as a new tab without reloading. Reduce Motion removes spatial motion.
- Profiles own actual Chromium search/suggestion/download preferences, an auto-archive interval, and a new-document destination. Removing referenced profiles is blocked.

The 11 November 2026 Website Profiles brief specifies host assignments independent of Spaces, with isolated site data. Aven’s implementation uses the pinned Chromium profile and navigation throttle APIs in `platforms/macos/chromium/embedder/aven_engine.mm` and the workspace rules in `platforms/macos/Sources/AvenKit/WebsiteProfile.swift`. The renderer fixture checks storage isolation and the first HTTP request after a cross-profile redirect using `tools/smoke.py --website-profiles-only`.
- Shortcut customization includes Space selection, Glance, and New Document, with conflict detection and individual/all resets.
- App appearance settings include sidebar side, background opacity, full URL display, and persistent Dock icon choice from Aven’s supplied artwork.

## Native menus

Web content must provide Chromium’s context-sensitive right-click menus in the main window and Glance, preserving browser policy, editing, and navigation behavior. Explicit menu commands such as Open Link in New Tab take priority over automatic Quick View routing. Aven’s macOS app menus organize working local browser, Space/profile/tab/archive, extension-management, window, and help actions using Aven's own product structure and native conventions. Exclude vendor cloud/account/AI features and automatic Writing Tools insertion in web menus.

## Developer Mode

A selected HTTP or HTTPS tab on `localhost`, a `.localhost` subdomain, or an IPv4 or IPv6 loopback address shows a toolbar above its web content. Control-D toggles the toolbar for the current tab and takes priority over automatic activation for the rest of that tab's session in the window. The binding is editable in Settings → Shortcuts. The sidebar stays available.

The focused tab shows a subtle diagonal pattern in its sidebar background while Developer Mode is active. The pattern follows the focused tile in Essentials or the focused pane in a split. Assistive technology reports “Developer Mode” on the same item. The sidebar reference provided by the user on 2026-11-11 informed this behavior. Aven draws the pattern in SwiftUI in `SidebarStyle.swift` and applies it in `TabSidebar.swift`.

The toolbar shows the current address and actions for copying the URL, capturing the visible web pane, capturing a region, opening Console, opening Network, inspecting an element, opening Performance, and opening Sources. Region selection accepts a dragged rectangle or a clicked element under the pointer. Escape cancels selection. Capture previews support Copy, Save, Retake, and Add to Library. Visible-area captures can use a color backdrop or the current display's desktop wallpaper when available as an image. Library saves appear in Media under the tab's effective profile and are unavailable in private browsing.

Capture refinement, 2026-11-12. The backdrop slider shows a high-contrast thumb as soon as the preview opens. The region mask and outline move together between hovered elements, with Reduce Motion taking effect. The result menu anchors to the captured area in the web pane. The wallpaper control loads still images and local video frames. When the selected image file is unavailable, Aven can use a single matching cached render at the display resolution. The macOS 26.5 cache layout was observed locally after AppKit returned a missing image path. This fallback relies on cache availability and format. Implementation uses `DeveloperToolbar.swift`, `SplitBoard.swift`, and `ScreenshotWallpaper.swift`.
[AppKit wallpaper API](https://developer.apple.com/documentation/appkit/nsworkspace/desktopimageurl(for:))
[AVFoundation video frame generation](https://developer.apple.com/documentation/avfoundation/creating-images-from-a-video-asset)
[Image I/O thumbnail decoding](https://developer.apple.com/documentation/imageio/cgimagesourcecreatethumbnailatindex(_:_:_:))

## In-window popovers

Aven uses the Space editor's rounded surface for Page Actions, permission prompts, extension panels, screenshots, folder previews, and link previews. Anchored panels follow the triggering control or capture region, flip sides when needed, and stay within the window. Escape and outside clicks dismiss an open panel. A click that dismisses a panel opened by a click is consumed. Folder previews keep their hover dismissal, searchable tab list, and visit dates, and can be entered directly from the folder row.

Behavioral sources, 2026-11-12. The user's popover overhaul and folder-preview requests and the supplied folder screenshot, used as optional visual reference. Implementation uses Aven's existing Space editor surface, SwiftUI anchor preferences and layout, and AppKit event routing in `AvenPopover.swift`, with feature-specific content supplied at each anchor.

The user's follow-ups on 2026-11-12 call for animating popover appearance and dismissal. The shared surface in `platforms/macos/Sources/AvenUI/AvenPopover.swift` fades in and rises on opening, then fades and drops slightly on dismissal. With Reduce Motion enabled, both transitions only fade. Closing surfaces release input immediately. [SwiftUI Transition](https://developer.apple.com/documentation/swiftui/transition)

Behavioral source, 2026-11-11. Explicit Aven requirements and the three user-provided toolbar and capture screenshots, used for visual inspiration.

Implementation sources, 2026-11-11. Aven's existing controls and Media index, the pinned Chromium 158.0.8127.18 render-widget and DevTools interfaces, and AppKit's desktop wallpaper API. The implementation is in `platforms/macos/Sources/AvenUI/DeveloperToolbar.swift`, `platforms/macos/Sources/AvenKit/AvenStore.swift`, `platforms/macos/Sources/AvenKit/Downloads.swift`, and `platforms/macos/chromium/embedder/aven_engine.mm`.
[Chromium viewport capture](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/content/public/browser/render_widget_host_view.h)
[Chromium DevTools](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/devtools/devtools_window.h)
[AppKit wallpaper API](https://developer.apple.com/documentation/appkit/nsworkspace/desktopimageurl(for:))
