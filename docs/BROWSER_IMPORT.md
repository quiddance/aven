# Local browser migration additions

## Behavior

On macOS, the existing onboarding and standalone import chooser read current Zen saved layouts and Dia's Markdown organization export, and offer Chrome Web Store extension migration from Arc, Chrome and Dia. Imports append new profiles and Spaces, preserve existing Aven data and selection, and leave imported pages unloaded. Repeating an import creates another copy. Source files are never edited.

### Chrome bookmarks

On macOS the Chrome picker recognizes a selected profile or a data directory containing standard profiles. Aven reads the local `Bookmarks` and account `AccountBookmarks` files on disk, in that order, under a single Bookmarks choice. No network sign-in or account lookup is involved. The scan captures file paths within the selected scope. Import reads those paths again, so counts can change if Chrome writes between review and import. Re-scan to discover newly added files.

Each file has the existing 16 MiB and 20,000 entry limits. A missing sibling is normal. A valid empty folder contributes zero items. A malformed, oversized, linked or inaccessible file cannot suppress a readable sibling. For missing data, export the bookmarks as HTML in Chrome and choose **More Options → Import from Files**. Aven keeps a pin for each different folder path containing the same address. For matching paths and addresses, an existing pin wins, then the local copy, then the account copy.

Provenance, 26 December 2026. The maintainer requested the import comparison and subsequent fixes. A synthetic two-file probe against Aven 41f2e135 reproduced the missing account tree. [Crest release notes](https://crestbrowser.com/releases/mac/) document account bookmark support. Aven uses its own Chromium bookmark reader, folder planner and profile discovery. See [shared tests](../core/Tests/AvenCoreTests/ChromeBookmarkTests.swift) and [macOS tests](../platforms/macos/Tests/AvenKitTests/ChromeBookmarkImportTests.swift). Verification uses synthetic data. Windows and Linux client work remains open under QUI-327 and QUI-328.

### Dia

Choose Dia in the source picker. Standard profiles under `Application Support/Dia/User Data` provide available bookmarks, history, saved passwords, cookies and extension metadata. To include browsing organization, use Dia Settings → Advanced → Export Data, then **Choose Dia Export…** in Aven. The file is optional; cancelling the picker leaves the current choice unchanged. Invalid, unreadable, oversized or symlinked exports do not disable unrelated readable categories. Source changes clear the export choice, and stale detection results cannot replace a newer selection.

The independently authored parser reads the user-facing export observed in Dia **1.58.2 (91529)**: first-level headings identify visual profiles; Favorites and Tabs are second-level sections; deeper headings identify groups, and list items contain bare URLs. Profiles become Spaces, Favorites become Essentials up to Aven's limit (overflow remains pinned), groups become collapsed pinned folders, and ungrouped URLs default to ordinary tabs. Empty groups and source order survive. Nested groups become subfolders. URLs retain their complete queries and parentheses. Internal/local URLs and embedded credentials are excluded. Bounds are 16 MiB, 256 profiles, 20,000 folders/links and 4,096-byte folder paths.

The observed Dia export does not include tab titles, Space icons, ordinary pin flags, folder expansion state, or website-data directory identities. Titles therefore use hosts, and the result does not claim to reconstruct those missing fields. Groups named **Pull Requests** or **GitHub Pull Requests**, including their descendants, are conservatively omitted to honor the no-source-live-folder requirement. The export cannot distinguish a manually named group with one of those names; that group is also omitted. Other live-group types cannot be identified reliably from this format alone.

On macOS, expand **Choose tabs to pin** under **Spaces & tabs** during review. Choose any ungrouped entries to import as pins in their own Spaces. Repeated addresses are separate choices in file order. Aven hides query strings and fragments in this list and keeps them in the saved addresses. **Profiles for your Spaces** reflects the counts immediately. Back preserves choices for the same scan. Choosing another file or browser clears them. Only **Import Data** with **Spaces & tabs** selected applies the choices.

Under **Profiles for your Spaces**, each exported Space starts with a separate new Aven profile. Choose a Dia profile for a Space to associate it with that profile’s selected data. Choose the same profile for several Spaces to share it. **Reset** clears all links and keeps pin choices. Only scanned profiles are available. Without a data folder, continue with separate profiles or go Back to choose one. Each unlinked profile with selected data gets its own new Space. Aven checks the 256 destination profile limit before importing.

[QUI-308](https://linear.app/quiddance/issue/QUI-308), 26 December 2026. The previously observed Dia 1.58.2 installation had four visual profiles sharing one store. A synthetic import with only one of two folders selected showed why a single visible folder cannot establish ownership. [AvenCore](../core/Sources/AvenCore/DiaProfileReview.swift) validates explicit choices against this scan. [The macOS coordinator](../platforms/macos/Sources/AvenKit/ArcBrowserImport.swift) applies them before pin choices. [UI behavior and verification](UI_BEHAVIOR.md) covers review, reset and accessibility.

Passwords and cookies remain opt-in. The existing standard Chromium macOS v10 reader uses **Dia Safe Storage**, rather than Arc's Keychain service. It requests the secret only when applying selected sign-ins; preview reads neither credential values nor the Keychain. The local check verified service metadata and v10 cookie prefixes/counts without reading a saved secret or decrypting credentials. An open Dia Login Data database was locked during the read-only metadata check, so real credential import while Dia is running is not established; quit the source before importing. Unsupported encryption and failed Keychain access retain per-category failures instead of changing the source. Extension installation/settings retain the normal permission, identity, isolation and opt-in rules below.

Verification: `DiaMarkdownImportTests` covers format boundaries, ordering, groups, URL filtering, reserved groups and Essentials overflow. `DiaBrowserImportTests` covers additive shared-profile application, extension routing, conservative multi-store handling, bad/symlinked exports and an explicitly enabled read-only preview of the real export. `BrowserImportReviewTests` renders Dia notices at normal/narrow widths; `OnboardingTests` covers Dia detection and the shared chooser. Logs, count-only local receipts and native renders are under `.local/dia-import/`. The November export was stored outside this checkout and was unavailable for the December follow-up. Fixtures contain only synthetic URLs.

Pin review follow-up, 25 December 2026 · [QUI-251](https://linear.app/quiddance/issue/QUI-251) and the 26 November observations of Dia 1.58.2 (91529) recorded below and in Aven’s local Dia import provenance receipt. We have no evidence of an explicit pin marker in that export. The parser remains unchanged. AvenCore’s `DiaPinReview` identifies eligible entries by their temporary tab IDs and sets the saved pin destinations before profile and tab IDs are remapped. `DiaPinReviewTests`, `DiaBrowserImportTests` and `BrowserImportReviewTests` cover duplicates, nested groups, overflow, stale selections, counts, workspace reload and offscreen layout. Newer Dia exports and live keyboard and screen-reader interaction remain unverified.

### Zen

All ordinary directories under `Application Support/zen/Profiles` are inspected independently. Standard `profiles.ini` names label their destination profiles. Symlinked profiles/files are rejected. Current `zen-sessions.jsonlz4` is preferred; a readable `zen-sessions-backup/clean.jsonlz4` is the fallback. Aven does not combine generations. Missing/invalid layouts show a recovery note while standard bookmarks/history/cookies remain available. Older `zen.sqlite` organization layouts, automatic discovery of absolute profile paths, unsynced/private windows outside the saved sidebar, and arbitrary recovery snapshots are not imported by this version.

Saved workspaces become Spaces in source order. Essentials, pins, ordinary tabs, current entries and original pinned URLs are retained. Essentials shared across workspaces retain their source container identity; the separate-Essentials preference is honored. Folder order, empty folders and explicit collapse state survive; unknown collapse state defaults to collapsed. Nested folders retain their parent relationships. macOS keeps split children as individual tabs. See [Windows split conversion](#windows-split-views-and-archived-links). Live folders and their children are omitted. Local/internal URLs, private pages, Glances and placeholder tabs are omitted. Source artwork, themes, extensions, web form input and session storage are not copied.

Each source profile/container gets a fresh Aven profile. A Space uses its source default container; a tab from another container carries an explicit profile override. Container cookies are queried separately, accepting only an empty origin-attribute string for the default container or exactly `^userContextId=N` for a named container. Other origin attributes and partitioned cookies are excluded. Shared Gecko history/bookmarks import once into that source profile's new Default destination, rather than being silently duplicated across containers. Saved passwords use the existing CSV import under Advanced. Cookies remain opt-in.

JSONLZ4 decoding is independently authored and limited to 16 MiB input and 64 MiB output, with strict literal/match bounds and offset validation. Organization limits include 256 Spaces/profiles, 20,000 tabs/folders and 32 folder levels. Only bounded HTTP(S) URLs without embedded credentials are accepted.

### Opera, Vivaldi and Brave

These sources use the standard Chromium profile importer, including bookmarks, history, optional saved passwords/cookies, eligible Chrome Web Store extensions/settings, and cached favicons. Chrome’s direct import now exposes the same supported passwords/cookies. Stable profile locations are under `Application Support/com.operasoftware.Opera`, `Vivaldi`, and `BraveSoftware/Brave-Browser`. Opera’s root profile and ordinary subprofiles are separate destinations; Vivaldi/Brave use standard Default/Profile N directories. Guest/System/linked profiles are excluded. Existing Aven data and selection remain unchanged, source files stay read-only, and pages remain unloaded.

Credential confirmation names **Opera Safe Storage**, **Vivaldi Safe Storage**, **Brave Safe Storage**, or **Chrome Safe Storage**; only the selected browser’s service is requested. Current v10 reader/version checks and category failures remain, without trying another browser’s key. Non-Google extension update endpoints are unavailable even when source metadata claims Web Store origin. Opera Add-ons/private store packages are not copied or installed through the Chrome Web Store. Vendor Workspaces/tab stacks/open sessions/themes/Speed Dial placement and other proprietary features are outside this standard-store importer. See [UI behavior](UI_BEHAVIOR.md#additional-chromium-sources) for controls and capability boundaries.

On case-insensitive volumes, the importer accepts capitalization differences in configured folders, standard Chromium profile directories and discovery files while rejecting symbolic links. Aven uses the standard spelling for lookup and keeps the spelling returned by the filesystem. On case-sensitive volumes automatic discovery ignores differently named siblings. Browse can select a valid alternate directory explicitly. If no category is available, the chooser explains the discovery failure and lets the user retry or import an export file. Opera also imports ordinary user and unsorted bookmarks. An empty bookmark tree counts as zero imported pins. Trash, Speed Dial and Pinboards are excluded. See [the macOS behavior and test notes](UI_BEHAVIOR.md#additional-chromium-sources).

### Chromium extensions

Arc, Chrome, Dia, Opera, Vivaldi and Brave discover standard source profiles independently. Chrome and Dia bookmarks/history use the same new-profile import path as Arc. Only preference metadata is inspected for extension inventory; source executable packages and artwork are not copied or run. Component extensions/apps/themes are omitted. Non-store, unpacked and externally managed entries are shown as unavailable. Extensions are unchecked initially; selecting the category reveals individual choices grouped by source profile. Unavailable entries cannot be selected. Import without any selected extension is disabled when Extensions is the only selected category.

Each chosen eligible ID is reinstalled through Chromium's normal Web Store metadata, permission prompt and verified package installation. This obtains the current available version, not necessarily the source version. Users approve or cancel each installation; extra Chromium post-install UI is suppressed. A native profile keep-alive holds the destination through the asynchronous job. A source-disabled extension ends disabled in Aven. Source disable reasons, enterprise policy and Chromium's internal extension state are not transplanted. If an ID is already installed in a destination, its data is preserved and the entry reports an issue.

**Copy extension settings** is a separate, initially off option. Its caption explains sensitive tokens/private data and asks the user to quit the source. Only `chrome.storage.local` and `chrome.storage.sync` are transferred. The importer holds a read lock against each source database's writer lock, takes a bounded, independent 0700/0600 temporary copy and rejects symlinks/unexpected filenames. Lock files are opened without blocking and must be regular files, so a malformed pipe/device cannot stall detection. Limits are 256 files per store and 64 MiB copied across both stores. Raw LevelDB reading occurs only on the disposable copy, without repair; bad JSON/checksums fail that extension. Values are written through Chromium's Storage API backend, keyed to the same extension ID and destination profile. A metadata-only identity object is never registered or executed; it permits the bounded importer to restore stores that used unlimited storage. Staging finishes before installation, so initial extension execution sees the imported values. Failed/cancelled installation deletes staged storage when the ID has not become installed. Temporary snapshots are removed after completion.

Other extension IndexedDB, DOM localStorage, CacheStorage, filesystems, `storage.session`, managed storage, browser cookies, Google identity grants, device keys and native companion registrations are not transferred. Copying Storage API values does not promise sign-in continuity; an extension may also migrate or replace its own settings on first launch. Results name each extension, distinguish failed installation from success, count copied settings when requested, and explain reauthentication/companion setup. They never show setting values.

## Favicons and Space icons

Direct Arc/Chrome/Dia/Zen imports enrich new organization and bookmark records with available profile-local cached raster favicons, without visiting pages or fetching images. The existing tab favicon field preserves them for unloaded tabs, pins and Essentials and through restart. Exact URLs and effective source/destination profiles must match; existing Aven records are unchanged. Missing or unsupported caches use the normal placeholder. Idle exclusive locks may use a bounded, stable, integrity-checked private snapshot with no pending journal/WAL; actively changing caches are skipped, and temporary copies are removed. Source image bounds, the 8 MiB per-job budget, SVG-only/file-only limitations and fallback behavior are in [UI behavior](UI_BEHAVIOR.md#imported-website-and-space-icons).

A shared palette of 84 Phosphor presets supplies Arc named-icon and Zen resource-name mappings while preserving current/legacy emoji. These are semantic aliases, without copying source icon artwork. The native Space editors share generated lists; the Mac grid scrolls inside a compact viewport and reveals its current selection on entry. Dia’s inspected Markdown export has no Space icon metadata, so Aven does not infer those icons from names or other source browsers.

## Wizard setup and credential approval

Standalone Mac migration uses browser → summary → optional encrypted data review → import progress → results, leaving browsing preferences unchanged. Full onboarding runs that import sequence first, then blocking → default browser → search, followed by the tour. Skip Import goes directly to these onboarding-only choices. Blocking starts from the current global choices and retains site exceptions. The offline text picker initially selects DuckDuckGo. Draft blocking/search choices save only through Save and Continue on the search screen, for the original onboarding profile and exact profiles created during its imports; unrelated profiles stay unchanged. The explicit default-browser action requests the OS change immediately. Back from preferences restores import results without repeating migration, or the browser chooser after Skip Import. Preference-save failures return to search for retry without reimporting. The import summary/results contain migration information only, retaining per-extension choices and Check all/Uncheck all. Migration progress uses actual per-profile/category/extension callbacks and excludes a preferences row; the later onboarding save has its own progress surface. Back/Next has a short directional fade-and-slide; Reduce Motion keeps only the fade. See [UI behavior](UI_BEHAVIOR.md#browsing-preferences-and-migration-progress) for controls, scope, errors, focus, sizes and timing.

**Arc Safe Storage** is useful for decrypting Arc’s selected cookies/sign-ins and saved passwords; it is not a separate category to copy wholesale. Dia’s own selected records use **Dia Safe Storage**. For sources requiring Keychain access, selecting passwords or cookies changes the review action to **Continue**. The next screen names the selected categories and Safe Storage item and explains that only macOS may ask for a Mac login or keychain password. **Back** preserves choices, **Import Data** starts the job and **Import Other Data Only** excludes the protected categories. With no other work, skip setup’s import or cancel standalone import without creating destinations. Preview never requests the secret. Denial skips credentials while other selected data can continue. Aven writes readable imported records through its own destination APIs and does not transplant the source key. The observed Dia request for Arc storage while importing Arc is consistent with reading Arc’s encrypted records; that explanation is an inference, not a claim about Dia’s private implementation. No live decryption was performed for verification.

Verification uses `BrowserMigrationWorkflowTests`, actual synthetic coordinator callbacks in `DiaBrowserImportTests` and native screen/keyboard checks in `BrowserImportReviewTests`. Local evidence is under `.local/migration-wizard/`. System default-browser approval, a real credential password prompt and VoiceOver were not exercised by those tests.

## Implementation and verification

Core layout remapping is shared with Arc in `BrowserOrganizationImport`; `ZenSessionImport` and `MozillaLZ4` own the portable parsing. `ZenBrowserImport`, `ArcBrowserImport`, `ChromiumExtensionImport` and `AvenStore` own source discovery, profile allocation and application. `aven_extensions.mm` uses official Chromium storage and Web Store APIs behind an optional bridge method. The shared local-source wizard includes review, real category progress and results; browsing preferences are onboarding-only after import results; Advanced file/backup previews remain separate.

Tests use synthetic browser files and owned fixtures, never personal browser imports: `ZenSessionImportTests` checks decoding, malformed hierarchy, URL filtering, collapse state, container mapping and repeated identity remapping; `BrowserMigrationTests` checks additive persistence, source file preservation, per-container cookies, backup fallback, symlink rejection, extension opt-in/selection/profile routing, private independent copies, a live source database lock and a non-regular lock-file regression. Existing Arc/migration regressions remain in the focused suite. `BrowserImportReviewTests` renders the compact review states; `BrowserImportPreviewTests` checks read-only metadata and count aggregation. The shared chooser now enters a full-width review before application, with bounded named-Space and extension grids, bulk category counts and preserved choices on Back. Review does not open credential or extension stores; detailed behavior and verification are in [UI behavior](UI_BEHAVIOR.md#reviewing-a-local-import). Build/test receipts and rendered evidence are under `.local/browser-import/`. Real authenticated extension installs, first-launch extension behavior and the broader Zen version matrix remain unverified; native compilation alone does not establish those behaviors.

## Provenance — 26 November 2026

Requirements: Nick's explicit request to implement extension/data migration and comprehensive Zen import, followed by deferring Dia organization until its export sample is ready. All Aven implementation and tests here are independently authored. No REA or proprietary implementation material was used for these additions. Prior audit exposure metadata is retained honestly in `advisor-plans/import-audit-provenance.md`; that third-party search snippet was not opened or used for implementation.

Dia follow-up, 26 November 2026: the user installed Dia and imported Arc data, authorizing local inspection. Dia 1.58.2 (91529), bundle `company.thebrowser.dia`, was checked through ordinary UI interaction. Settings → Advanced → Export Data produced the sample; Profiles → Personal explicitly displayed the shared-data relationship of the four visual profiles. The public [Mac 1.58.0 export announcement](https://www.diabrowser.com/changelog/mac/1-58-0) was checked. The linked public profile-help page was inaccessible through the web tool; no claims rely on its unseen contents. App Info.plist version metadata and standard Chromium Local State/profile/cookie headers were read; no proprietary application-state format, bundle implementation or recovered code was accessed. A metadata-only Keychain query confirmed Dia Safe Storage without requesting its secret. Credential reuse follows official pinned Chromium `components/os_crypt/common/keychain_password_mac.mm` and Aven's existing tested v10 reader. No new dependency or artwork was introduced. The export defines a user-data compatibility format, not a reconstruction of Dia's implementation.

Permitted format research: Zen desktop **1.24.1b**, commit `12c01ff1e7b307e78f641b2a1531ca6f229c6286`, MPL-2.0. The license was checked before reading the source; no Zen source implementation is copied into Aven. References describe the saved file schema and public behavior:

- [Zen session persistence](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/sessionstore/ZenSessionManager.sys.mjs), [tab state fields](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/browser/components/sessionstore/TabState-sys-mjs.patch), [folder persistence](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/folders/ZenFolders.mjs), [pinned base entries](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/tabs/ZenPinnedTabManager.mjs), [workspace/container behavior](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/spaces/ZenSpaceManager.mjs).
- [Zen workspaces](https://docs.zen-browser.app/user-manual/workspaces), [window sync](https://docs.zen-browser.app/user-manual/window-sync), [Mozilla profile files](https://support.mozilla.org/en-US/kb/profiles-where-firefox-stores-user-data).

Native implementation uses Aven's pinned official Chromium **158.0.8127.18**, commit `6449d9f9a6a906edff724b7b220199b3fde4615c`, BSD-licensed source in the shared engine checkout: `chrome/browser/extensions/webstore_install_with_prompt.*`, `webstore_standalone_installer.*`, `extensions/browser/api/storage/storage_frontend.*`, `local_value_store_cache.*`, `extensions/common/extension.h`, `extensions/common/mojom/manifest.mojom`, `components/value_store/leveldb_value_store.cc`, and the existing LevelDB dependency. These establish ordinary store verification/permission flow, per-ID local/sync backends, preference location values and raw key/JSON-value encoding. Source store factories are intentionally avoided because their recovery paths may edit a database. Existing dependency notices remain applicable; no new package or asset was added. These local checks are not a publishing/license clearance claim.

Wizard follow-up, 26 November 2026: explicit user requirements; Aven’s existing native settings, store/coordinator and UI patterns; Impeccable/Emil design guidance with independently chosen Aven layout and motion. Primary credential references checked: [Apple Keychain app permission](https://support.apple.com/en-gb/guide/mac-help/kychn002/26/mac/26), [Apple login and Keychain password](https://support.apple.com/en-ie/guide/keychain-access/kyca2612/mac), [Chromium security FAQ](https://chromium.googlesource.com/chromium/src/%2B/master/docs/security/faq.md) and the pinned official Keychain reader above. No proprietary Dia implementation, REA or recovered material was accessed. No new runtime dependency was added. The wizard originally offered five search providers. On 20 December 2026 the maintainer removed Bing. On 21 December 2026 the maintainer restored Microsoft Bing as a text choice. The five names and domains replace provider icons in BrowserMigrationSetup.swift. The review used [Microsoft Bing trademark guidelines](https://cdn-dynmedia-1.microsoft.com/is/content/microsoftcorp/microsoft/mscle/documents/presentations/Bing_Trademark_Guidelines_2026.pdf), [Google brand guidance](https://about.google/brand-resource-center/guidance/), [Brave’s asset page](https://brave.com/brave-branding-assets/), [DuckDuckGo’s press page](https://duckduckgo.com/press) and [Ecosia’s support material](https://support.ecosia.org/article/559-company-support-material). The review could not confirm permission to bundle all five marks in the browser.

Icon follow-up provenance, 26 November 2026: explicit user requirement and Aven’s existing icon/persistence/import behavior. Official pinned Chromium [favicon database](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/components/favicon/core/favicon_database.cc); Mozilla [Places tables](https://github.com/mozilla/gecko-dev/blob/master/toolkit/components/places/nsPlacesTables.h) and [indexes](https://github.com/mozilla/gecko-dev/blob/master/toolkit/components/places/nsPlacesIndexes.h); licensed Zen [saved Space behavior](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/spaces/ZenSpaceManager.mjs) and [icon identifier inventory](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/common/emojis/ZenEmojiPicker.mjs). The existing MIT Arc compatibility references remain applicable; only user-selected named/emoji metadata was additionally inspected locally, without retaining personal layouts or proprietary implementation. Phosphor SVGs are serialized from the installed `@phosphor-icons/react` 2.1.10 package, with hashes in `assets/icons/sources.json`; the existing MIT notice remains bundled. No new runtime dependency is added. No real personal-data import is required for these regressions.

Additional Chromium sources, 26 November 2026: explicit Aven requirements; [Opera profile location guidance](https://blogs.opera.com/desktop/2023/08/resolving-profile-loss-issues-in-opera-version-102-0-4880-16/), [Vivaldi profile backup guidance](https://help.vivaldi.com/desktop/install-update/full-reset-of-vivaldi/), [Brave sensitive-data storage](https://support.brave.app/hc/en-us/articles/29808985123085-Sensitive-data-storage), and the [public-domain yt-dlp compatibility identifiers](https://github.com/yt-dlp/yt-dlp/blob/master/yt_dlp/cookies.py) with its [Unlicense](https://github.com/yt-dlp/yt-dlp/blob/master/LICENSE). Only stable paths/product service names were used from that table; its code was not incorporated and no dependency added. The source version/date and limitations are recorded in `.local/chromium-import/provenance.json`. Current destination and credential code reuses the previously documented Aven/Chromium implementation. Opera/Vivaldi/Brave are not installed here; validation uses owned standard-profile fixtures, not personal-data imports. No proprietary browser implementation was inspected.

Flow correction, 26 November 2026: Nick explicitly separated standalone migration from onboarding preferences and placed those preferences after import. Aven-owned state/navigation, native controls and coordinator APIs were reused; no third-party research, assets or dependencies. `OnboardingFlowTests` checks the routing policy used by the wizard, including direct summary, onboarding-only post-import preferences, Back to results, skipped import and stale actions. Existing isolated Chromium-source tests check that import leaves browsing preferences untouched; preference-scope tests cover only the original/imported profile targets. Hosted renders and keyboard tests cover the existing screens. The initial hosted accessibility run could not expose SwiftUI controls while the Mac was locked. After unlock, native interaction on the signed build verified standalone source → summary and keyboard Back/Continue/cancel without applying a personal import; the full onboarding application sequence remains covered by policy/import tests and component renders rather than a live personal migration. Current validation is recorded under `.local/onboarding-order/`.

Shared-Core portability follow-up, 29 November 2026: the Windows integration reported that Swift 6.4.2 lacks a CoreFoundation module. `ZenSessionImport.context` now conditionally retains the existing CF Boolean identity check, using Foundation typed JSON validation otherwise. Both JSON booleans remain invalid; numeric 0/1 and bounded integral IDs remain valid. The existing importer test now covers both booleans and numeric boundaries. Three Mac importer tests pass; Windows compilation/runtime is verified by that integration. Source: explicit Windows coordination request, own shared importer and public Foundation JSON APIs; no third-party binary research.

Discovery follow-up, 22 December 2026. Source requirements come from Nick’s report of an empty Brave chooser and request for better discovery diagnostics. Aven macOS 1.0.1 (`6dd89e04`) and synthetic profiles reproduced the missed capitalization cases. The tester later confirmed the standard profile location. Aven’s access on that Mac is still unverified. Implementation uses AvenCore’s `BrowserProfileSelection` and `BrowserImportIssue`, the macOS `BrowserImportScan` adapter and existing local import readers. No new dependency, proprietary research or artwork was used. Scans keep coarse reasons in memory and do not send paths, profile contents or errors. The read-only file checks and sign-in confirmation remain in force.

Browser folder consent, 22 December 2026. The tester’s Brave 1.101.63 version page on macOS 27.2.1 reports the standard stable Default location. No access-denial evidence was provided. [Mozilla’s macOS 27 migration report](https://bugzilla.mozilla.org/show_bug.cgi?id=2078922) describes blocked browser folder reads and user selection through a picker. This is a plausible explanation for empty discovery and remains unconfirmed on the affected Mac. Aven uses the existing source locations and Apple’s [file picker directory API](https://developer.apple.com/documentation/swiftui/view/filedialogdefaultdirectory(_:)) and [user-selected resource access](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox). No third-party implementation or assets were used. The macOS adapter supplies the folder-selection requirement to AvenCore. The chooser waits for user selection before scanning on macOS 27 and later and offers the same picker on older systems. It never requests Full Disk Access. The scoped URL is retained with the import plan and released when its last reference is dropped. Explicit Dia exports work independently.

Custom locations, 23 December 2026. Nick requested recovery when a suggested path is missing for any supported Mac source. **Browse…** starts at home. Select the browser whose data you have, then choose its directory or one profile. Aven checks the selected layout and file markers. It excludes other supported browsers’ known roots. A relocated Chromium or Gecko directory cannot reliably identify its brand, so the selected source determines the reader and any Keychain service. Credentials remain opt-in.

- Brave, Chrome and Vivaldi support a data directory containing standard profiles or one profile with recognized stores. Opera also supports stores directly in the data directory alongside named profiles.
- Arc and Dia accept their outer directory, User Data or one profile. Only the outer Arc selection can supply a sidebar. Dia’s separate export remains optional.
- Firefox and Zen accept a browser directory containing Profiles, the Profiles directory itself or one profile. Selecting Profiles omits the parent’s profiles.ini. Firefox requires an unambiguous profile. Zen can include several.
- Safari uses a directory containing Bookmarks.plist. No additional Safari categories are enabled.

The shared rules in `BrowserImportDiscovery.swift` use filesystem evidence supplied by `BrowserImportFolder.swift` and `BrowserImportScan.swift`. Readers stay inside the selection and do not search the home directory or walk up to discover siblings. Regression coverage uses Aven’s synthetic fixtures in BrowserImportDiscoveryTests, ChromiumSourceImportTests, ArcBrowserImportTests, DiaBrowserImportTests and ProfileDataImportTests. The macOS 27 system dialog, VoiceOver and access on the reporting Mac remain unverified.

## Windows profile review

**Firefox tab review, 28 December 2026.** [QUI-321](https://linear.app/quiddance/issue/QUI-321)
extends the Windows picker at Aven `5b4ea03c`. The [folder adapter](../platforms/windows/WinUI/FirefoxProfileSources.h)
recognizes `sessionstore.jsonlz4` or, by separate request,
`sessionstore-backups/recovery.jsonlz4`. Discovery uses directory names
and stays within the chosen folder. It does not read a parent profiles.ini.
It limits enumeration to 4,096 entries and 256 profiles. Each selected
snapshot is limited to 16 MiB and its optional containers.json to 1 MiB.
Existing local path and open-handle checks apply.

The [shared parser](../core/Sources/AvenCore/FirefoxSessionImport.swift)
uses Aven’s MozillaLZ4 (64 MiB decoded limit), Arc web URL validation and
the existing protected query and fragment checks. Only the selected web
entry contributes a URL and title. Explicit private or ambiguous privacy
markers exclude the affected records. A private or ambiguous group excludes
its tabs throughout that window, even if another record repeats its ID.
Missing labels leave ordinary groups eligible. The reader preserves supported
string group IDs as separate Spaces because Aven folders require pins.
Unknown container names use numbered labels. The batch admits at most
256 profiles, 256 Spaces and 20,000 tabs. The [desktop bridge](../core/Sources/AvenCoreDesktopBridge/DesktopBrowserImport.swift)
seals reviewed values to their owner, without rereading source files on
commit. Existing profile reuse requires one source with only default-context
results, matching regular destination identities and unchanged names.

The written issue and Aven’s Zen metadata, organization mapping and
WinUI bookmark readers supplied the behavioral and implementation basis.
Testing used independently authored synthetic layouts and disposable workspaces.
No source browser files, account stores or external implementation research
were used. [QUI-314](https://linear.app/quiddance/issue/QUI-314) and
[QUI-322](https://linear.app/quiddance/issue/QUI-322) track macOS and Linux
separately. Neither client gains a new picker here.

27 December 2026, [QUI-327](https://linear.app/quiddance/issue/QUI-327).
The Windows profile picker at `7c029ea4` checked only `Bookmarks`. The
[macOS fix](https://github.com/quiddance/aven/pull/156) established the
shared `ChromeBookmarks` plan. Windows reads `Bookmarks` and
`AccountBookmarks` separately within the selected profile. Each has its
own 16 MiB and 20,000-entry limit. The desktop bridge returns the readable
stores and one detached plan for the existing destination or profile batch.
Only a new review can change its contents. Tests use synthetic data.

28 December 2026, [QUI-325](https://linear.app/quiddance/issue/QUI-325).
Dia documents Markdown export of tabs, profiles and groups for
[Windows 1.7.0](https://www.diabrowser.com/changelog/windows/1-7-0) and
[macOS 1.58.0](https://www.diabrowser.com/changelog/mac/1-58-0).
The macOS 1.58.2 (91529) observations recorded above establish the
heading layout, Favorites, groups and bare addresses for that sample.
Neither announcement establishes a direct organization reader, a Windows
file layout or a reliable distinction between live and manually named
Pull Requests groups. A live Windows export and a documented direct
source for original titles, icons, pin state, group expansion and archived
links remain unverified. No private application data was inspected.

Windows at `ce6c0dc6` already used an explicit local export and optional
profile labels. Keep that boundary and manual pin review. The shared
[parser](../core/Sources/AvenCore/DiaMarkdownImport.swift) rejects lists
of plain tasks without any address, preserves empty Spaces and records
skips within supported layouts. The Windows picker explains the export
path, omitted data and how to preserve a manually named group in a copy.
See [Windows behavior](UI_BEHAVIOR.md) and [migration steps](MIGRATION.md).
Synthetic parser and desktop bridge fixtures cover partial profile
selection, repeated tabs, nested reserved groups, a renamed group,
unsupported layouts, retry and workspace reload. The adapter fixture
checks error messages without opening a browser or a real profile.

24 December 2026. QUI-144 requests an opt-in setup and Advanced review of
profiles and portable organization. Behavioral references are Aven’s macOS
`BrowserImportReview`, `BrowserImportPreview`, `ZenBrowserImport`, `ArcBrowserImport`,
the format references above and the Windows standalone bookmark flow at
`c49ff83f`. The Aven recovery snapshot `a9e9d19f` contains a narrower Windows
file and history picker. Selected browser profiles have a separate opt-in
history stage. The standalone file-category picker remains QUI-146. The empty primary view exposes an optional handoff while full
first-run orchestration is tracked by QUI-140.

Implementation reuses AvenCore’s discovery and layout parsers. Shared
`BrowserImportBatch` prepares independent additions and `DesktopBrowserImport`
seals them to the reviewing workspace. `BrowserProfileSources.h` handles
Win32 folder enumeration and bounded local file reads. `BrowserImport.h`
renders the review. Stable Opera and Zen Windows locations are candidates
validated by the expected filenames, unverified against live installations.
Verification used authored synthetic data and Aven's existing Arc fixture.
No new external dependency, proprietary research, browser assets, personal
profiles or credential stores were used.

For closed browser databases, the behavioral basis is Aven’s macOS
ProfileDataImport, LocalBrowserImport, BrowserFaviconImport and
ImportHistoryTask at 19f77be1. The implementation reuses the Windows
history reader in a9e9d19f^3, the Windows SDK SQLite and imaging adapters,
shared AvenCore readers and the shared Chromium import_history.h writer.
The new desktop integer bridge keeps exact Unix microseconds. Existing
seconds-based clients preserve their original timestamp conversion so an
earlier import still matches on repeat. Exact URL and time define
duplicates. Windows tests use authored local fixtures only.

**Large Windows histories.** [QUI-335](https://linear.app/quiddance/issue/QUI-335),
27 December 2026. The source at Aven `0810f441` rejected the 100,001st
matching visit and discarded a later profile's history if it overfilled the
selection. The audit in QUI-311 supplied the boundary cases. AvenCore's
`recentDatabaseQuery` selects records with integer timestamps using the
existing Chromium and Gecko filters. It sorts by timestamp, visit row ID
and page row ID descending and limits integer keys before ranking. It
reads page text only for the resulting window. The desktop bridge returns
one additional row to signal omissions. The SQLite reader checks consecutive
ranks, cancellation and source validity before accepting a partial result.
An older bridge without ranks cannot supply a partial result.

The opt-in review applies a shared selection budget in display order.
`HistorySources.h` bounds decoded visit text. `BrowserProfileSources.h` charges
examined rows and decoded bytes when each database read succeeds, even if
the profile has no importable data. Invalid and duplicate matches consume
review positions. Retained normalized output has a separate 64 MiB limit.
Chromium still decides expiration and checks existing visits at save time.
The file size, SQLite work and field limits still apply. A database that
exceeds the SQLite work limit can remain unavailable. No new source files
are opened and no source data is logged. Other clients retain their own
import entry points and overflow behavior. Mac and Linux parity are tracked
independently in QUI-311 and QUI-336.

### Windows Chrome and Brave saved tabs

In Advanced, the [local folder adapter](../platforms/windows/WinUI/ChromiumTabSources.h)
accepts one explicitly chosen standard profile or the direct standard
profiles under a selected User Data directory. It enumerates regular
`Sessions/Session_<timestamp>` filenames. The numeric timestamp selects
the newest or, by a separate choice, second-newest snapshot per profile.
Review checks that the requested path is still current for that choice.
It never substitutes an older snapshot after a failed read. Missing
previous snapshots, nonstandard folders, linked files and encrypted
stores are unsupported. There is no access to recently closed tab stores,
private or guest profiles, authentication data or browser accounts.
The source browser should be closed.

The [shared reader](../core/Sources/AvenCore/ChromiumSessionImport.swift)
accepts unencrypted SNSS version 3 with a completion marker. It tracks
regular window membership, tab positions, pin changes, selected navigation
indices, pruning, group labels and closure records. Only eligible current
web addresses and titles survive. Aven uses its existing public-link
filter to skip local, credential-bearing and protected addresses. It
does not transfer navigation stacks, page state, forms, scripts or
authentication state. Malformed framing, unknown commands and unsupported
versions fail that profile. This compatibility path does not open an
encrypted snapshot or request decryption.

[BrowserImportBatch](../core/Sources/AvenCore/BrowserImportBatch.swift)
allocates fresh profiles. It never combines these files with history,
bookmarks or site icons. Regular windows keep their encounter order and
tabs follow their saved positions. Each contiguous group or run of
ungrouped tabs becomes an ordered Space within its window. The window
number and group label describe the source grouping. There is no
reconstruction of native windows, geometry, group colors or active pages.
No profile or Space is created from a snapshot without eligible pages.
The [desktop bridge](../core/Sources/AvenCoreDesktopBridge/DesktopBrowserImport.swift)
saves the reviewed additions only once.

Discovery is limited to 4,096 directory entries per listing and 256
standard profiles. Review reads at most 16 MiB per snapshot and 64 MiB
in all. Each snapshot permits 200,000 records, 20,000 distinct tabs, 256
windows and 500,000 navigation entries visited during pruning. The batch
retains the normal limits of 256 profiles, 256 Spaces and 20,000 tabs.
Use fewer profiles when a limit is reached.

**Basis, 28 December 2026.** [QUI-319](https://linear.app/quiddance/issue/QUI-319)
and [QUI-313](https://linear.app/quiddance/issue/QUI-313) specify regular
window restoration, ordering, separate consent and fallback. Aven
`2e0ea2ab` supplies the existing profile picker, isolated additions,
link policy and workspace save. The independent Swift reader and authored
tests use the public open-source Chromium 159.0.8154.113 storage format.
See [session files and records](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.113/components/sessions/core/)
including `session_constants.cc`, `command_storage_backend.cc`,
`session_command.cc`, `session_service_commands.cc`,
`base_session_service_commands.cc`, `serialized_navigation_entry.cc`
and `session_types.h`, plus [string fields](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.113/base/pickle.cc)
and [group identifiers](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.113/base/token.cc).
The pinned source and its BSD license were consulted locally. No new
dependency or artwork was added. Verification used synthetic data only.
Chrome and Brave releases can vary in format or encryption support.

### Windows Split Views and archived links

The Advanced importer opts into group conversion through
[BrowserImportBatch](../core/Sources/AvenCore/BrowserImportBatch.swift).
[ArcSidebarImport](../core/Sources/AvenCore/ArcSidebarImport.swift) accepts
a portable sidebar group with an explicit `data.splitView` object and
ordered tab children, following `childrenIds` or the existing parent
records. [ZenSessionImport](../core/Sources/AvenCore/ZenSessionImport.swift)
uses the existing `splitViewGroup` marker, `groupId` and session tab order.
These are the supported portable inputs. There is no assertion that every
source version exports this metadata. Aven never infers a group from
matching labels, URLs or proximity.

[BrowserOrganizationImport](../core/Sources/AvenCore/BrowserOrganizationImport.swift)
retains complete groups of two to four ordinary tabs or pins with the same
Space, effective profile, folder and pin state. A group inside a folder
can be preserved. A split inside another split cannot. The first pane
anchors the row. A portable `layout` string on the group can name an
[Aven layout](../core/Sources/AvenCore/SplitLayout.swift) for the right
number of panes. With no layout, Aven uses side by side for two, columns
for three and a grid for four. An unsupported layout, a partial group or
mixed ownership leaves eligible pages separate. Imported groups get new
identifiers along with their members. Space icons use the existing symbol
mapping. Artwork, theme files, precise source geometry, live folders and
executable content are excluded.

**Arc archived links** takes one independently selected list of links in
an existing [portable bookmark format](../core/Sources/AvenCoreDesktopBridge/DesktopBookmarkFile.swift).
Native archive databases and automatic archive discovery are unsupported.
The existing file and record ceilings are 16 MiB and 20,000 entries.
[BookmarkImport](../core/Sources/AvenCore/BookmarkImport.swift) flattens
folders in export order, retains the first title for each normalized URL
and uses Aven’s [public link filter](../core/Sources/AvenCore/LinkCollection.swift)
to skip local, credential-bearing and protected addresses. Up to 500
eligible distinct links are appended in one workspace save. Extra links
are reported separately. Existing records are never evicted by import.
A separate new profile and Space own these links. The file supplies
neither source profile assignments nor reliable close times. Aven uses
the import date and shows the newest additions first. No browser visit,
pin or open tab is created.

**Basis, 28 December 2026.** [QUI-323](https://linear.app/quiddance/issue/QUI-323)
and [QUI-316](https://linear.app/quiddance/issue/QUI-316) specify ordering,
boundaries, appearance and separate archive consent. Implementation uses
Aven `8e5458b3` and its existing readers, layout and archive models,
[Arc fixture](../tools/fixtures/arc-import-sidebar.json) and authored test
inputs. The portable split marker and layout mapping are Aven compatibility
choices verified with synthetic data. Live exports and native Arc archives
were not examined. No new dependency or source artwork was used.
See [Windows verification](UI_BEHAVIOR.md) for the review and test surfaces.
