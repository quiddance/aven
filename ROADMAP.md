# Aven roadmap

All six platforms are equally important to Aven. We plan to launch on macOS first, followed by Windows, then Linux. iOS and Android share the next release phase, followed by iPadOS.

These are proposed milestones. For what each client already implements, see [Features by platform](README.md#features-by-platform).

## macOS

**Prepare for the first macOS release.** Focus on browser migration, reliable updates and accessibility.

- Test the full move from another browser, from importing data to reopening the right tabs in each profile after a restart.
- Verify that updating Aven preserves the workspace, including when an update fails or the user cancels a restart.
- Check keyboard and VoiceOver navigation through the sidebar, Quick View and Split View, especially when a page moves between windows.

## Windows

**Add workspace migration and improve multi-window browsing.** The WinUI client already has Spaces, Split View, Quick View and Glance.

- Add workspace import, backup and recovery so people can move to Windows without rebuilding their Spaces.
- Bring Reader, Live Folders and Dynamic Essentials to the Windows interface.
- Verify that keyboard focus, tab placement and unsaved changes survive moves between windows on ARM64 and x64.

## Linux

**Complete the everyday browsing tools in the Chromium client.** The sidebar, command bar, Split View, downloads and archived tabs are in place.

- Add temporary private windows and ad and tracker blocking with per-site exceptions.
- Bring Quick View and Glance to the main client so people can follow links without leaving their current tab.
- Check window placement, keyboard focus and drag and drop on Wayland and X11.

## iOS

**Bring the existing iPhone app up to date with the shared browser core.** The WebKit app already has a tab drawer, Spaces and a command bar.

- Preserve saved tabs, folders and profile assignments when moving to the current workspace format.
- Test one-handed navigation between the drawer, search results and the current page, including after the app returns from the background.

## Android

**Build the first Android client.** The repository has a place for Android, but no app target yet.

- Connect a page renderer to the shared core and open a URL or search from the command bar.
- Add a tab switcher, Spaces and profiles. Restore the selected Space and tab after Android closes the app.
- Add pins, folders and Essentials so the same organization works on both phone platforms.

## iPadOS

**Make the most of larger and resizable windows.** The iPad app shares the iPhone code and already switches between a docked sidebar and a drawer.

- Preserve the active split pane, scroll position and selection as the window narrows or the device rotates.
- Check that people can move tabs, open folders and return focus to a page using touch, a pointer or a hardware keyboard.
