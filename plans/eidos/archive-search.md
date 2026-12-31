# Archived Tabs search · QUI-663

This inactive owner pairs a persistent Archived Tabs editor with replaceable
[Library results](library-results.md). It adds no shipping route, ranking,
restore execution or persistence. Both [profile modes](library-scope.md)
use the existing projection and recorded restore profile.

## Host contract

1. On the workspace owner loop, start one DesktopArchiveSearch per regular
   opening with a fresh scope presentation and editor UUID. Start empty at
   generation zero. Capture that owner and identity in the local callbacks.
   Read Live independently from the current opening and mounted editor.
2. Deliver committed edits synchronously with the exact next generation
   and UTF-8 text. Never deliver composition as a committed edit. Typing
   requires focus. Clear Search requires a nonempty prior query and an empty
   post-action editor. The button can still have focus while the field's
   focus request is pending. Clearing by ordinary deletion is also valid.
3. Ignore replayed generations. On acceptance discard old targets immediately
   and rotate the internal presentation and results session while keeping
   the opening fixed. Check the regular window and selected Space on edit.
   Refresh once for the full archive eligibility and matching pass. Forward
   generation, session, revision and the unmodified v1 body separately.
   A successful empty list differs from a denied read. On a failed current
   edit or nil body retire the pair, including the native field. Drop both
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
