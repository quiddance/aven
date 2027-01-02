# Recoverable Archived Tabs search status · QUI-664

The inactive [Archive field](archive-field.md) accepts an optional
`SearchIssue::QueryTooLong` through `ArchiveSearch::apply_with_issue`.
The shared owner chooses the issue and sends it independently of the v1 body.
The Rust view never counts query bytes or selects a platform threshold.
Existing callers of `apply` supply no issue and retain ordinary empty states.

A current issue requires a valid, empty, non-restoring result frame. Display
**Search Archived Tabs is too long.** as a separate text label with polite
Windows live-region metadata. Suppress result rows and the empty heading.
Keep the same editor, draft and Clear Search button. The status takes no
focus. Typing or clearing removes the status and revokes the old targets.
An accepted clear requests field focus. Refresh with the new generation
and session. Older delivered results and issues cannot displace the current
presentation. An inconsistent current frame retires the opening.

Reviewed 31 December 2026 UTC against Aven fe75223e. Windows
`chromium/window.cc` (ShowPinnedArchive) supplies the message and
`WinUI/LibraryView.h` (Update) distinguishes status from ordinary empty copy.
Eidos d3d5f3b `fields.rs` supplies windows_live_polite. This is metadata
only. No separate notification or native screen reader behavior is claimed.

The headless cases in `platforms/desktop/library-view/tests/support/search.rs`
inject the typed issue with a small synthetic draft to isolate presentation
from policy. They cover field retention, focus requests, both recovery paths,
stale frames, obsolete actions and inconsistent bodies. The Windows build
also checks the live-region command when these tests execute there. Native
focus, announcement delivery and production integration remain unverified.
