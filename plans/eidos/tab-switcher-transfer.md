# Recent Tabs list transfer · QUI-628

Use one [DesktopTabSwitcherTransfer](../../core/Sources/AvenCoreDesktopBridge/DesktopTabSwitcherTransfer.swift)
per mounted list and [hold](tab-switcher.md) on the owning loop. The regular
window ID comes from the hold. The private window identity is its verified
generation, as in DesktopPageScope. Bind the receiver independently
to that window and the transfer's fresh session UUID. Discard both the
projection and the hold on dismissal, remount, access or focus loss. Clear
the view on a failed frame. Keep all frames and events ephemeral and local,
including private labels. Never log them.

A successful frame has version 1, uppercase UUID strings in window and
session, a positive increasing UInt64 revision, list layout, zero-based
selected index and ordered rows containing only title and space. The JSON
limit is 1 MiB inclusive. No tab IDs or address fields travel. The source
is the current accessible window projection, including fresh Mac ownership.
An empty title, exact address, title containing `://` or the page host
followed by a slash falls back to the current page host alone, without
credentials, path or query. A URL-like title for another site may thus
show the current host. Other URL-like text can remain in authored labels. Missing fallback,
blank or control-bearing labels fail closed. Labels remain sensitive,
arbitrary user or page text. This is no general redaction guarantee.

The exact ASCII event is `1|WINDOW|SESSION|revision|pick|index`. Match only
against the latest frame. Duplicate labels are valid. The ordered tab IDs
and highlight belong to the immutable choices object kept in Swift.
Only the newest mount on a hold can publish or resolve a frame. Each
publication replaces the choices identity. Reacquire choices after publication. An event matching the exact
version, window, session and revision prefix spends the frame before
checking the action, index or admission, including malformed suffixes. The existing
finish path checks current choices identity, selection, routes, scope,
preferences, protection and all displayed labels byte-for-byte in one
fresh read. A successful target is for immediate native revalidation and
selection. No action runs here.

## Evidence

Reviewed 2026-12-31 at Aven 8b2ac3c8. Mac AvenUI TabSwitcher.swift and
AvenCoreDesktopBridge DesktopRecentTabs.swift supply display title and
Space name conventions. The transfer omits Mac's last-resort absolute
address fallback. DesktopTabSwitcherTransferTests cover synthetic frames,
private separation, duplicate titles, cross-session input, stale ownership,
changes to unpicked labels, denial and replay. No live behavior, Gallery,
preview, accessibility or legacy Windows list limits changed.
