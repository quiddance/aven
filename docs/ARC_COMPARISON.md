# Arc vs. Aven

Find familiar Arc features in the macOS development version of Aven. The tables include features from earlier versions of Arc for Mac, so you can look up tools you used before switching.

[Import from Arc](https://github.com/quiddance/aven/blob/61b2fba3cbcbc3bf57b77f396e6a4c3be73e3ca7/docs/ARC_IMPORT.md) · [Keyboard shortcuts](SHORTCUTS.md) · [Aven on other platforms](../README.md#features-by-platform)

## Familiar features with new names

| Arc | Aven | How it works in Aven |
| --- | --- | --- |
| [Favorites][arc] | Essentials | Each Space has its own grid of up to 12 sites. On import, each Space gets its profile’s Favorites. Extras become regular pins. |
| [Peek][arc] | Quick View | Shift-click a link to open it over the current page. Dismiss it to return or open it as a tab. |
| [Little Arc][arc23] | Glance | Open a small browser window with ⌥⌘N or send links from other apps to it. Move the page into a Space when you want to keep it. |
| Little Arc auto-archive | Archive inactive Glance windows | Set a separate timer for inactive Glance windows in Settings → Links. |
| [Air Traffic Control][arc] | Traffic Control | Route external links to Spaces by host, URL prefix, exact URL or text in the URL. The first match wins. Rules can’t match the app that sent the link. |
| [Today Tabs][arc24] | Tabs | Unpinned tabs sit below the pins in each Space. Each profile has its own auto-archive setting. |
| Tab Switcher | Recent Tab Switcher | Hold Control and press Tab to cycle through recent tabs. Release Control to switch. |
| Space Manager | Manage Spaces | View Spaces side by side, reorder them and move tabs between them. |
| [Site Search][arc23] | Command bar search providers | Add a site’s search URL to a profile. Type the provider name and press Tab to search it. |
| [Previews][arc23] | [Dynamic Essentials](https://github.com/quiddance/aven/blob/61b2fba3cbcbc3bf57b77f396e6a4c3be73e3ca7/docs/DYNAMIC_ESSENTIALS.md) | Preview unread mail, recent files, music or work updates from supported sites in Essentials. |
| [Live Calendars][arc24] | Dynamic Essentials | Preview upcoming events from Google Calendar or Outlook Calendar and open meeting links. |
| Mini Player | Media Controls | Control playback from the sidebar and jump back to the tab playing audio. |
| Incognito Window | Private Window | Open a temporary browsing session with ⇧⌘N. A lockable Private Space is a separate, persistent workspace. |

## Sidebar, Spaces and tabs

| Arc | Aven | How it works in Aven |
| --- | --- | --- |
| Sidebar | Sidebar | Dock it on either side, resize it, hide it with ⌘S or reveal it from the window edge. |
| Spaces | Spaces | Switch between separate sets of tabs, pins and folders. Each Space remembers its selected tab. |
| [Profiles][arc22] | Profiles | Spaces can share a profile or use separate profiles for cookies, sign-ins and history. |
| Space Themes | Edit Space → Theme | Choose a solid color or gradient, light or dark appearance, opacity and grain. |
| Space Icons | Change Space Icon | Give each Space its own icon in the sidebar and space switcher. |
| Pinned Tabs | Pins | Pin or unpin a tab with ⌘D. The saved address stays available after navigating elsewhere. |
| Back to Pinned URL | Reset to Original URL | Return to the saved page. Use **Replace Pinned URL with Current** to change the saved address. |
| Tab names and icons | Rename / Change Icon | Give a tab a custom name or icon from its context menu. |
| Folders | Folders | Group pins into collapsible folders with custom icons. Aven uses one level, so a nested folder imports with its path as its name, like **Work › Research**. |
| [Folder Previews][arc23] | Folder preview | Hover over a folder and search its tabs by title or URL. |
| [GitHub Live Folders][arc24] | [Live Folders](https://github.com/quiddance/aven/blob/61b2fba3cbcbc3bf57b77f396e6a4c3be73e3ca7/docs/LIVE_FOLDERS.md) | Follow pull requests and review requests. Aven also supports GitLab, Linear, Jira and feeds. Set up connections again after import. |
| Multi-select | Tab selection | Shift-click a range or Command-click individual tabs, then move or close them together. |
| Clear | Clear Unpinned Tabs | Press ⇧⌘K to clear eligible tabs in the current Space. Tabs playing audio stay open. |
| Auto Archive | Auto-Archive | Set how long inactive tabs stay open in profile settings. Pins and the selected tab stay open. |
| Archive | Archived Tabs | Search closed tabs in the Library and restore one by clicking it. Use ⇧⌘T to reopen the last closed tab. |
| Session restoration | Restore browsing windows | Choose whether to reopen your windows when Aven starts. |

## Navigation, windows and links

| Arc | Aven | How it works in Aven |
| --- | --- | --- |
| [Command Bar][arc] | Command bar | Press ⌘T to search or open a new tab, or ⌘L to edit the current address. Results include open tabs, history, closed tabs and search suggestions. |
| [Arc Actions][arc22] | Menus and keyboard shortcuts | Use the menus or assign shortcuts to browser commands. The command bar doesn’t search the full command list. |
| Toolbar / Show Full URL | Sidebar and address bar | Turn on **Show full URL in the address bar** in Settings → General. Navigation controls stay in the sidebar. |
| Split View | Split View | Show up to four pages in one tab group. Resize panes, change the layout or unsplit a pane. |
| Drag to Split | Split View | Drag a tab onto a page to choose where it joins the split. |
| [Tab Handoff][arc23] | Show in New Window | Detach a tab or drag it to another compatible window. A detached tab belongs to the window that displays it. |
| Links from pinned tabs | Quick View | Choose whether links that request a new tab or window from a pin open in Quick View. |
| Paste and Go | Paste as New Tab | Press ⌥⌘V to open a copied address in a new tab. |
| Copy URL | Copy Current URL | ⇧⌘C copies the current address, including its query parameters. |
| Copy URL as Markdown | Copy URL as Markdown | ⇧⌥⌘C copies a Markdown link using the tab title. |
| Share Page | Share Page | Send a page through the macOS share menu. |
| [Share Quote][arc23] | Copy URL as Quote | Aven copies the page title and URL as text. It doesn’t create an image or a link to a selected passage. |
| [Shared Collections][arc23] | Share Space → Copy Web Links | Copy a Space’s titles and links as text. Aven doesn’t host shareable collections of folders, splits or tabs. |

## Websites, media and settings

| Arc | Aven | How it works in Aven |
| --- | --- | --- |
| Site Control Center | Page actions | Inspect the connection, adjust zoom, manage content blocking or open **Site Settings** for permissions. |
| [Boosts][arc23] | Site Transparency / Custom CSS | Apply site styles, use available cleanup options or write CSS. Aven has no JavaScript Boost editor or Boost gallery. |
| [Ad blocking with uBlock Origin][arcblock] | [Content blocking](SITE_FEATURES.md#content-blocking) | Aven blocks ads and trackers by default. Allow either category per site. |
| Chrome extensions | Extensions | Manage Chromium extensions per profile and pin up to three extension buttons. |
| Passwords and autofill | Passwords & Autofill | Manage saved logins, addresses and payment methods for each profile. |
| Translate Page | Reader Mode → Translate | On macOS 15 or later, translation applies to the article text extracted by Reader. |
| Library | Library | Browse downloads, media and archived tabs. |
| Downloads | Downloads | Preview recent downloads from the sidebar or search and filter them in the Library. |
| Media | [Media](https://github.com/quiddance/aven/blob/61b2fba3cbcbc3bf57b77f396e6a4c3be73e3ca7/docs/MEDIA_PANEL.md) | Browse local media and recent clipboard items. |
| Picture-in-Picture | Picture in Picture | Float a supported video while browsing another tab. |
| [Google Meet Picture-in-Picture][arc24] | [Float Meeting](https://github.com/quiddance/aven/blob/61b2fba3cbcbc3bf57b77f396e6a4c3be73e3ca7/docs/MEETING_PIP.md) | The meeting site supplies the floating window and its controls. Availability depends on the site. |
| Developer Mode | Developer Mode | Press ⌃D to show the developer toolbar for the page. |
| Developer Tools | Developer Tools | Open Chromium DevTools, the JavaScript console or the element inspector. |
| Capture | Capture Visible Area / Capture a Region | Capture the viewport, draw a rectangle or select an element. Full-page capture is unavailable. |
| [Portrait Mode][arc23] | Screenshot Preview | Add a colored backdrop or desktop wallpaper, then copy, save or add the screenshot to the Library. |
| Shortcuts | Shortcuts | Search for commands, change key bindings or disable a shortcut. |
| App Icon | Dock Icon | Choose an alternate icon for Aven in the Dock. |
| Import From Another Browser | Import Browser Data | Import supported browser data during setup or later from Settings. See [what transfers from Arc](https://github.com/quiddance/aven/blob/61b2fba3cbcbc3bf57b77f396e6a4c3be73e3ca7/docs/ARC_IMPORT.md). |

## Features without a direct equivalent

| Arc | Aven | What to expect |
| --- | --- | --- |
| Arc account | No account required | Aven stores the workspace locally. |
| [Arc Sync][arc24] | No cross-device sync | Export and restore a workspace backup manually. Changes don’t sync between devices. |
| Easels | No built-in canvas | Aven can save screenshots and links, but it has no collaborative canvas. |
| Arc Notes | No built-in notes editor | Keep existing notes separately from your browser workspace. |
| [Arc Max][arc] — Ask on Page | Find | ⌘F finds matching text. Aven has no built-in assistant to answer questions about a page. |
| Arc Max — 5-Second Previews | Preview links on hover | Aven shows the linked page itself without generating a summary. |
| Arc Max — Tidy Tabs, Tidy Tab Titles and Tidy Downloads | Manual organization | Aven doesn’t use AI to group tabs or rename tabs and downloads. |
| Arc Max — Instant Links and ChatGPT in the Command Bar | No built-in equivalent | The command bar uses your search providers. |

[arc]: https://resources.arc.net/hc/en-us/articles/44413577819159-Arc-Sunset-Frequently-Asked-Questions
[arc22]: https://resources.arc.net/hc/en-us/articles/20498417809815-Arc-for-macOS-2022-Release-Notes
[arc23]: https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes
[arc24]: https://resources.arc.net/hc/en-us/articles/20498293324823-Arc-for-macOS-2024-2026-Release-Notes
[arcblock]: https://resources.arc.net/hc/en-us/articles/19335714372759-Troubleshoot-or-Report-a-Problem-in-Arc

<!-- 12 December 2026. Arc names and behaviors come from the linked public Help Center articles, including historical features. Aven macOS source at 61b2fba3, primarily platforms/macos/Sources/AvenUI, AvenKit and core/Sources/AvenCore. Reviewed client code only. -->
