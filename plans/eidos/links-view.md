# Links settings · QUI-688

Mount [LinksSettings](../../platforms/desktop/settings-view/src/links.rs)
once per independently supplied window and Settings session. Apply a JSON
object with `version` 1, matching `window` and `session` UUIDs, a fresh
positive `revision` and `style` of `mac` or `windows`. Both styles use the
same [preference controls](../../platforms/desktop/settings-view/src/preferences.rs).
The launcher pairs explanatory text with Open Glance in a wrapping row.
Mac requests the decorative [Aven catalog](../../assets/icons/catalog.json)
template `macwindow.on.rectangle` with a link fallback. Modifier names,
hover labels and the Shift-click switch wording follow the selected style.

| Heading | Optional fields in display order | Values |
| --- | --- | --- |
| Glance | `openGlance` | Only true offers the Open Glance button |
| Glance | `global`, `modifier`, `external` | Boolean switches |
| Glance | `archive` | Integer hours 0 (Never), 1, 6, 12, 24, 168 (7 days), 720 (30 days) |
| Quick View | `hover` | `shift`, `option`, `control`, `command`, `off`. Windows displays Alt and Windows for Option and Command |
| Quick View | `shift`, `pinned` | Boolean switches |
| Link routing | `websites`, `traffic` | Each true field offers one launcher. Omit unavailable actions. |

When registration is unavailable, send `globalDisabled: true` with an off global switch. An already enabled shortcut still allows turning it off. Omit this flag in all other cases.

The owner may include `shortcut` alongside `global` for the visible and
accessible switch label. Supply a nonblank string of at most 128 UTF-8
bytes without control characters. The shortcut itself is display-only.
Omit unsupported rows. Each nonempty section has a level-two heading.
A current revision can scroll to the first heading once without requesting
focus. Pending menu edits block reveal.

The first action consumes all sections and emits
`1|WINDOW|SESSION|revision|field|value`. Open Glance emits `openGlance|1`,
switches emit 0 or 1, archive uses decimal hours and hover uses its
portable key. Routing buttons emit `routing|websites` or `routing|traffic`. Revalidate against the owner, then supply a newer frame
after acceptance or rejection. Clear with a new revision and no bytes.
Invalid scope, replay, unknown fields, nulls, no controls, unsupported
values or more than 4096 bytes revoke the presentation.

## Link routing · QUI-737

On 1 January 2027 we checked the two Settings windows linked below at Aven
`886f9286` against the shared view with Eidos `b27be025`. The Mac layout
groups Website Profiles… and Traffic Control… under Link routing. Windows
uses separate headings and two Manage buttons with distinct accessible
names. Both use the same action row as Profiles, with the description
exposed separately when it adds information. The [paired exercise](../../platforms/desktop/settings-view/examples/search_exchange.rs)
checks activation, withdrawal of both capabilities, and retired controls in both
layouts. The [owner](links-owner.md) returns the requested destination. Opening
and closing either editor still belongs to the host.

## Evidence and limits

Reviewed Aven `69f97690` on 1 January 2027. The [Mac Links pane](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
supplies grouping and row order. [WinUI Links](../../platforms/windows/WinUI/LinksSettings.h),
[Settings](../../platforms/windows/WinUI/SettingsWindow.h) and
[archive choices](../../platforms/windows/WinUI/GlanceArchiveChoices.h)
supply modifier names, shortcut display and interval labels.
[Headless tests](../../platforms/desktop/settings-view/tests/links.rs)
with Eidos `d3d5f3b` exercise both styles, partial availability, single-use
actions, stale input, malformed frames and reveal requests.

This inactive view does not register shortcuts, launch windows, persist
preferences or route links. [Owner admission](links-owner.md) and the restricted shortcut are covered in isolation. Other disabled and error states,
native layout, focus, assistive technology, reduced motion and live
browser effects still need integration and verification on both clients.
