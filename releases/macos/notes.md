# Aven 1.1.0

Here’s what changed in this update.

## New features
- Links opened in new tabs and duplicates appear beside their source. A subtle background groups related tabs in the sidebar. Tabs fade in and out as the rows below slide into place.
- See which tabs use your camera or microphone in the sidebar, switch to a tab or stop its capture.
- When you select saved passwords or cookies protected by Keychain, Aven explains why macOS may ask for access and lets you import the rest without them.
- Use History and Page Actions → Autofill across regular browsing and playback tabs without separate setup. Allow saved login and card lookups once or remember approval on this Mac. Turn sharing off in Autofill settings. Filling still requires authentication. When saving a new login or card in Settings, you can also create a built-in suggestion. Confirmed removals retry as you browse.
- Save custom JavaScript for an HTTPS site and choose whether it runs in the selected tab until Aven quits.
- Open Video playback in Page Actions to switch between Chromium for regular browsing and WebKit for protected video. This works on tabs, pins and Essentials. Suggestions appear only on likely player pages at known streaming sites. Ordinary feed videos stay quiet. Some sites may still require a separate sign-in.
- Copy Clean Link removes common tracking parameters with Shift-Command-C. Choose Copy Exact URL from Edit to keep the complete address.
- Choose which tabs to pin when importing a Dia Markdown export.
- Downloads opens beside the current page. Select a file and press Space for Quick View, or drag a completed download to a webpage, Finder or another app.
- Extensions can open a side panel from a user action and close it again on the active page.
- Open supported extension side panels from the toolbar and resize them alongside the current page.
- Duplicate a Folio privately, move it to Trash and restore it from the Library.
- Capture a full web page from the Developer Mode toolbar and copy the PNG, save it or add it to your Library.
- Nest pinned folders, move whole branches and find pins by folder path. Collapsing a branch keeps its open pins in reach.
- Aven automatically offers Apple passkeys on supported sites when the signed Mac app has Apple’s approval.
- On Macs without Secure Enclave, you can now create an encrypted Private Space with a password and recovery key.
- Share Essentials across Spaces from Settings while keeping each Space’s browsing profile and previews separate.
- Apply custom CSS on opaque sites and preview elements to hide before saving a site rule.

## Fixes
- Sites can start multiple downloads automatically by default, and you can choose Allow, Ask or Block in Site settings.
- Aven now imports Chrome account bookmarks alongside local bookmarks and tells you when either file couldn’t be read.
- You can now choose which imported Dia Spaces share a profile. Each Space starts with its own profile.
- You can choose a browser’s data folder or a single profile when Aven can’t find your data. Aven also explains how to retry an empty import.
- On Intel Macs, video calls can use Apple’s software H.264 encoder when hardware encoding is unavailable.
- Ordinary links that request a new tab now stay in Quick View, so you can go Back without leaving the preview.
- Open in Split now moves a Quick View preview beside its source tab without reloading the page.
- Clearing archived tabs preserves locked profiles. If the archive changes while you are deciding, Aven asks you to try again.
- Aven starts loading the selected tab sooner, does less work when idle and releases unused graphics memory while keeping recent tabs ready.
- Aven does less work when revealing the sidebar, scrolling through pins and switching between busy Spaces.
- Manage Spaces fills the window again when the sidebar is hidden.
