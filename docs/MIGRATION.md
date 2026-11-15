# Import and workspace restore

## Import from another browser

For file-based import, open **Aven → Import from Another Browser…**, **Settings → Advanced → Workspace data**, or **Advanced → Import from Files…** in onboarding. Choose **Bookmarks**, **History**, **Passwords**, or **Cookies** and select a local export. Bookmarks go into a Space. History, passwords, and cookies go into a profile, so Spaces that use that profile share the imported data. Each category has its own confirmation and result.

Bookmarks accept Netscape HTML, Markdown link exports, and Safari bookmark ZIPs. Only HTTP and HTTPS links without embedded credentials become pins. The importer skips duplicate destinations among the Space's existing pins and within the file. It reuses matching folder names and flattens nested paths into folder names such as `Work › Research`. Imported pins stay unloaded until selected. Markdown headings become folder paths in the chosen Space.

## Import during setup

A fresh workspace opens the setup flow. **Help → Getting Started with Aven…** reopens it. Choose a detected browser for direct import, **Advanced** for file import or backup restore, or **Skip Import** to continue to the tour. [First-run behavior](UI_BEHAVIOR.md#first-run-and-reopening-the-tour)

Direct import supports standard Chromium bookmarks and history from supported Chromium browsers, bookmarks and history from Firefox and Zen, and compatible Firefox and Zen cookies. Safari bookmarks are offered when macOS already allows Aven to read them. Chromium uses the last-used standard profile or Default. Firefox and Zen use the identifiable default or a single standard profile. The flow works locally with normal filesystem permissions. Passwords, encrypted cookies, Markdown Space exports, and custom profile locations use Advanced. [Chromium profile locations](https://chromium.googlesource.com/chromium/src/+/refs/heads/lkgr/docs/mac/flavors_of_chrome.md) · [Mozilla profile files](https://support.mozilla.org/en-US/kb/profiles-where-firefox-stores-user-data) · [Apple Privacy & Security settings](https://support.apple.com/guide/mac-help/mchl211c911f/mac)

## File formats

| Source | Bookmarks and links | History | Passwords | Cookies |
|---|---|---|---|---|
| Markdown link export | Markdown export of Spaces, favorites, pins, folders and open tabs | No public history export integrated | Compatible CSV, when exported separately | Compatible cookie JSON, when available |
| Safari | Bookmark HTML or bookmark ZIP, including Reading List | History JSON from Safari's export ZIP | Password CSV from Safari's export ZIP or Apple's Passwords app | Compatible cookie JSON, when available |
| Firefox and Zen | Bookmark HTML | A copy of `places.sqlite` | Password CSV | A copy of `cookies.sqlite` or compatible cookie JSON |
| Chrome | Bookmark HTML | Chrome History JSON or a copy of the `History` database | Password CSV | Compatible cookie JSON, when available |
| Another browser | Compatible bookmark HTML | Supported portable history format | Compatible CSV | Compatible cookie JSON |

For Safari history and passwords, extract the relevant file from Safari's archive first, then select it in Aven. For database files, quit the source browser before making a copy so the database contains committed changes. Aven opens the copy read-only without adjacent journal files. A cookie JSON export is an array of browser cookie records with domain, name, value, path, host-only, Secure, HttpOnly, and SameSite fields. The importer skips partitioned and container-scoped cookies to preserve their original isolation. The native store skips matching cookies present when the import starts, and Chromium applies its cookie rules and expiry limits. Websites may independently invalidate sessions. Keep password and cookie exports private and dispose of them once you finish. Aven leaves source files in place.

History retains the dates available in the export and skips duplicate URL and timestamp pairs. Chromium's normal history retention applies. Safari history exports expose the latest visit and aggregate count for a URL rather than a full visit timeline. Password CSV goes through Chromium’s sandboxed parser and local password store. Aven keeps the destination passwords on conflicts. Import summaries contain counts without displaying or logging secret values.

On iPhone and iPad, use **Page Actions → Workspace Data → Import History** in regular browsing. Files accepts the history JSON and database copies listed above. The destination starts at the current Space's profile. Preview shows eligible destinations and skipped source entries before you confirm. WebKit's History keeps the latest visit per sanitized URL from the past 90 days. The result includes existing destinations skipped because their saved visit was equally recent or newer. Mobile previews retain up to 32 MiB of normalized destination addresses and titles. Aven shows the file size error before import if the preview exceeds that limit. Imports use the user-selected file and the chosen profile's local History store.

On iPhone and iPad, **Page Actions → Workspace Data → Import Cookies** opens Files for compatible JSON and a copied Firefox or Zen cookie database. Name a new profile and confirm after reviewing the counts. Aven accepts representable cookies with explicit SameSite Lax or Strict. Existing profile cookies stay in their own stores. Private Browsing, encrypted browser stores, and importing directly into an existing mobile profile are outside the mobile workflow.

Payment methods, addresses and other autofill entries, extensions, passkeys, browser-specific settings, live tabs outside portable bookmark exports, and site storage other than compatible cookies are outside this flow. Aven also leaves encrypted cookie databases and Keychain items in the source browser.

## Restore an Aven backup

In **Settings → Advanced → Workspace data**, choose **Restore Aven Backup…** and select an Aven JSON export. The preview lists incoming data and the count of profile IDs that match local profiles. Confirming stages the restore for the next launch, with **Cancel Restore** available until then.

On startup, Aven validates the staged file, copies the latest saved workspace to **Workspace Backups**, then atomically replaces the active workspace. A failed restore preserves the current file. **Show Recovery Backups in Finder** opens the recovery directory. Restored tabs start unloaded and any saved Glance links move to Archived Tabs. Profiles with matching IDs reuse local Chromium data. Automatic community style updates retain the local consent setting. The workspace export does not carry passwords, cookies, or downloaded files.

## Sources and checks

Aven reads local files and browser stores using their public export formats. The direct reader opens Chromium and Gecko databases read-only with committed WAL records available. File imports use bounded reads, an inert bookmark HTML parser, and read-only database copies. The native embedder delegates password parsing and storage, cookie canonicalization, and history insertion to Chromium. [Migration implementation](../Sources/AvenKit/WorkspaceMigration.swift) · [Local browser import](../Sources/AvenKit/LocalBrowserImport.swift) · [Profile data import](../Sources/AvenKit/ProfileDataImport.swift)

Sources consulted 10 November 2026 include the Safari archive schema, Gecko cookie schema, Chrome export documentation, and the pinned Chromium store APIs. Markdown exports can group links by Space. The public Zen welcome page supplied a setup reference. [Safari export schema](https://developer.apple.com/documentation/safariservices/importing-data-exported-from-safari) · [Gecko cookies](https://searchfox.org/firefox-main/source/netwerk/cookie/CookiePersistentStorage.cpp) · [Chrome bookmarks](https://support.google.com/chrome/answer/96816) · [Zen welcome](https://zen-browser.app/welcome/)

The current tests cover duplicate imports, malformed and unsupported input, the local SQLite reader, pending restore cancellation, and recovery copies. [Workspace migration tests](../Tests/AvenKitTests/WorkspaceMigrationTests.swift) · [Profile import tests](../Tests/AvenKitTests/ProfileDataImportTests.swift)
