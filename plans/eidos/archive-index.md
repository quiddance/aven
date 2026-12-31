# Archive projection membership · QUI-665

Reviewed Aven 3d6d84c6 on 31 December 2026 UTC. In TabTransfer.swift,
Workspace.tabLocation searches the tabs in each Space. The [Library
projection](library-scope.md) needs only membership when deciding whether
an archived tab is already live. DesktopArchive.swift now provides a
nonescaping lookup for one workspace value. It builds a set of live tab
IDs on the first collision check. Duplicate live IDs still count as present.
The set costs space proportional to distinct live IDs and replaces a scan
per candidate with one traversal and expected constant-time lookups.

DesktopLibraryArchive.swift calls this helper after choosing the workspace.
Selected mode checks the supplied snapshot. All-eligible mode first applies
SpaceProtection.swift hidingLockedSpaces. An otherwise visible record
colliding with a masked live tab can still appear, but raw-workspace
validation refuses the restore. Individual status checks and the restore
transaction continue to call tabLocation against the current workspace.
No change to ranking, result wire, native presentation or restore policy.

## Synthetic comparison

Use the same host, Swift configuration, dependencies and scratch slot on
baseline a121757e and the indexed revision. Run the bridge test filter
with the repository's existing Swift harness and this environment variable.

```sh
AVEN_ARCHIVE_SAMPLE=1 swift test --filter DesktopLibraryArchiveTests.testFilteredArchiveProjectionSample
```

For each profile mode compare the median of five elapsed nanosecond samples
after one warm-up. The projection filters 2,000 archived records against
2,000 live tabs and matches 20 titles. Setup and assertions are outside the
timed region. No threshold is asserted. Default checks use 20 of each and
one match without timing. Run DesktopLibraryArchiveTests and
DesktopLibraryScopeTests for single-record equivalence, protected profiles,
duplicate IDs, hidden collisions and fresh validation. This measures only
synchronous projection, excluding encoding, rendering and native input.

### Measured 1 January 2027

The same macOS host and Swift debug scratch slot ran the opt-in sample
at `6b7b9b41` (baseline test `a121757e`) and `66b20d7c` (index `c380a0c9`).
All measured projections returned 20 matches.

| Scope | Median before | Median after |
| --- | ---: | ---: |
| Selected profile | 1,009.301 ms | 9.840 ms |
| All eligible profiles | 997.510 ms | 10.696 ms |

This fixture has a single profile and no ID collisions. Separate tests
exercise masking and collisions. It does not measure their cost or
predict time to display results in the browser.
