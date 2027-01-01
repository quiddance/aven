# App Icon presets · QUI-768

[IconPresets](../../platforms/desktop/settings-view/src/icon_presets.rs) is
an inactive Settings preview. The owner supplies preset-only state. Keep
custom, saved and editor presentations in the native pane. Never replace
a custom design with the underlying preset. The shared view embeds only
Aven’s [Fold PNG files](../../assets/aven-icon/fold) through Eidos
`ImageSource`. Each mounted picker retains one source per preset. A preview change reuses the existing image registrations, and clearing the picker releases the images. The wire accepts no paths or image data.

## Presentation

Mac shows the current 232 pt preview above four 80 × 82 pt buttons. Each
uses a 54 pt image and the selected title uses semibold text. Selecting a
preset immediately requests a change. There is no separate Apply step.

Windows shows available presets in a two-column grid with 56 DIP previews.
Selection moves the outline and check mark and updates the polite summary
on the next owner frame. **Reset to default** requests an Ivory preview.
**Apply** requests a save even when the preview matches the saved choice.
Hide Reset without Ivory and hide Apply without any available choices.
Unreadable preferences disable editing and show retry guidance. Missing
artwork shows **Preview unavailable** without disabling a valid preset.

Each tile is one native content button with decorative children. The
Mac preview image has its own accessible name. Windows appends “, selected”
to the active button’s name. Mac supplies “Selected” as its accessibility
value. Eidos at `b27be025` lacks a distinct selected trait on these buttons
and the WinUI grid’s accessible group name. The shared outline uses the
native focus color. Exact tint, selected fill, focus continuity across frame
replacement, keyboard operation, screen reader output and rendering remain
unverified. The preview adds no animations or keyboard overrides.

## Contract

Frames are named JSON objects up to 4096 bytes. Require version 1, matching
uppercase UUIDs in `window` and `session`, a fresh positive `revision`,
`style` of `mac` or `windows`, booleans `enabled` and `canApply`, and
`choices` containing objects with a preset string and an artwork boolean.
The keys are `preset` and `artwork`. Require an ordered subset of `ivory`,
`cobalt`, `midnight`, `ember`. Mac requires all four with artwork.

Require known preset names for `current` and `preview`. Omit both only on
Windows read failure with editing disabled. Windows can show a saved choice
that is no longer available. A different preview must be available. Mac
requires the same preset for both. Only Windows can set `canApply`, exactly
when enabled and the preview is available.

The first admitted action consumes the frame. Send
`1|WINDOW|SESSION|REVISION|select|PRESET`, or on Windows use `reset|1` or
`apply|1` after the same prefix. Clear on exit or loss of access. Invalid or
replayed frames retire the controls. The owner retains responsibility for
validation, persistence, shell effects and custom designs.

Reviewed Aven `c5f8a3cd` on 1 January 2027 UTC using
[Mac IconSettings](../../platforms/macos/Sources/AvenUI/IconSettings.swift),
[Windows ApplicationIconSettings](../../platforms/windows/WinUI/ApplicationIconSettings.h),
[UI behavior](../../docs/UI_BEHAVIOR.md) and [design guidance](../../DESIGN.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/icon_presets.rs)
cover image registration and reuse, both action sequences, unavailable
choices, disabled editing, malformed state and stale actions.
