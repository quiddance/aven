# Site Transparency catalog · QUI-667

DesktopSiteCatalog is an inactive owner-loop adapter. Create it after
DesktopSettingsNavigation enters Site Transparency, and discard it on
departure. It returns requests only. It never opens an editor, updates
preferences, invokes an updater or reads scripts.

## Inputs and lifetime

Supply one fresh Live observation per refresh and dispatch. Bind scope to
the Settings window and detail opening. Bind the expected browser or
store UUID in init(navigation:source:) before the first read. Advance its revision on changes including page identity,
access, rules and catalog replacement. Pass the effective preferences and
style catalog together. Admission includes a readable service, regular
window and profile access, plus native foreground checks for actions.
Supply only the selected accessible page, or nil. On Windows supply the
committed URL. The host must perform those checks before passing any facts.

The first refresh requires an empty query at editor generation zero.
Advance generation when UTF-8 bytes change. Repeating a generation requires
identical bytes. Windows reopening with retained text, selection and focus
is deferred to live parity qualification.

Handle Refresh.ignored by leaving the mounted view alone. Older source
revisions or editor generations from that owner are ignored before navigation
admission. Conflicting preferences, page or catalog at a single source
revision cause denial even when the query changes. Refresh.denied clears
the presentation and ends its session. Deliver only Refresh.frame bytes.
Never log the inputs or body.

## Transfer

The v1 JSON contains the session UUID, monotonic result revision, platform
(mac or windows), total catalog count, current-site availability and
filtered rows. Each row has a per-opening UUID, a display host and a badge.
Only Windows supplies a selected ID, omitted without selection. Selection
follows the host across refreshes while visible. A filtered-out host loses
selection but retains its row ID. Display hosts never authorize actions.
AvenCore Transparency.swift strips one www. prefix, so a saved rule from
www.www.example.invalid keeps the resulting www.example.invalid identity.
No URL, query, CSS, cleanup selectors, source identity or script travels
in the frame.

Return ASCII `1|SESSION|REVISION|` plus `add`, `current`, `select|ROWID`
or `edit|ROWID` with canonical uppercase UUIDs and decimal revision.
Resolve synchronously against fresh facts. Windows selects before editing.
Mac edits directly. A matching prefix consumes its frame even for an
oversized suffix. Refresh after consumption. An older session or result
cannot consume a newer one. The current-site request derives its host again
from the current page. Windows checks HTTP(S) and normalizes the host as in
draft opening. Mac normalizes the selected URL. A host that cannot open a
normalized draft is unavailable in this pilot.

## Provenance and checks

Reviewed Aven fd1f9303 on 31 December 2026 UTC. UI_BEHAVIOR.md and DESIGN.md
describe the nested pane and shared decisions. Mac AvenUI/SiteTransparencySettings.swift
prioritizes applicable CSS, then hidden elements, then Custom or Off. Windows
WinUI/SiteTransparencySettings.h preserves selection by host and shows
Custom or Off. Windows chromium/window.cc checks the active workspace page
in OpenPinnedSiteStyleDraft. DesktopSiteStyles.swift supplies the Windows
read limit and draft normalization. SettingsPresentation.swift owns host
union, ordering, case-insensitive filtering and exact custom rules.

DesktopSiteCatalogTests covers both platforms, hidden payloads, selection,
filtering, current-site availability, request bytes, access loss and stale
facts. Native host integration, focus, editor effects and network operations
are outside this check.
