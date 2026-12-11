# Aven keyboard shortcuts

Default macOS bindings. ⌘ is Command, ⌥ Option, ⌃ Control, and ⇧ Shift. [Source and release checks](PROVENANCE.md)

| Action | Default |
|---|---|
| New tab / edit current location | ⌘T / ⌘L |
| Close tab, or close the window when no tab is selected or after the last open tab / reopen last closed tab | ⌘W / ⇧⌘T |
| Close window with its tabs preserved | ⇧⌘W |
| New Glance | ⌥⌘N |
| Select Space by position | ⌥1…⌥9 |
| Dismiss Active Feature / close highlighted tab in switcher | Escape / ⌃W |
| New Window / New Private Window | ⌘N / ⇧⌘N |
| New folder | Assign in Settings |
| Pin or unpin current tab | ⌘D |
| Clear unpinned tabs, keeping audible pages | ⇧⌘K |
| Next / previous sidebar tab | ⌥⌘↓ / ⌥⌘↑; aliases ⌃⌘→ / ⌃⌘← |
| Sidebar tabs 1–8 / last | ⌘1…⌘8 / ⌘9 |
| Recent tab switcher | ⌃Tab; reverse ⇧⌃Tab or ⌃` |
| Next / previous space | ⌥⌘→ / ⌥⌘← |
| Add / remove split | ⇧⌃= / ⇧⌃- |
| Toggle sidebar | ⌘S |
| Toggle Library / Downloads | ⇧⌘L / ⇧⌘J |
| Toggle Media panel | ⇧⌘M |
| History / page source | ⌘Y / ⌥⌘U |
| Back / forward | ⌘[ / ⌘]; aliases ⌘← / ⌘→ |
| Reload / force reload / stop | ⌘R / ⇧⌘R / ⌘. |
| Find / next / previous match | ⌘F / ⌘G / ⇧⌘G |
| Zoom in / out / actual size | ⌘+ or ⌘= / ⌘- / ⌘0 |
| Print / save page | ⌘P / ⇧⌘S |
| Developer Tools / console / inspect | ⌥⌘I (also ⌘F12) / ⌥⌘J / ⌥⌘C |
| Toggle Developer Mode | ⌃D |
| Copy URL / Markdown link / quote | ⇧⌘C / ⇧⌥⌘C / ⇧⌃⌘C |
| Paste as new tab | ⌥⌘V |
| Browser settings | ⌘, |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Cut / copy / paste / select all | ⌘X / ⌘C / ⌘V / ⌘A |
| Paste and match style | ⇧⌘V |
| Hide Aven / hide other apps / quit | ⌘H / ⌥⌘H / ⌘Q |
| Minimize / full screen | ⌘M / ⌃⌘F |

On macOS, Shift-click selects the inclusive visible range from the active tab; Command-click toggles individual tabs and pins; Command-Shift-click adds a range. Command-W closes the selected group after page approvals. The existing dismissal shortcut clears tab selection after transient features. A plain tab click returns to one active tab. These click modifiers are not configurable shortcut bindings.

The recent switcher freezes its ordering while held. Release the controlling modifier to select, press Escape to cancel, or ⌃W to close its highlighted tab. It includes tabs across spaces. Sidebar order is Essentials, top-level pins, children of expanded folders, then regular tabs; collapsed children remain available in the recent switcher. Repeating ⌘T or ⌘L dismisses the open command bar. Enter/⇧Enter advances/reverses Find results and Escape closes Find. Normal editing shortcuts continue through the native responder chain in web pages and SwiftUI text fields.

## Customization boundary

AvenCore defines stable command IDs and validates overrides. The macOS client supplies its default bindings and aliases. `AvenStore.setShortcut(_:binding:)` changes one command; passing `nil` disables it. `resetShortcut(_:)` restores one default and `resetAllShortcuts()` restores all defaults. Invalid combinations and conflicts throw without changing saved state. A custom binding replaces all aliases for that action. Menus and shortcut tooltips observe changes immediately.

Workspace JSON persists optional `shortcutOverrides`; an absent command inherits its defaults, while a present entry with no binding disables it. Older workspaces load unchanged. Invalid shortcut preferences cannot prevent valid tabs from loading. Known custom assignments take priority over new defaults after an upgrade; unknown action IDs are preserved and ignored.

Native Settings uses this customization API, and ⌘, opens Aven Settings. Bindable commands without a default key remain available for assignment. Unsupported browser features have no placeholder bindings. The Settings list supports search by category, action, or binding.

[Command definitions](../core/Sources/AvenCore/Shortcuts.swift) · [macOS bindings](../platforms/macos/Sources/AvenKit/Shortcuts.swift) · [Shortcut tests](../platforms/macos/Tests/AvenKitTests/ShortcutTests.swift)
