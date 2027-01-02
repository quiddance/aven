# Aven 1.1.0

Here’s what changed in this update.

## New features
- Find ad and tracker controls under Aven Armour in setup, Privacy settings and Page Actions.
- Links opened in new tabs and duplicates appear beside their source. A subtle background groups related tabs in the sidebar. Tabs fade in and out as the rows below slide into place.
- Aven now hides matching ad slots as pages load and as new content appears while you scroll.
- Customize Aven’s Dock icon with a tinted Fold mark and a solid or gradient background.
- When others open a shared Folio, Aven shows anonymous animal avatars beside the sharing controls on supported servers.
- Dropped and pasted links now show a loading card in place and preview the rendered page when available.
- Fingerprint protection now limits canvas fingerprinting in pages, frames and dedicated workers.
- Page Actions counts each blocked request once, even when it matches both categories. On Macs with Eidos, Site protection also brings per-site controls to Page Actions and filter list checks to Privacy.
- Aven now refreshes signed ad and tracker lists between browser releases when Automatic Updates is on.
- Fingerprint protection now limits what sites can learn from WebGL, WebGPU and Web Audio.
- Fingerprint protection now limits which installed fonts, languages, display details, speech voices and media devices sites can discover.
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
- Advanced protection in Privacy and Page Actions lets you filter DNS aliases and hide WebGL graphics card details across regular and private windows.
- Nest pinned folders, move whole branches and find pins by folder path. Collapsing a branch keeps its open pins in reach.
- Aven automatically offers Apple passkeys on supported sites when the signed Mac app has Apple’s approval.
- On Macs without Secure Enclave, you can now create an encrypted Private Space with a password and recovery key.
- Share Essentials across Spaces from Settings while keeping each Space’s browsing profile and previews separate.
- Apply custom CSS on opaque sites and preview elements to hide before saving a site rule.
- With tracker blocking on, Aven removes common click identifiers from eligible links and skips some tracking redirects. If a page breaks, go to Page Actions → Site protection → Site not working? and open the original link.
- In Settings → Privacy → Site protection, you can add German and Italian ad filters or block cookie banners. Hiding a banner leaves the consent decision to you.
- Send a bug report or suggestion from the sidebar, Help or About without a GitHub account. You choose whether to publish it publicly.
- Choose Chinese, Dutch, Portuguese and Spanish filters alongside German and Italian lists in Privacy. Blocking cookie banners now restores scrolling on pages with common consent locks.
- Manage third-party cookies, JavaScript and HTTPS upgrades in Privacy. Open Site controls in Page Actions to customize a site or forget its cookies and storage when its last page closes.
- Open Site protection in Page Actions to see what Aven blocked, adjust site controls or try a temporary fix without leaving the page.
- Open Blocked requests to see which sites were blocked and how many elements were hidden. Site not working? lets you show hidden elements or allow ads for one reload without saving an exception.

## Fixes
- Aven now includes the Apache License 2.0 for its own code alongside separate notices for third-party components.
- Aven Armour now has its own icon in setup, Privacy settings and Page Actions.
- Sites can start multiple downloads automatically by default, and you can choose Allow, Ask or Block in Site settings.
- Bookmark imports keep the same link in different folders and show zero pins for empty Chromium bookmark files.
- New search providers require a search term in the URL path or query. Delayed history results keep the selected suggestion, and removing a provider clears its badge.
- Open Folios now check for approval requests as soon as the sharing service signals a new visitor request.
- Copying invitations and approving visitors in shared Folios is faster.
- Shared Folio titles now line up with their document icons when no approval is pending.
- Dragging a link into a Folio no longer saves a screenshot of the page that contained the link.
- Folios now share browser-readable previews of TIFF and HEIC images while keeping the originals on your Mac.
- Aven now imports Chrome account bookmarks alongside local bookmarks and tells you when either file couldn’t be read.
- You can now choose which imported Dia Spaces share a profile. Each Space starts with its own profile.
- HBO Max can open its sign-in page and return to the player in the same WebKit tab.
- You can choose a browser’s data folder or a single profile when Aven can’t find your data. Aven also explains how to retry an empty import.
- On Intel Macs, video calls can use Apple’s software H.264 encoder when hardware encoding is unavailable.
- Ordinary links that request a new tab now stay in Quick View, so you can go Back without leaving the preview.
- Open in Split now moves a Quick View preview beside its source tab without reloading the page.
- The command bar now hides Account when the option is missing from Settings, so you won’t open an empty pane.
- Clearing archived tabs preserves locked profiles. If the archive changes while you are deciding, Aven asks you to try again.
- The Folio export menu now uses a download icon so it’s easier to distinguish from Share.
- Moving the pointer off a Folio canvas no longer crashes Aven.
- Aven starts loading the selected tab sooner, does less work when idle and releases unused graphics memory while keeping recent tabs ready.
- Aven does less work when revealing the sidebar, scrolling through pins and switching between busy Spaces.
- Site protection in Privacy settings now uses more compact rows and the same controls as Page Actions.
- Manage Spaces fills the window again when the sidebar is hidden.
- Fullscreen videos keep playing with visible controls, and Escape returns you to the page.
- Muted videos and videos in detected ad frames no longer trigger Picture in Picture or sidebar controls.
- Media reports unreadable folders and explains which scan limits affected the results.
- Switching tabs or Spaces during a meeting could leave the Picture in Picture window blank.
- Escape dismisses a link preview without moving focus. A canceled Shift-click can no longer open a replacement preview in Quick View.
- Remote debugging now requires fresh consent after a policy restriction and rejects expired approval requests.

## Security
- Updated the content blocker’s JSON library to include security fixes.
- The updater and VPN helper include security fixes from the Go runtime and system libraries.
