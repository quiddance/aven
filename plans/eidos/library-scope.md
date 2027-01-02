# Library archive across eligible profiles · QUI-608

This inactive extension of [the selected-profile projection](library-archive.md)
and [result transfer](library-results.md) changes no native routes.
The default stays selected. A regular Library owner may explicitly pass
`profiles: .allEligible` to `DesktopLibraryArchive.Scope`. The selected
profile still identifies the originating context. It never substitutes for
the recorded restore profile.

## Read and selection

- Bind one `DesktopLibraryResults` to one owner, regular window, selected
  Space, effective profile, scope mode, fresh presentation ID and exact query.
  Retire on dismissal and replace on reopening or query change. Clear on
  denial. A successful empty list is a valid search result.
- Hide protected Spaces even after a grant. Use `profilesAvailable(toSpace:)`
  and remove records from protected Spaces or with missing or inconsistent
  profile identities before matching. Keep shared reverse insertion order,
  localized case-insensitive title and full URL matching, and distinct records
  with identical addresses. In all-eligible mode,
  duplicate eligible profile IDs invalidate the read. Check duplicate record
  and tab IDs only among displayable records, before applying the query.
  An excluded file sharing a tab ID cannot suppress an ordinary row. The
  selected-profile default retains its earlier limitation of rejecting
  duplicate record IDs across the entire presented archive before filtering.
- Keep the v1 row and action format. No profile IDs or labels, tab IDs,
  query or address fields cross the boundary. Keep the existing title
  fallback suppression. Never log the frame or selection.
- Consume one selection and reproject on the owner loop. Check window,
  presentation, selection, profile mode, child row revision, access revision,
  target and availability. Also compare the workspace revision because
  another profile's address can change without changing a child window's
  command rows. This can also invalidate an unrelated edit. Both the selected and all-eligible owners require a fresh unfiltered
  identity check at resolution. Check raw identities for a live tab or a second archived tab
  or record with the same ID. Hidden collisions never change the list or
  report a reason. The existing restore transaction removes records by ID
  and transfers navigation by original tab ID, so either collision is unsafe.
  Return only window, recorded profile and record to the owner. No restore,
  profile access request or persistence occurs here.

## Parity and verification

Qualification still needs to reconcile the stricter regular-only,
unprotected-only scope, ambiguity and stale-read rejection, pinned and
Folio exclusions, file, source, credential and denied navigation exclusions,
and disabled unsupported or redirecting destinations with each native
surface. These are pilot restrictions pending review. An absent original
Space alone does not exclude an eligible record. Destination choice and
possible creation of a Restored Tabs Space stay with the shared transaction.

Source review on 31 December 2026 at Aven `04b6e650`. Mac
`AvenUI/LibraryView.swift` searches the presented workspace and
`AvenKit/AvenStore.swift` uses the record profile. Windows
`WinUI/LibraryView.h` uses `desktop/chromium/desktop.cc` ArchiveRows
without a profile filter. AvenCore `SidebarProjection.swift`,
`SpaceProtection.swift` and `WorkspaceCommands.swift` supply matching,
visibility and restore behavior. The bridge uses `DesktopArchive.swift`
and `WorkspaceBridge.swift` in `DesktopLibraryArchive.swift`.
`DesktopLibraryScopeTests`, `DesktopLibraryArchiveTests` and
`DesktopLibraryResultsTests` exercise synthetic snapshots and selections.
No live native Library, protected store or navigation was exercised.
