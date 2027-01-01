# QUI-685 Media and Clipboard list

Source review on 30 December 2026 used Aven `7dc7a608`. The
[SwiftUI panel](../../platforms/macos/Sources/AvenUI/MediaPanel.swift) and
[WinUI panel](../../platforms/windows/WinUI/MediaPanel.h) show Clipboard
above Recent Files. Both distinguish paused history, search misses, and
partial scans. Windows explicitly hides history metadata in private windows.
Both use deliberate text paste gestures and preview non-text entries.
These observations come from Aven source and [behavior notes](../../docs/UI_BEHAVIOR.md).

The [shared presentation](../../platforms/desktop/library-view/src/media.rs)
uses Eidos `d3d5f3b` and [Aven template keys](../../platforms/desktop/icons/aven_icons.h)
with semantic fallback icons. One scroll view holds Clipboard choices and a
wrapping file grid. Refresh uses text. Only the owner can supply filtered,
authorized display strings, availability and opaque numeric tokens. Temporary
text loses its supplied title and detail before rendering. No payload,
filename, query or path is sent back. A selection consumes its revision.
The owner must recheck the opening, revision, target and authorization,
clear immediately on revocation, and retire the opening on scope changes.

[Tests](../../platforms/desktop/library-view/tests/media.rs) use synthetic
Eidos events. Native accessibility, focus after updates, live clipboard,
scan and permission changes, thumbnails, menu presentation, preview,
double-click or Return paste and drag remain outside this component check.
The list only reports choices. It does not perform any of those effects.

Calling `clear()` permanently retires this opening on dismissal or access
loss. Mount with a fresh opening UUID to resume. A malformed newer projection
clears the displayed content but permits recovery with a later valid revision.
