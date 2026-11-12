# Aven prompts and confirmation inventory

The owner's request on 10 November 2026 asked for a custom Aven prompt for website dialogs and consequential browser actions. The accompanying `codex-clipboard-ebbbde58-2fdf-4809-a0a3-032f085a5902.png` was optional visual inspiration for a centered card over a dimmed window. The card uses Aven’s own icon, system appearance, typography, and button styling. No proprietary implementation or assets were used.

`AvenPrompt.swift` presents an AppKit document-modal sheet with SwiftUI content, a window scrim, and keyboard-accessible actions. Escape dismisses the sheet. Return uses the safe action for destructive or unsaved-work prompts. A website supplies message text and, for `prompt()`, the initial text. The trusted browser chrome displays the requesting frame’s committed origin and renders the supplied text as plain text. The browser returns the chosen response through Chromium’s existing dialog callback. A competing sheet fails closed. [Apple’s AppKit sheet positioning API](https://developer.apple.com/documentation/appkit/nswindowdelegate/window%28_%3Awillpositionsheet%3Ausing%3A%29).

## Uses of the custom prompt

| Action | Confirmation and effect | Entry point |
| --- | --- | --- |
| Website `alert`, `confirm`, and `prompt` | Acknowledge, choose, or enter text. Chromium owns the original request and response. | `PageDialogs` in `aven_engine.mm` |
| Leave or reload a page with unsaved changes | Stay or proceed. Also covers tab, Space, Glance, and application close when Chromium reports an unload handler. | `PageDialogs::RunBeforeUnloadDialog` |
| Quit Aven | **Warn before quitting** is an app-wide macOS preference and defaults to on. The prompt's checkbox controls the same preference as General settings and shows the configured quit shortcut. Return confirms quit, Escape cancels, and Close Current Tab closes the active page through its normal unload checks and keeps Aven running, even for the last tab. The tab action appears only when a current page or tab is available. When a private window is open, the prompt identifies that quitting will clear the session. | `AvenPrompt`, `QuitWarning`, `AvenSettings`, and `AvenWindowController.requestQuit` |
| Delete Space | Removes folders, tabs, pins, and Traffic Control rules targeting that Space. Profile and site data stay. All Space menu and manager entry points share one confirmation. | `AvenView.confirmSpaceDeletion` |
| Clear Archived Tabs | Removes recoverable archive records across profiles. Open tabs and downloaded files stay. | `AvenWindowController.runCommand` |
| Remove Profile | Removes the workspace profile record. The store still rejects profiles referenced by Spaces, Glance windows, or archived tabs. Site data stays on disk. | `ProfileSettings` |
| Reset all shortcuts | Removes all custom keyboard bindings. | `ShortcutSettings` |
| Reset a site’s appearance | Removes saved custom CSS and cleanup choices. Applies to both Appearance settings and the Site Actions popover. | `SiteTransparencyEditor` and `SiteAppearanceControls` |
| Remove a custom search provider | Removes its saved search URL and provider entry. | `SearchProviderSettings` |
| Promote Glance or Quick View across profiles | Confirms the reload in a different cookie and login context. Same-profile promotion keeps the existing page. | `GlanceCoordinator.promote` |

## Other prompt owners

| Area | Treatment |
| --- | --- |
| Camera, microphone, location, and other site permissions | Keep the anchored Site Actions permission bubble and Chromium decisions. |
| Remote debugging authorization | Keep the dedicated approval sheet, with Deny as its default and the current connection checks intact. |
| Clear browsing data, saved credentials, payment methods, site storage, extension installation and removal, dangerous download decisions, external-app prompts from websites, and network authentication | Keep the Chromium-owned UI and its security context, policies, and confirmation rules. A future visual migration would need integration at each owning feature. |
| Certificate errors and inspection | Keep the Chromium warning page and native certificate viewer. |
| File chooser, save and overwrite, print, and macOS permission or credential dialogs | Keep their AppKit or operating-system interfaces. |
| General Aven and Settings errors, Glance and Quick View errors, and profile name entry | Candidates for the same visual style. The existing alerts remain available, including while other sheets are active. |

Routine close and Clear Tabs actions retain archived tabs, and Chromium prompts if there is unsaved page work. Resetting pinned tabs unloads them and restores their saved URLs. Removing a folder keeps the pins, and removing an unloaded pin archives its destination. Replacing a pinned URL or resetting one shortcut is a deliberate single-item edit. Removing a download from the list leaves its completed file on disk, and cancelling an in-progress download is an explicit menu action. Removing a blocking exception restores the profile default. Traffic Control rule removals stay in the draft until Save. These actions do not add a second confirmation.

## Verification

The owner supplied `codex-clipboard-b20e088b-1566-4bc1-a56b-8790dde876c0.png` on 10 November 2026 as a behavioral reference. It showed an in-dialog checkbox and separate cancel, close-tab, and quit actions with Escape and Return hints. Aven uses its existing prompt component and tab-close flow. Legacy workspace values for the quit warning remain ignored because they could contain the old default.

The signed development build passed 162 Swift tests, including sheet placement, overlap rejection, Escape, and scrim removal. A disposable Chromium fixture exercised website alert acknowledgement, confirmation cancellation, default and edited text responses, and both choices on a reload warning. Return cancelled the quit warning in the preview. The final signed build opened the Space deletion card and Escape preserved the Space. The complete Chromium smoke suite and the remaining individual confirmation paths were outside this live pass.

The browser-wide quit setting follow-up passed 164 Swift tests. In the signed app, a fixture with the old workspace value set to off showed the General toggle on by default. Command-Q opened the quit prompt, Escape kept the browser open, and Quit Aven exited cleanly.

The three-action prompt passed 165 Swift tests. In the signed app, the checkbox updated General settings, Escape kept the fixture tab open, Close Current Tab archived the last tab and left Aven running, and Return quit from the empty browser. Private windows, Glance, and pages with unsaved changes were outside this live pass.
