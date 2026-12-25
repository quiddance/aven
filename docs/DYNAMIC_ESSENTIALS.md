# Dynamic Essentials

Behavior and implementation provenance, 26 November 2026.

The source requirement is the Aven user’s request in this chat: supported Essentials show useful signed-in information on hover, work without developer-token setup, provide overall and individual settings, and reuse the same popover as Space editing and site settings. The user described meeting, agenda, unread-mail and recent-document previews and approved Microsoft 365, GitHub/GitLab, Linear/Jira, Notion/Figma and music integrations. The description of Arc is behavioral inspiration supplied by the user. No Arc implementation, binary analysis, extracted assets or internal resources were used.

Live-folder connections remain profile-owned and can be projected into Spaces using that profile. Dynamic Essentials follow the user's corrected requirement of 8 December 2026: a Space owns its preview defaults, each Essential owns its customization, and previews use the profile currently attached to that Space. Two Spaces sharing a profile can have different options. Existing profile-based defaults and source settings are copied once into their owning Spaces and Essentials; changing a Space's profile afterward retains its settings and replaces the account used for previews. New Spaces start with independent defaults. Legacy profile fields remain decode-compatible but no longer drive previews. Protected Space preferences stay inside their encrypted payload; locked placeholders omit them. Exports strip account/workspace preview-source configuration.
## Current Mac implementation

The portable `EssentialService` catalog recognizes Google Meet, Calendar, Gmail, Fastmail, Docs, Sheets, Slides and Drive; Outlook Mail/Calendar (cloud or self-hosted Outlook Web Access), Teams, Microsoft 365 and Kontur Talk; GitHub, GitLab, Linear, Jira, Notion, Figma, Spotify and YouTube Music. Detection requires an HTTPS site with no embedded credentials or custom port. An individual Essential can select an explicit service and an account/workspace page, including an enterprise GitLab or Jira origin. Site-specific item URL rules reject unrelated links, credentials, non-HTTPS schemes and lookalike hosts.

The Mac coordinator reads the owning Space’s current profile and the Essential’s saved address. A website-specific tab profile does not override the preview account. Automatic refresh preloads a bounded, muted, hidden list page using the existing link-preview mode; first hover loads it on demand when automatic refresh is off. Cached contents remain visible while due updates run, and matching profile/source requests share the same pending read. It never visits the meeting join URL or a specific mail message to populate the panel. Existing link-preview protections suppress dialogs, popups, downloads, permission requests and browser-history recording. The read-only isolated-world adapter observes rendered links and public DOM rows; it does not request undocumented APIs, read cookies, inspect page scripts/internal application objects, submit forms or dispatch page actions. Music reads only the existing player page and uses Aven’s existing media commands. Live-folder caches are not reused: matching a service and host cannot prove that a token-based folder connection and a website session belong to the same account. Work previews therefore use the Space profile’s website session without requesting another token.

Google account selection is retained through `/u/…/` and `authuser`, including when opening an item. Page results must match the source origin and Google account route. Other providers retain their supplied account/workspace URL and profile. This is session-based page integration, not a new OAuth grant. It cannot guarantee a provider’s stable account identity across sign-out/sign-in changes to that provider’s own session slots. Results stay in memory, are not written into workspace/export data and are discarded when their Essential, source, profile, availability or protection changes. Locked/private-window contexts cannot request or present a preview. Pending results must still match their request/source/profile before publication.

The source-page adapter is deliberately limited to rendered DOM data. Services with virtualized lists, changed markup, non-link records, localization-dependent unread labels or an unavailable signed-in list can produce fewer items or an explanatory empty state. The current Outlook default includes only rows that expose an unread marker; it never labels arbitrary mail as unread. The catalog and authored fixtures cover all listed services’ URL families, but this does not establish successful signed-in extraction from every live service/version. No live authenticated provider matrix has been completed. Calendar times are filtered only when the DOM supplies an explicit end time; the provider’s visible list order is otherwise preserved. No fabricated event times, unread totals, recent records or connection-success state are shown.

## Interaction and configuration

Hover opens after 320 ms. A 220 ms exit delay lets the pointer cross into the panel. The panel uses `avenPopover`, its existing surface, layout, transition, outside-click/Escape and reduced-motion paths. A hover presentation does not take modal focus or consume the underlying outside click. Explicit Show Preview and the named accessibility action keep the panel open until dismissed. Dragging, renaming, changing availability, locking the Space or removing the tile dismisses it. Hover never changes selection, marks messages read or triggers media playback. Tile activation still performs the regular tab action. Item activation first tries the matching live page in the originating Space and profile. If the page cannot handle the item, the ordinary link path reuses an exact matching tab or opens a new tab. Existing navigation guards remain authoritative.

Settings → Dynamic Essentials offers [optional shortcut sharing](UI_BEHAVIOR.md#shared-essentials). Sharing defaults off. When enabled, each Space uses its own profile to open a shortcut. The preview picker independently selects a Space and controls its previews, enabled services, optional cached-item badges, and background refresh at 1/5/15/30-minute intervals (5 by default). A shared 30-second coordinator tick admits at most two background reads at once; completion admits the remaining due sources. Disabling automatic refresh retains cached data and leaves first-hover loading and explicit Refresh available. Music is only read from an existing player. Startup, hover dismissal and tab/Space selection do not clear a still-valid cache. The tile context menu and panel button open Customize Preview in the shared popover. Source settings cover enablement, service detection/override, supported filters, 3–10 items (5 by default), and an optional account/workspace address. These settings belong to that Essential in its Space. Matching source/profile reads and cached data may be shared, but settings remain independent. The picker starts at the current Space and falls back to the first remaining Space if its selection is removed. Locked Spaces show an unlock explanation and disable editing. A music preview is unavailable when its existing player uses a different profile from the Space; no replacement player is opened. Ordinary tab navigation and website profile rules remain unchanged. No secret is requested. Badges count available cached items, not a server-wide unread total. A manual Refresh can retry a failed or stale result. A failed update preserves the timestamp of the last successful read and explicitly labels retained items as the saved preview; a separate attempt timestamp throttles retries. Signed-out and account-mismatch failures discard retained data. Signed-out, unavailable and account-mismatch states offer the normal service page and never display mismatched items.

## Sources and verification basis

Research sources, read 26 November 2026:

- [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app): existing website sign-in does not supply a new API authorization grant. This informed the session-first choice; no OAuth client or token extraction was implemented.
- [Gmail search operators](https://support.google.com/mail/answer/7190): unread inbox and starred are user-facing views. The adapter loads a list, not an individual message.
- [DOM selectors](https://developer.mozilla.org/en-US/docs/Web/API/Document/querySelectorAll) and [Media Session metadata](https://developer.mozilla.org/en-US/docs/Web/API/MediaSession/metadata): public read-only browser capabilities. No third-party JavaScript source was retrieved or retained.
- Official Chromium `content/public/browser/render_frame_host.h` from pinned source commit `6449d9f9a6a906edff724b7b220199b3fde4615c`: isolated-world evaluation and document-lifetime guard, following Aven’s existing reader extraction.
- Aven’s own `AvenPopover.swift`, `TabSidebar.swift`, `LiveFolders.swift`, `MediaTabs.swift`, `ProtectedBrowsing.swift` and the existing link-preview engine behavior.

Implementation: `core/Sources/AvenCore/DynamicEssentials.swift`, Mac `AvenKit/DynamicEssentials.swift`, the shared `AvenKit/SmartPageReader.swift`, `AvenUI/DynamicEssentialPreview.swift`, `AvenUI/DynamicEssentialSettings.swift`, and `aven_essential_preview_script.inc` with its bounded native bridge entry point. The reader is also used by [website-session live folders](LIVE_FOLDERS.md); it retains the same profile, cancellation, bounded hydration and preview-mode guards. Settings are portable data; Windows/Linux/mobile presentation and provider-session extraction are not implemented by this Mac change.

`DynamicEssentialTests` covers all service URL families, unsafe targets, account isolation, safe list requests, bounds, filters and migration. `DynamicEssentialsTests` covers bounded background preloading, shared in-flight reads, interval expiry, cached contents during updates, retry throttling, profile scoping, cache/export separation, unavailable sources and late-result cancellation. `EssentialDOMTests` executes the actual authored adapter against isolated synthetic HTML using a nonpersistent WebKit store, including hidden/input data, row navigation, limits and media metadata; it is a fixture test, not evidence about live provider markup. `DynamicEssentialViewsTests` renders populated/light/dark/signed-out panels and settings; `AvenPopoverTests` covers the common presentation. Lightweight build/test/render records live in `.local/dynamic-essentials/`.

`SmartFeatureProfilesTests` and the shared-profile `LiveFoldersTests` cover connection reuse across Spaces, exactly scoped credential reads, foreign-profile rejection before a credential write, profile-switch detachment, legacy connection identity, export stripping and bypassing website profile overrides for managed live items. Space preview tests cover independent settings, matching profile/source cache reuse, attached-profile selection despite a tab override, migration and rejection of cached or late results after profile changes. Sign-out/account-mismatch failures clear every matching profile/source preview, cancel pending peer reads, and cannot be undone by copying another Space’s old cache; other profiles remain unaffected. Preview item navigation keeps the originating profile through redirects and reloads; a later explicit address navigation restores ordinary website-profile routing. Editors retain their original profile identity and dismiss after reassignment, so an old draft cannot save customization after its Space switches accounts. Live-folder view identities are globally unique even when their connection is shared. Core/coordinator/editor regressions cover these boundaries.

## Outlook Web Access and Kontur Talk, 27 November 2026

Aven's user requested Outlook mail/calendar and Kontur Talk meeting/schedule previews, using the same signed-in profile and existing Essential popovers/settings. Cloud Outlook remains supported. HTTPS URLs under /owa on an organization host now detect mail or calendar from their public navigation fragment. Hidden readers open the inbox or WorkWeek list, never a message or event as a collection side effect. The normalized per-profile source key distinguishes OWA mail and calendar modules. Public DOM row identifiers become same-origin OWA item links; unread/flag filters and explicit event times retain the existing preview rules. Sign-in/SSO redirects use the existing sign-in-needed state and never fall back to another profile. An Essential whose saved address points at calendar is detected as calendar regardless of its saved title; Customize Preview can explicitly choose the source/service.

Talk detects ktalk.ru and tenant subdomains, including workspace addresses. It reads the connected today's calendar section at the same tenant root. Recent/favorite call history is excluded, and an empty calendar remains empty. Only safe single-room links from that calendar section qualify; reserved routes, other tenants and explicitly ended events are refused. Previewing never starts a call or opens a room; choosing a row is the explicit Join action. The existing preview limits, refresh, per-Essential overrides, cache, sign-in/error/empty states, keyboard access and shared popover/reduced-motion behavior apply. Talk has no new shortcut or permission prompt. Its current public DOM adapter depends on the exposed calendar section and links; unsupported website markup produces no inferred meeting data.

Research sources: official [Microsoft event webLink documentation](https://learn.microsoft.com/en-us/graph/api/resources/event?view=graph-rest-1.0) describes legacy OWA and modern calendar item links; [Outlook Web App calendar](https://support.microsoft.com/en-au/outlook/calendar-in-outlook-web-app) describes WorkWeek/agenda and separate event/Join actions. Kontur's [calendar connection](https://support.kontur.ru/talk/45160-podklyuchenie_kalendarya), [meeting creation](https://support.kontur.ru/talk/41097-sozdanie_videovstrechi) and [workspace/room FAQ](https://support.kontur.ru/talk/52429-chastye_voprosy) describe connected schedules and room URLs. Read 27 November 2026. Ordinary CUA observation of the user's current hh.ktalk.ru root confirmed separate Meetings (today) and recent/favorites sections, with no scheduled events exposed at the time. The user's OWA page redirected to normal organization sign-in; no credentials were accessed or entered. No service implementation, script objects, private API or proprietary extracts were used.

Implementation: EssentialService/EssentialSource routing and same-origin item validation in core DynamicEssentials.swift; read-only native aven_essential_preview_script.inc; existing Mac DynamicEssentials and DynamicEssentialPreview. DynamicEssentialTests verifies routing, source keys and tenant/module rejection. EssentialDOMTests exercises synthetic cloud/legacy Outlook rows, unread filtering, future/ended calendar events, Talk history exclusion and empty schedules. Fixtures do not establish live signed-in mailbox extraction or a nonempty Talk calendar; those remain verification limits.

Background refresh provenance, 8 December 2026: explicit user request to preload and cache Dynamic Essential hover content, updating in the background or on hover. Implemented from Aven’s own existing in-memory preview coordinator, hidden reader and Live Folder timer pattern. No new persistent preview storage, service API, credentials, third-party implementation or visual assets are introduced.

Space ownership provenance, 8 December 2026: explicit user correction in this chat, implemented from Aven's own workspace migration, protected payload, preview coordinator and settings code. `DynamicEssentialSpaceTests`, `DynamicEssentialsTests` and offscreen `DynamicEssentialViewsTests` cover migration, independent choices, account boundaries and the Space selector. All 40 selected model, coordinator, protection/export and offscreen UI tests passed. The Space selector and editor renders were inspected, with assertions that the test windows stayed invisible and the application inactive. Task verification and signed staging receipts are recorded in `.local/macos-essential-spaces/`; live authenticated providers and physical input were not checked, and the personal browser was not relaunched. No third-party implementation or artwork was used.

## Fastmail, 10 December 2026

Nick requested Fastmail support for live Essentials. Fastmail mail Essentials
recognize `app.fastmail.com` and `app.beta.fastmail.com` over HTTPS. The Space's
attached profile supplies its website session; no Fastmail API token or separate
connection is requested. The hidden reader loads `/mail/Inbox/`, retaining only
the optional `u` account selector. A saved message URL is reduced to the inbox
before refreshing, so collecting a preview does not open or mark a message read.
Default previews include only rendered rows with an explicit unread marker;
**All mail** includes read and unread inbox rows. It does not search all folders.
The existing cache, automatic refresh, item limits, badges, popover, keyboard and
accessibility actions, focus and reduced-motion behavior are unchanged. Fastmail
appears in the Space service list and the Essential's service picker. There is no
new shortcut, animation or layout. Windows/Linux extraction is not added.

Only visible mailbox-row links qualify, using public DOM classes or semantic row
roles. Inbox message routes, origin and account selectors are checked in both
the DOM adapter and Core. Duplicate/invalid account selectors, another account,
login/settings/compose routes, other folders and unrelated links cannot supply
items. An implicit account uses the current website session; an explicit `u`
selector must match the returned inbox. Item navigation retains that account.
Signed-out or mismatched results clear cached contents and use the existing
open-service/retry state. Missing or changed markup yields an empty preview;
virtualized rows and unread mail outside the rendered inbox are not collected.
No subjects, message bodies or account identifiers were captured for research.

Research provenance: public Fastmail [webmail-host migration documentation](https://www.fastmail.help/hc/en-us/articles/5587361919375-Migration-to-app-fastmail-com)
and [mailbox views](https://www.fastmail.help/hc/en-us/articles/7962335077519-Mailbox-sorting-and-views),
read 10 December 2026, establish the supported hosts and unread/all inbox views.
Public user reports describe the older [unread mailbox class](https://www.reddit.com/r/fastmail/comments/rxb34s)
and [mailbox-row link class](https://www.reddit.com/r/fastmail/comments/1kabc2h/please_give_us_the_option_to_restore_the/).
Those selector reports are historical hints, not verification of current markup.
The [inbox URL observation](https://www.reddit.com/r/fastmail/comments/1mn2csi/browser_userscript_to_clean_up_some_of_the_ui/)
and ordinary public message-link shapes informed conservative route validation;
synthetic identifiers in tests are authored by Aven. No provider scripts, private
objects, APIs, assets or implementation extracts were accessed. Two explicitly
authorized read-only inspection attempts against the user's Aven debugging
endpoint failed before attachment; no live DOM was obtained and no further
retry was made. Live signed-in Fastmail extraction remains unverified.

Implementation: `EssentialService`, `EssentialSource`, `EssentialPageSnapshot`,
and `aven_essential_preview_script.inc`. `FastmailEssentialTests` covers host,
route, account, filter and settings boundaries. `EssentialDOMTests` executes the
actual adapter on synthetic visible, hidden, foreign-account and message-body
links without a window or persistent website data. Existing coordinator and
Space tests cover background refresh, cache lifetime and profile changes.
Build and verification receipts are kept in `.local/macos-fastmail-essential/`.

Verification on 10 December: 28 selected Core and nonpersistent WebKit DOM tests
passed, including every Fastmail fixture. Scoped Swift lint/format checks passed;
the style runner does not support the raw JavaScript `.inc` adapter, whose syntax
and behavior are exercised by the DOM tests and native compilation. A broader
coordinator run was interrupted after its main thread stalled in macOS
`FSEventStreamStart` through the existing download watcher; it is not recorded as
a complete pass. Its bounded background preload, cache retention and retry
cases passed before that interruption. No watcher behavior was changed for this
feature. Live provider verification remains pending as stated above.

Native Chromium and Swift release builds completed successfully and the signed
candidate was staged separately. A shortened first hidden startup check expired
in macOS library signature loading. The retry using the runner's normal limit
reached the hidden protocol and passed the bridge-version check, then failed the
history suite's existing cached-favicon assertion. This is not a full E2E pass.
The candidate and its helpers were retired; the personal browser, profile and
working rollback remain unchanged. The staged candidate is awaiting live
Fastmail verification and broader runtime qualification before installation.

User-authorized installation, 10 December: after the Settings-spacing correction
passed three offscreen UI tests, Nick explicitly requested relaunch to check both
changes. The signed candidate was launched with the existing profile and tabs,
and the immediate working build was retained for rollback. The new process maps
the verified native/UI libraries and owns the existing profile lock. This does
not resolve the recorded live-provider or cached-favicon verification limits.
Installation receipts: `.local/macos-settings-spacing/relaunch.json` and
`installed-check.json`.

## Gmail and live item navigation, 13 December 2026

The user reported Gmail navigation labels appearing as messages, including the accessibility hint “has menu”. Aven’s generic link pass had admitted category and label URLs on the unread search page. The Gmail adapter now accepts only visible mail rows with thread identities and uses subject text for the title. Aven validates thread routes again in Core.

[Preview collection](../platforms/desktop/chromium/aven_essential_preview_script.inc) is shared by macOS and Windows and remains read-only. Windows opens a validated item separately. On macOS, only an explicit selection can invoke the [live-page action](../platforms/macos/chromium/embedder/aven_essential_open_script.inc). After the user reported a loading screen in the existing Gmail tab, Aven now lets the matching rendered conversation handle the click before attempting a thread fragment. If the conversation is missing from the current list, the fragment fallback can still show Gmail’s loading screen. Other sites can use a rendered same-window link or an exact row ID for supported list views. The match is bounded, account-aware and same-origin. A service can still choose to load a new document. When a compatible page is unavailable, the normal validated link opens separately. The behavior is based on Aven’s own sources and synthetic rendered-page fixtures. The [UI reference](UI_BEHAVIOR.md#dynamic-essentials) records implementation and test coverage.
