# Website Profile menu · QUI-777

[WebsiteProfileMenu](../../platforms/desktop/settings-view/src/website_profile_menu.rs)
previews the tab’s **Website Profile** submenu on both desktop styles. The
owner admits the tab and keeps the host, tab identity and ordered profile
IDs private. The view sends a choice only. It cannot update a rule or move
a live page.

## Choices and availability

**No Website Rule** comes first, followed directly by the approved profiles
in owner order. The current choice is checked. Choosing it closes the open
menu without a request. Opening again permits a different choice. Identical
labels remain separate choices by position.

On Mac the tab menu disables this picker for a managed live item. Windows
omits the submenu when the row lacks assignment permission. Shared Essentials
have their own explanation. The owner must omit unavailable menus or supply
a disabled presentation without names as appropriate. Recheck access, the
current destination and the ordered identities before acting.

## Delivery

Mount with a fresh canonical uppercase session UUID per opening. The JSON
object must fit 128 KiB and contain exactly these fields.

| Field | Value |
| --- | --- |
| `version` | Integer 1 |
| `session` | UUID matching the opening |
| `revision` | Positive unsigned 64-bit integer matching delivery |
| `enabled` | Boolean |
| `profiles` | 1–255 approved names when enabled, otherwise an empty array |
| `selected` | 0 for No Website Rule or disabled, 1 through the profile count for an assignment |

The [shared profile menu](../../platforms/desktop/settings-view/src/profile_menu.rs)
also handles [Set Profile](space-profile.md). Each name must be nonblank
and fit 256 UTF-8 bytes without controls, U+2028 or U+2029. The menu must fit
64 KiB including 12 header bytes, 20 bytes per record and label bytes. Count
**No Website Rule** as one record. Keep the native route for unsupported
lists and preserve names in full.

A change emits `1|SESSION|REV|choose|INDEX` with the same canonical decimal
index convention and consumes the revision. The
[session menu](../../platforms/desktop/settings-view/src/session_menu.rs)
ignores duplicate and older deliveries. A newer invalid or missing frame
withdraws the menu. Refresh and drop immediately invalidate tracked actions,
including callbacks in the same UI batch.

## Evidence and limits

Reviewed Aven `d3aa75c8` on 2 January 2027, including
[TabSidebar.swift](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h),
[DesktopSpacesManager.swift](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift)
and [UI behavior](../../docs/UI_BEHAVIOR.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/website_profile_menu.rs)
inspect Eidos `b27be025` menu records, checked choices, duplicate names,
size limits, redaction and stale callbacks. Native menus own tracking,
keyboard navigation, focus and accessibility. This preview adds no motion.
Live integration, native tracking, assistive technology and visual parity
remain unverified.

## Ordinary tab menu · QUI-804

The [shared profile menu](../../platforms/desktop/menu-view/src/profiles.rs)
now supplies Set Profile and Website Profile choices, including the
standalone preview. The [sidebar](sidebar-view.md) uses that same
projection before Move to. An ineligible website has no submenu here.
Reject invalid scope or session identities, ambiguous choices and
oversized combined menus. Choosing the checked entry closes the menu
without requesting a change. Identical profile names retain distinct
identities. See the paired checks and Aven main sources recorded on
2 January 2027 UTC in the sidebar notes.
