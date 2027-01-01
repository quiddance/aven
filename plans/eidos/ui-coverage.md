# Eidos UI coverage · 1 January 2027

This is a manual count of groups with at least one rendered control in the migration draft at `116404ee`. Rendered includes controls inspected in headless Eidos trees. Some have yet to appear in a native window. Each row in the original [Mac](macos.md) and [Windows](windows.md) inventories has equal weight. The inventory includes host behavior and native-only work. The count describes how far the new views reach, without estimating engineering hours, pixels or completeness. Partial work counts once, even when many tickets built or fixed the control. Exclude logic alone, unmounted data models, pre-existing Folio UI and toolkit features without an Aven view. No group is signed off for cutover.

| Inventory | With a control | Without a mapped control |
| --- | ---: | ---: |
| Mac | 30 of 209 (14.4%) | 179 |
| Windows | 23 of 172 (13.4%) | 149 |

Use the case suffixes below with the platform prefix `mac.` or `win.`. When adding a view, update this mapping from Aven source and the component tests. Keep real-browser and parity results separate.

| Rendered component | Mac case IDs | Windows case IDs |
| --- | --- | --- |
| [Find](find-component.md) | `find`, `find-query`, `find-exit` | `find` |
| [Toolbar](toolbar-view.md) | `address`, `navigation`, `reload` | `address`, `navigation` |
| [Command and Recent Tabs](command-window.md) | `command`, `command-input`, `command-tiles`, `command-rank`, `command-select`, `command-provider`, `command-actions`, `recent` | `command`, `results`, `recent` |
| [Workspace rows](sidebar-view.md) | `tab-row`, `essential`, `folder`, `split` | `rows`, `essentials`, `folders`, `split` |
| [Archive and downloads](archive-field.md) | `library-search`, `archive`, `downloads`, `transfer` | `library-search`, `archive`, `downloads`, `transfers` |
| [Settings and About](settings-view.md) | `settings`, `general`, `switch-settings`, `styles`, `updates`, `about` | `settings`, `settings-search`, `general`, `default`, `transparency`, `updates`, `about` |
| [Page controls](permission-view.md) | `trust`, `permission` | `page-actions`, `site-permission` |

## Limits of the count

- Find includes the field, count, arrows and dismissal. The Windows private-window journey remains separate. Native focus, input, accessibility and actual page results still need verification.
- The command editor, result rows, frequent sites and provider choices cover parts of several actions. Showing a target does not verify execution. [Recent Tabs](tab-switcher-list.md) is a separate list. Split coverage means selecting a pane through the sidebar. It excludes resizing and arrangement.
- [Downloads](download-view.md) contributes transfer rows. [Library](library-results.md) covers selected-profile Archived Tabs and its filter. Preview, file menus, History, other Library sections and cross-profile behavior remain outside this count.
- Settings includes search, General, [Site Transparency](site-list.md), [Updates](updates-view.md) and [About](about-version.md) details. Mac update coverage is the automatic preference only. Page controls include the [connection indicator](connection-view.md) and permission prompt. None imply a complete panel.
- New main revisions can expand scope. Reconcile the denominator when new inventory groups are added. Keep this dated comparison available when reporting changes.
