# Regular New Space preset selection · QUI-790

The [New Space owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceCreation.swift)
supports an optional `icons: true` opening. Supply a symbol from the ordered
[Space presets](../../core/Sources/AvenCore/SpaceIconPresets.swift). An
unsupported starting symbol declines that opening. Leave the option off for
a fixed symbol, including an emoji, under the
[existing contract](space-creation-owner.md).

The version 1 frame includes both the existing `profiles` object and
`icons` with one integer field, `selected`. The value indexes the preset
list from zero. Pass the current index as `preset` on every validation
alongside the Space name, profile choice and raw inline name. An absent
or out-of-range choice revokes the previous ticket for this revision.
Windows **Use Default** submits Circle at index 0. Both `-1` and `-2`
belong only to the standalone Profile editor.

The [shared editor](../../core/Sources/AvenCoreDesktopBridge/DesktopNameEditor.swift)
preflights the complete retry frame and handles submission, replay and
cancellation. The owner runs the regular workspace command on a copy.
The proposal carries the chosen Space symbol for either profile path.
An inline profile keeps its own platform default. No active Space, profile,
protection or storage changes. Only an exact failed submission under
unchanged authority restores all draft fields for fresh validation.

## Basis and limits

First-party review on 2 January 2027 at Aven `a8b877ab` covered
[Mac creation](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[Windows creation](../../platforms/windows/WinUI/SpacesManager.h),
[UI behavior](../../docs/UI_BEHAVIOR.md) and the
[Profile preset owner](profile-icon-owner.md).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSpaceCreationTests.swift)
cover retained drafts, invalid indices, access loss and fixed icons.
The paired [Swift](../../tools/eidos-settings-check/main.swift) and
[Rust](../../platforms/desktop/settings-view/examples/search_exchange.rs)
drivers exercise Choose Space icon and Home for both layouts, first
with an existing profile and then an inline profile after a failed save.
On retry, Windows resets to Circle and Mac retains Home.
Synthetic checks do not verify native artwork, layout or persistence.
