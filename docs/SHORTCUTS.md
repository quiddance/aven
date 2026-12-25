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
| Recent tab switcher | ⌃Tab forward, ⇧⌃Tab or ⌃` backward. Release Control to select. Choose the loop size, scope and view in Settings → General → Tab switcher. |
| Next / previous space | ⌥⌘→ / ⌥⌘← |
| Add / remove split | ⇧⌃= / ⇧⌃- |
| Toggle sidebar | ⌘S |
| Toggle Library / Downloads | ⇧⌘L / ⇧⌘J |
| Toggle Media panel | ⇧⌘M |
| Manage Spaces / View Archived Tabs | ⌥⌘S / ⇧⌘A |
| History / page source | ⌘Y / ⌥⌘U |
| Back / forward | ⌘[ / ⌘]; aliases ⌘← / ⌘→ |
| Reload / force reload / stop | ⌘R / ⇧⌘R / ⌘. |
| Find / next / previous match | ⌘F / ⌘G / ⇧⌘G |
| Zoom in / out / actual size | ⌘+ or ⌘= / ⌘- / ⌘0 |
| Print / save page | ⌘P / ⇧⌘S |
| Developer Tools / console / inspect | ⌥⌘I (also ⌘F12) / ⌥⌘J / ⌥⌘C |
| Toggle Developer Mode | ⌃D |
| Copy Clean Link / Markdown link (also in Glance) | ⇧⌘C / ⇧⌥⌘C |
| Copy Exact URL (also in Glance) | Unassigned by default |
| Copy quote | ⇧⌃⌘C |
| Paste as new tab | ⌥⌘V |
| Browser settings | ⌘, |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Cut / copy / paste / select all | ⌘X / ⌘C / ⌘V / ⌘A |
| Paste and match style | ⇧⌘V |
| Hide Aven / hide other apps / quit | ⌘H / ⌥⌘H / ⌘Q |
| Minimize / full screen | ⌘M / ⌃⌘F |

**Keyboard layouts on macOS.** Aven uses the corresponding Latin key positions for shortcuts while a non-Latin input source is active. For example, with Russian selected, press ⌥⌘ and the key marked **Т** for Glance. The shortcut recorder shows **⌥⌘N**. To use it outside Aven, enable **Settings → Links → Open Glance with ⌥⌘N in any app**. In an empty command bar, ⌘1 through ⌘5 open the numbered history tiles while they are visible.

On macOS, Shift-click selects the inclusive visible range from the active tab; Command-click toggles individual tabs and pins; Command-Shift-click adds a range. Command-W closes the selected group after page approvals. The existing dismissal shortcut clears tab selection after transient features. A plain tab click returns to one active tab. These click modifiers are not configurable shortcut bindings.

The recent switcher freezes its ordering while held. Release the controlling modifier to select, press Escape to cancel, or ⌃W to close its highlighted tab. It includes tabs across spaces. Sidebar order is Essentials, top-level pins, children of expanded folders, then regular tabs; collapsed children remain available in the recent switcher. Repeating ⌘T or ⌘L dismisses the open command bar. Enter/⇧Enter advances/reverses Find results and Escape closes Find. Normal editing shortcuts continue through the native responder chain in web pages and SwiftUI text fields.

## iPhone and iPad workspace shortcuts

Command-D pins or unpins the selected tab in regular browsing. A selected split pane stays in its split. Page Actions offers Pin Tab or Unpin Tab for the selected split pane. Control-Shift-Equals opens Add Split when the current browsing workspace has room for another pane. Control-Shift-Minus separates the selected pane into its own tab and selects the first remaining pane. These actions are available through the iPadOS Browser menu and can be rebound in Settings → Keyboard Shortcuts.

Option-Shift-Command-K moves the selected tab up one position. Option-Shift-Command-J moves it down. The tab stays in its current sidebar section and a split moves as a group. The iPadOS 26 Browser menu shows **Move Tab Up** and **Move Tab Down** even when their keys are disabled. Earlier custom bindings keep their chords. Change or disable either move shortcut in Settings → Keyboard Shortcuts.

Option-Shift-Command-F opens **New Folder** in the active regular Space. Type the name and press Return to create the folder, or cancel the draft. Use the iPadOS 26 Browser menu or Settings → Keyboard Shortcuts to find the command. Settings can rebind or disable its key. The Mac continues to offer New Folder without a default key.

## iPad toolbar keyboard focus

Option-Command-E focuses the visible browser toolbar from a live page. Left and Right move between available controls. Space or Return activates the current control. Press Down from Sidebar to focus its tab rows, opening the compact drawer when needed. Up and Down move through the visible tabs, including Essentials and expanded folder children. Space or Return opens the highlighted tab. Left or Right returns to the toolbar in the dock and closes the compact drawer. Choose Return to Page or press Escape to exit. The toolbar shortcut can also end toolbar focus. Find the command in Page Actions, the iPadOS 26 Browser menu, or Settings → Keyboard Shortcuts. [Current mobile behavior](UI_BEHAVIOR.md#iphone-and-ipad)

In the iPad command bar, type a tab name and use Down or Up to highlight a result. Return activates the highlighted result, including matching Essentials or tabs in collapsed folders. With no highlight, Return submits the address or search as usual.

## iPhone and iPad Recent Tabs

Shift-Command-U opens Recent Tabs or advances the highlight. Option-Shift-Command-U moves backward. Return opens the highlighted tab and Escape cancels. Control-Tab and Control-Shift-Tab retain native focus navigation. Page Actions → Recent Tabs, the iPadOS Browser menu and Settings → Keyboard Shortcuts expose the switcher and its bindings. A saved custom shortcut retains ownership if it matches a new default. [Current mobile behavior](UI_BEHAVIOR.md#iphone-and-ipad)

## Customization boundary

AvenCore defines stable command IDs and validates overrides. The macOS client supplies its default bindings and aliases. `AvenStore.setShortcut(_:binding:)` changes one command; passing `nil` disables it. `resetShortcut(_:)` restores one default and `resetAllShortcuts()` restores all defaults. Invalid combinations and conflicts throw without changing saved state. A custom binding replaces all aliases for that action. Menus and shortcut tooltips observe changes immediately.

Workspace JSON persists optional `shortcutOverrides`; an absent command inherits its defaults, while a present entry with no binding disables it. Older workspaces load unchanged. Invalid shortcut preferences cannot prevent valid tabs from loading. Known custom assignments take priority over new defaults after an upgrade; unknown action IDs are preserved and ignored. iPhone and iPad use an independent optional `mobileShortcutOverrides` field with the same encoding. Both fields travel in workspace backups. Each platform edits and resolves its own assignments. The Mac preserves mobile-only command entries found in its assignments and leaves them inactive.

Native Settings uses this customization API, and ⌘, opens Aven Settings. Bindable commands without a default key remain available for assignment. Unsupported browser features have no placeholder bindings. The Settings list supports search by category, action, or binding.

[Command definitions](../core/Sources/AvenCore/Shortcuts.swift) · [macOS bindings](../platforms/macos/Sources/AvenKit/Shortcuts.swift) · [Shortcut tests](../platforms/macos/Tests/AvenKitTests/ShortcutTests.swift)
