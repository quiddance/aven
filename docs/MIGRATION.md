# Import and workspace restore

## Import from another browser

On macOS, open **Aven → Import from Another Browser…** or **Settings → Advanced → Workspace data → Import Browser Data…** to reopen the browser chooser from setup. This opens only import, without the intro or tour. The chooser shows only supported browsers installed on this Mac, using their system icons. Choose one and Continue to review its available Spaces, extensions and category counts, or use **More Options → Import from Files…** for an export file, including from an uninstalled browser. **Cancel** closes the chooser; after direct import, **Done** closes it and **Back to Import** returns to the summary. The existing full setup flow remains available under Help.

For file-based import, choose **Advanced → Import from Files…** in this chooser or onboarding. Choose **Bookmarks**, **History**, **Passwords**, or **Cookies** and select a local export. Bookmarks go into a Space. History, passwords, and cookies go into a profile, so Spaces that use that profile share the imported data. Each category has its own confirmation and result.

Bookmarks accept Netscape HTML, Markdown link exports, and Safari bookmark ZIPs. Only HTTP and HTTPS links without embedded credentials become pins. The importer skips a repeated address only in the same folder or when both copies are loose pins. It reuses ordinary folders with matching names under the same parent and keeps nested paths intact. Imported pins stay unloaded until selected. Markdown headings become folder paths in the chosen Space.

## Windows bookmarks

Open **Settings → Advanced → Workspace data → Import Browser Data…**.
New workspaces also offer import on the empty first page. Pick one of these
sources, check the profiles you want, then choose **Review**. Expand **Review
Spaces** before you choose **Import**. You can go **Back** to change selections.

- **Bookmark file** accepts local Netscape bookmark HTML, Markdown links
  and Chromium bookmark JSON. Choose the Space and profile to receive the pins.
- **Chromium profile folder** looks for bookmarks in a selected profile or
  the standard Default and Profile N directories inside User Data. Choose
  **Opera profile folder** for Opera’s additional roots. Speed Dial, Pinboards
  and Trash are excluded. Choose **Installed browsers → Find browsers** for
  automatic discovery of Edge, Chrome, Brave, Vivaldi, Opera and Zen.
  Chrome can keep local and account bookmarks in separate files. Aven reads
  both files from the selected profile, even if only one exists. It keeps
  the local version when both files list the same address in the same folder. If one file fails, review the
  readable bookmarks and use **Bookmark file** with a Chrome HTML export
  for the rest. Choosing a single file reads only that file.

- **Zen profile folder** accepts a browser root, Profiles or a single profile.
  Aven tries the clean backup only if the saved session is missing or
  unreadable. If the selection is too large, retry the profile on its own.
  Local container names and separate Essentials preferences are used when
  available. A **Zen session
  export** reads just the chosen JSON or JSONLZ4 file.
- **Arc sidebar export** accepts sidebar JSON and keeps shared profile links.
  **Dia Markdown export** starts with a separate profile per exported Space.
  Export tabs, profiles and groups as Markdown in Dia and select that file.
  Aven cannot read Spaces directly from a Dia folder. Expect host names
  for titles, collapsed groups and separate copies of repeated tabs.
  Archived links, original icons and pin flags are unavailable.
  Aven skips groups called **Pull Requests** or **GitHub Pull Requests**
  and everything inside them. To keep a manually named group, rename its
  heading in a copy of the export and choose that copy before importing.
  To share a new profile, choose the export, then **Choose Dia folder**.
  Pick Dia’s data folder, User Data or a single Default or Profile N folder.
  Under **Profiles for your Spaces**, select the same source for the Spaces
  you want to link. Aven uses profile names only. **Reset profiles** restores
  separate destinations and keeps your pin choices. Changing the selected
  file or folder clears both choices.
  In Settings or setup, expand **Choose tabs to pin** after review to mark
  individual ungrouped tabs. Dia omits pin status from its Markdown export.
  Unchecked entries stay ordinary tabs. Choosing the file again resets choices.
  Supported organization includes Essentials, pins, folder paths, Space
  symbols and tabs where supplied by the format. Passwords, cookies and
  extensions are excluded.

Windows skips saved passwords and cookies. You may need to sign in again.
Existing passwords stay unchanged.

For new Chromium and Opera profiles in Advanced, optionally check **Review
extension links for new profiles**. This reads the extension list from the
preferences of each selected profile included with bookmarks or history.
Expand **Extension links** in review. Check individual items or use
**Select all**. After import, open each new Web Store tab in its destination
profile to check the publisher and permissions. You can decline and return
to the listing later. Importing links does not install or enable extensions,
transfer settings or restore accounts. Setup and bookmark-only destinations
skip extension links.

Close the source browser first. For profile folders, Aven can read matching
site icons and Zen bookmarks. Choose **Include browsing history for new
profiles** to include available visits. Zen history and bookmarks belong to
the default profile. Existing-Space imports add bookmarks only. Check the
summary before saving. History runs after the new Spaces are saved. If
history verification fails, inspect the new profile before repeating the
import. A repeat import creates more profiles with numbered names.

If a file is unavailable, read the warning above the counts and expand
any additional warnings. You can still import other readable data.
For example, an oversized bookmark file can leave history available.
After saving, expand **Results by profile** to compare eligible items with
confirmed saves. Duplicate visits, unsupported bookmarks and skipped
items appear separately. Windows leaves sign-ins in the source browser.

The Windows reader accepts closed, local SQLite databases up to 512 MiB
each with no pending transaction. History review checks up to 100,000
matching visits or 64 MiB of visit text across the selection. Aven checks
profiles in display order, starting with the newest matches in each. A large
history can fill the selection. Review shows where visits were left out.
Use **Back** to review fewer profiles before saving. Repeating the same
profile starts with its newest visits again. Duplicate visits and expired
history may reduce the saved count.

Use local bookmark files and session exports up to 16 MiB each. Network shares, linked or online-only
files are unsupported. Review at most 256 profiles and Spaces and 20,000
tabs or folders at once. If a source is excluded, close the source browser
and retry it separately. New profiles are independent. When importing a
single standard Chromium profile, you can also choose to add its bookmarks
to an existing Space.

Aven adds HTTP and HTTPS links as pins. It counts unsupported links and
duplicates separately. The same address can appear in several folders.
Each folder keeps its first copy, including any pin already there. Matching
folders under the same parent are reused. Nested folders remain separate
levels. New folders start collapsed. Empty Chromium trees show zero pins.
Aven creates no new Space for an empty tree alone.
The source remains unchanged. Import does not open the links or switch
the current Space. Only regular, unprotected Spaces are offered.

## Windows workspace backups

Choose **Settings → Advanced → Workspace data → Export Aven Data…**.
Save **Aven Workspace.json** to a local folder outside Aven’s browser data
directory. Wait for the saved path to appear in Settings.

The JSON contains regular Spaces, tabs, pins, folders, profile settings
and other workspace data. Keep it private because it can include page
addresses. It excludes private Spaces and their profiles, saved passwords,
cookies, navigation trails and window placement. Export leaves the current
workspace open.

Choose **Restore Aven Backup…** and select a local Aven JSON export of up
to 64 MiB. Review the counts, sample Space names and number of profiles
that will reuse browsing data on this device. Choose **Cancel** to leave
everything unchanged, or **Restore on Next Launch** to schedule replacement.
Keep using Aven until the scheduled message appears. **Cancel Restore**
removes the pending backup before restart. If another window changes the
scheduled restore, check the updated status before cancelling again.

Quit and reopen Aven to restore the reviewed data. Aven first saves a
recovery copy of the latest workspace, including changes since scheduling.
If the copy exceeds the 64 MiB restore limit, Aven keeps the workspace
unchanged.
Tabs open unloaded, saved Glances move to Archived Tabs and automatic
site style updates keep this device’s consent. Windows cannot replace a
workspace containing private Spaces or import them from a backup. If the
restore fails, the existing workspace remains active. Cancel the pending
restore or fix the storage problem and restart to retry.

If the current workspace already has a **Workspace Backups** folder,
**Settings → Advanced → Workspace data → Recovery backups → Show in
Explorer** opens it. This folder holds recovery copies. A manual export
goes to the location you chose in the Save dialog. Opening Settings
does not create a folder or a backup.

## Import during setup

A fresh workspace opens the setup flow. **Help → Getting Started with Aven…** reopens it. Choose a detected browser for direct import, **Advanced** for file import or backup restore, or **Skip Import** to continue without migrating data. Only onboarding follows import results (or Skip Import) with blocking, default-browser and search-engine choices before the tour. Standalone migration keeps browser → summary → import → results and leaves browsing preferences alone. [First-run behavior](UI_BEHAVIOR.md#first-run-and-reopening-the-tour)

Direct Arc import now includes Spaces, Favorites, pins, folders and open tabs, plus available standard bookmarks/history and optional saved passwords and persistent cookies. It creates new destination profiles, preserves source profile separation, and keeps existing Aven data. Passwords/cookies require explicit selection and macOS may request Keychain access. Aven retains nested folders and keeps existing path-like names literal. Repeating import creates another copy; unsupported encrypted/scope entries are skipped and partial failures are reported. [Arc import details and checks](ARC_IMPORT.md).

Direct Zen import now preserves current saved Spaces, Essentials, pins, folders and tabs with separate destination profiles for containers; shared history/bookmarks go to the source profile’s new Default destination and cookies are container-filtered. Arc and Chrome also offer individually selected Web Store extension reinstall and optional Storage API settings migration. See [local migration behavior, limits and provenance](BROWSER_IMPORT.md). Other direct imports support Firefox bookmarks/history and compatible Firefox cookies. Safari bookmarks are offered when macOS already allows Aven to read them. Arc and Chrome discover all standard profiles relevant to the selected data. Zen inspects standard profile directories independently; Firefox uses the identifiable default or a single standard profile. The flow works locally with normal filesystem permissions. On macOS, Browse lets you select a moved browser directory or one profile. Use Advanced for other browsers and separate export files. [Chromium profile locations](https://chromium.googlesource.com/chromium/src/+/refs/heads/lkgr/docs/mac/flavors_of_chrome.md) · [Mozilla profile files](https://support.mozilla.org/en-US/kb/profiles-where-firefox-stores-user-data) · [Apple Privacy & Security settings](https://support.apple.com/guide/mac-help/mchl211c911f/mac)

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

Payment methods, addresses and other autofill entries, passkeys, browser-specific settings, live tabs outside supported local layouts or portable bookmark exports, and site storage other than compatible cookies are outside this flow. Extension settings support is limited to the explicit local/sync Storage API option described above. Aven also leaves encrypted cookie databases and Keychain items in the source browser.

## Restore an Aven backup

In **Settings → Advanced → Workspace data**, choose **Restore Aven Backup…** and select an Aven JSON export. The preview lists incoming data and the count of profile IDs that match local profiles. Confirming stages the restore for the next launch, with **Cancel Restore** available until then.

On startup, Aven validates the staged file, copies the latest saved workspace to **Workspace Backups**, then atomically replaces the active workspace. A failed restore preserves the current file. **Show Recovery Backups in Finder** opens the recovery directory. Restored tabs start unloaded and any saved Glance links move to Archived Tabs. Profiles with matching IDs reuse local Chromium data. Automatic community style updates retain the local consent setting. The workspace export does not carry passwords, cookies, or downloaded files.

## Sources and checks

Aven reads local files and browser stores using their public export formats. The direct reader opens Chromium and Gecko databases read-only with committed WAL records available. File imports use bounded reads, an inert bookmark HTML parser, and read-only database copies. The native embedder delegates password parsing and storage, cookie canonicalization, and history insertion to Chromium. [Migration implementation](../platforms/macos/Sources/AvenKit/WorkspaceMigration.swift) · [Local browser import](../platforms/macos/Sources/AvenKit/LocalBrowserImport.swift) · [Profile data import](../platforms/macos/Sources/AvenKit/ProfileDataImport.swift)

Sources consulted 10 November 2026 include the Safari archive schema, Gecko cookie schema, Chrome export documentation, and the pinned Chromium store APIs. Markdown exports can group links by Space. The public Zen welcome page supplied a setup reference. [Safari export schema](https://developer.apple.com/documentation/safariservices/importing-data-exported-from-safari) · [Gecko cookies](https://searchfox.org/firefox-main/source/netwerk/cookie/CookiePersistentStorage.cpp) · [Chrome bookmarks](https://support.google.com/chrome/answer/96816) · [Zen welcome](https://zen-browser.app/welcome/)

The current tests cover duplicate imports, malformed and unsupported input, the local SQLite reader, pending restore cancellation, and recovery copies. [Workspace migration tests](../platforms/macos/Tests/AvenKitTests/WorkspaceMigrationTests.swift) · [Profile import tests](../platforms/macos/Tests/AvenKitTests/ProfileDataImportTests.swift)

## iPhone and iPad

On iPhone and iPad, use **Page Actions → Workspace Data → Import History** in regular browsing. Files accepts the history JSON and database copies described in this guide. The destination starts at the current Space's profile. Preview shows eligible destinations and skipped source entries before you confirm. WebKit's History keeps the latest visit per sanitized URL from the past 90 days. The result includes existing destinations skipped because their saved visit was equally recent or newer. Mobile previews retain up to 32 MiB of normalized destination addresses and titles. Aven shows the file size error before import if the preview exceeds that limit. Imports use the user-selected file and the chosen profile's local History store.

On iPhone and iPad, **Page Actions → Workspace Data → Import Cookies** opens Files for compatible JSON and a copied Firefox or Zen cookie database. Name a new profile and confirm after reviewing the counts. Aven accepts representable cookies with explicit SameSite Lax or Strict. Existing profile cookies stay in their own stores. Private Browsing, encrypted browser stores, and importing directly into an existing mobile profile are outside the mobile workflow.
