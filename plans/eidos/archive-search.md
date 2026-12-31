# Archived Tabs search · QUI-663

This inactive owner pairs a persistent Archived Tabs editor with replaceable
[Library results](library-results.md). It adds no shipping route, ranking,
restore execution or persistence. Both [profile modes](library-scope.md)
use the existing projection and recorded restore profile.

## Host contract

1. On the workspace owner loop, start one DesktopArchiveSearch per regular
   opening with a fresh scope presentation and editor UUID. Start empty at
   generation zero. Supply scope.presentation independently at Rust mount
   as the trusted opening UUID. Capture that owner and identity in the local callbacks.
   Read Live independently from the current opening and mounted editor.
2. Deliver committed edits synchronously with the exact next generation
   and UTF-8 text. Never deliver composition as a committed edit. Typing
   and ordinary deletion require a focused field and post-edit Live facts.
   The explicit Clear Search callback runs inside the Eidos batch before
   native mutation. Pass the next generation and empty text in Action.
   Read Live at the prior generation with the exact nonempty committed
   draft. The button may have focus. After the batch, refresh with the
   new generation and empty field. No rows can resolve before this check.
   A mismatched post-clear read permanently retires the opening.
3. Ignore older and replayed actions without invalidating newer results. On acceptance discard old targets immediately
   and rotate the internal presentation and results session while keeping
   the opening fixed. Check the regular window and selected Space on edit.
   Refresh once for the full archive eligibility and matching pass. Forward
   the fixed Frame.opening, generation, session, revision and unmodified
   v1 body separately, including the opening UUID on denial.
   A successful empty list differs from a denied read. On a failed current
   edit (including a skipped generation or NUL text) or nil body retire the pair, including the native field. Drop both
   owners on dismissal or delivery failure. Never log or persist their data.
4. Pass the issuing generation and v1 row action to resolve with fresh Live
   facts. A previous generation cannot consume a newer selection. Within
   the current generation each attempt consumes the projection. The editor
   need not have focus while a row is activated. Busy rows cannot resolve.
   Only validated restore IDs return. Refresh before another selection.

## Evidence and limits

Reviewed 31 December 2026 UTC at Aven 4ca2a21d. UI_BEHAVIOR.md and DESIGN.md
describe the persistent field and shared ownership. Mac AvenUI/LibraryView.swift
clears and requests focus. Windows WinUI/LibrarySearchField.h focuses before
clearing. DesktopLibraryArchive, DesktopLibraryResults and WorkspaceBridge
supply the scoped reads, selection validation and nested read guard.
DesktopArchiveSearchTests uses disposable workspaces for both profile modes,
replay, exact text, invalid openings, composition, denial and clear.
Native focus timing, accessibility, live IME and restore effects require
separate host qualification.

The [paired check](../../tools/eidos-library-check/main.swift) drives
both focus policies using a two-profile workspace with duplicate titles.
It filters on part of an address, presents no matches, clears the query,
requires the retained field to be empty and resolves the original row once.
No restore is performed. The callback sends only the generation and action
type. Both peers know the synthetic input. The editor and transfer release
their stored queries on retirement.

At main `f7c1719f`, Windows RunPinnedArchive in
[window.cc](../../platforms/windows/chromium/window.cc) cancels a pending
restore when search changes and supports recovery after a query exceeds
512 UTF-8 bytes. QUI-664 tracks these requirements. This initial owner
refuses edits during restoration and has no length-specific error.
QUI-665 tracks repeated live-tab scans on large projections.
