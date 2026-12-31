# Site Transparency catalog · QUI-667

DesktopSiteCatalog is an inactive owner-loop adapter. Create it after
DesktopSettingsNavigation enters Site Transparency, and discard it on
departure. It returns requests only. It never opens an editor, updates
preferences, invokes an updater or reads scripts.

## Inputs and lifetime

Supply one fresh Live observation per refresh and dispatch. Bind scope to
the Settings window and detail opening. Keep source fixed to that browser
or store identity. Advance its revision on changes including page identity,
access, rules and catalog replacement. Pass the effective preferences and
style catalog together. Admission includes a readable service, regular
window and profile access, plus native foreground checks for actions.
Supply only the selected accessible page, or nil. On Windows supply the
committed URL. The host must perform those checks before passing any facts.

Use the editor generation alongside the local filter. Advance generation
when UTF-8 bytes change. Repeating a generation requires identical bytes.
Ignore older source revisions and generations without delivering their nil
result to a newer view. A denied current refresh clears the presentation
and ends its session. Never log the inputs or body.

## Transfer

The v1 JSON contains the session UUID, monotonic result revision, platform
(mac or windows), total catalog count, current-site availability and
filtered rows. Each row has a per-opening UUID, a display host and a badge.
Only Windows supplies a selected ID, omitted without selection. Selection
follows the host across refreshes while visible. A filtered-out host loses
selection but retains its row ID. Display hosts never authorize actions.
No URL, query, CSS, cleanup selectors, source identity or script travels
in the frame.

Return ASCII `1|SESSION|REVISION|` plus `add`, `current`, `select|ROWID`
or `edit|ROWID` with canonical uppercase UUIDs and decimal revision.
Resolve synchronously against fresh facts. Windows selects before editing.
Mac edits directly. Refresh after consumption. An older session or result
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
