# Import feasibility audit provenance

Research date: 26 November 2026. Scope: read-only assessment of Chromium extension migration, Dia import and Zen import. No source-browser data was imported or changed.

## Exposure boundary

An Internet search returned a snippet from `https://www.byearc.workers.dev/browsers/dia/` describing a conclusion based on analysis of a proprietary Dia application bundle, version 1.57.1. The root research agent saw this snippet while investigating Dia export availability. It did not open the page or request its supporting material. No proprietary code, declarations, layouts, disassembly or recovered implementation extracts were encountered or retained. The binary-derived claim is excluded from this assessment. Potentially affected work: this read-only Dia feasibility review; no implementation has been performed from it. The extension and Zen subagents were not sent the snippet.

Continued research uses Dia's official user-facing release notes, Aven's own import code, official Chromium/Mozilla documentation and appropriately licensed open-source Zen code. Dia's official Mac 1.58.0 release notes dated 19 November 2026 explicitly announce Markdown export of tabs, profiles and groups: <https://www.diabrowser.com/changelog/mac/1-58-0>. This independent public documentation is the basis for the export recommendation. No claim of legal clearance or retrospective clean-room authorship is made.

## Current import coverage

Audited the current dirty working tree on 26 November 2026; these are observations, not a committed-release claim. The application importer inspected is macOS; portable parsers live in AvenCore.

| Area | Verified current behavior | Gap |
| --- | --- | --- |
| Chromium extensions | No import category or bridge install/data-import operation. Toolbar snapshots enumerate only enabled extensions with actions. | Full inventory, verified reinstall and data restoration need new paths. |
| Dia | No source enum, discovery branch or chooser entry. Generic Markdown reads links/headings into ordinary pins/folder paths in one destination Space. | It cannot reconstruct Dia profile/group/tab semantics or route profile stores. |
| Zen | Uses the generic Gecko path: one selected profile, ordinary bookmarks/history and eligible unpartitioned/default-context cookies. | No Zen session/workspace/Essential/pin reader, profile chooser, per-container identity mapping or direct password import. |
| Arc baseline | Organization plus profile-aware destination creation and category-specific data application. | Existing documented flat-folder/split/unsupported-category limits remain; Arc is not lossless either. |

Local evidence: `platforms/macos/Sources/AvenKit/LocalBrowserImport.swift:6–25,44–86,123–139`; `platforms/macos/Sources/AvenUI/OnboardingView.swift:310–355`; `platforms/macos/Sources/AvenKit/ArcBrowserImport.swift:120–175`; `core/Sources/AvenCore/BookmarkImport.swift:54–56,78–86,98–134,197–240`; `platforms/macos/Sources/AvenKit/ProfileDataImport.swift:60–83`; `platforms/macos/chromium/bridge/include/AvenBridge.h:216–231`; `platforms/macos/chromium/embedder/aven_extensions.mm:151–165`.

## Chromium extensions: feasible subset, separate storage backends

Inventory and normal verified Web Store reinstall are feasible. Preserve extension IDs and source-profile boundaries, include disabled and background-only extensions, and keep component/policy/unpacked packages distinct. Aven's toolbar-action list is not an import inventory. Store/package availability, version changes, permissions and startup ordering require tests.

An initial data capability can target locally materialized `storage.local` and `storage.sync` values through Chromium's destination storage services. This is a one-time settings import, not transfer of a browser sync account. IndexedDB, DOM local storage, Cache Storage and file-system data are separate compatibility work. Session storage, managed policy, browser-internal extension state and browser-managed identity credentials should not be advertised as portable settings. Extension login, encrypted vault unlock and native companion setup remain separate outcomes.

Source immutability is a concrete hazard: the pinned official `LeveldbValueStore::Get()` deletes malformed JSON keys, and `LazyLevelDb` can repair or recreate corrupt stores. Future source reads must use bounded isolated copies after the source browser is closed, not normal store factories against live source files. Destination services provide per-extension Get/Set, but restoring before extension first-run code overwrites values needs a synthetic race test.

Permitted source references, reviewed against official Chromium commit `6449d9f9a6a906edff724b7b220199b3fde4615c`: `extensions/browser/api/storage/storage_frontend.h:110–139`, `components/value_store/leveldb_value_store.cc:115–142`, `components/value_store/lazy_leveldb.cc:115–155`, extension identity/install interfaces and `content/public/browser/storage_partition.h`. Public documentation: [Storage API](https://developer.chrome.com/docs/extensions/reference/api/storage), [other extension storage](https://developer.chrome.com/docs/extensions/develop/concepts/storage-and-cookies), [native messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging), [Chromium identity restrictions](https://www.chromium.org/developers/how-tos/api-keys/). No proprietary extension package/source or real extension data was inspected.

Estimate: medium for inventory/reinstall and a synthetic local/sync spike; large for production data migration and additional backends. Risk: high for state transfer, medium for inventory/reinstall. Confidence: high that the existing path is absent and Chromium has relevant seams; source-browser/data compatibility remains unverified.

## Dia: use the documented export, verify profile-store bindings

Dia Mac 1.58.0 and Windows 1.7.0 release notes dated 19 November 2026 announce Markdown export of tabs, profiles and groups. This establishes an available organization export, not its exact schema or completeness. A dedicated organization reader should map verified profile/group metadata to Aven's profile-aware import path; the generic bookmark reader would flatten those meanings. A real current export must establish ordering, empty groups, pin/favorite state and identity information before claiming Arc-equivalent coverage.

Standard Chromium bookmarks/history stores are plausible additional inputs once their actual profile roots and identities are validated. Password/cookie import needs separate Dia encryption/Keychain compatibility validation; Aven's current decryptor is Arc-specific and requests `Arc Safe Storage`. Do not associate a visual Dia profile with a Chromium partition or another profile's sign-ins without verified evidence. Browser-specific AI/chat data has not been assessed or mapped.

Primary sources: [Mac 1.58.0](https://www.diabrowser.com/changelog/mac/1-58-0), [Windows 1.7.0](https://www.diabrowser.com/changelog/windows/1-7-0), and Aven's `ArcBrowserImport.swift`, `ArcCredentialImport.swift` and `BookmarkImport.swift`. Metadata-only check did not find `/Applications/Dia.app`; this does not establish absence from every possible installation path. No Dia export or user data was available for validation.

Estimate: large for Arc-style production coverage, with a smaller export-format validation spike first. Risk: medium for organization, high for sign-in data. Confidence: high on the current missing provider and announced export; medium on proposed full coverage until real/synthetic fixtures validate the mapping.

## Zen: a dedicated organization reader is practical

The installed app's public Info.plist reports Zen 1.24.1b. Official source tag 1.24.1b resolves to `12c01ff1e7b307e78f641b2a1531ca6f229c6286`; the root MPL-2.0 license and per-file notices were checked before source research. This is permitted open-source format research, not proprietary binary analysis.

Zen's saved session supports tabs, folders, groups, Spaces and split information. Tab records retain workspace, Essential/pin and per-tab container identity. Folder records retain name, parent, order and collapsed state. These provide a viable source for an independent bounded JSONLZ4 organization parser. They are version-dependent saved state, not a guaranteed stable interchange format. Source Live Folders should retain Aven's existing policy of exclusion; empty folders and supplied disclosure state can be preserved within Aven's documented layout limits.

Containers separate cookie sessions but share history/extensions inside a Gecko profile. They are not full browser profiles. A mapping must consider source profile plus per-tab container, rather than assuming one container per workspace. Aven has `AvenTab.profileID`, so preserving mixed tab identities is possible; cross-profile Essentials still follow Aven's rule that smart previews require the Space's attached profile. Existing cookie origin/partition rejection must remain until a correct mapping is verified. Direct encrypted Firefox password migration and Firefox-to-Chromium add-on equivalence are separate work; the existing password CSV destination path remains available.

Primary sources: [Zen session/recovery behavior](https://docs.zen-browser.app/user-manual/window-sync), [workspace/container behavior](https://docs.zen-browser.app/user-manual/workspaces), pinned [license](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/LICENSE), [session state](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/sessionstore/ZenSessionManager.sys.mjs), [tab state patch](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/browser/components/sessionstore/TabState-sys-mjs.patch), and [folder state](https://github.com/zen-browser/desktop/blob/12c01ff1e7b307e78f641b2a1531ca6f229c6286/src/zen/folders/ZenFolders.mjs). Local mapping evidence: `Workspace.swift:35–45`, `BrowserImportFormats.swift:32–45`, `ProfileDataImport.swift:74–76`.

Estimate: large for organization plus production fixtures, medium for source-profile selection, large/high-risk for container-aware credentials. Confidence: high on the current gap and available format fields; final fidelity is unverified until synthetic profiles/exports are exercised.

## Verification limits and next decisions

This was a read-only source/documentation audit. No import implementation, source-browser reads of personal browsing data, runtime migration, extension installation, builds or tests were performed. The only repository addition is this audit/provenance note. No commit or push was made.

The next useful work is a shared profile-aware import review/application path with separate Dia and Zen organization readers, and a separate Chromium extension-install/settings prototype. Before production claims, fixtures need multiple source profiles, mixed/shared Zen containers, mirrored windows, source immutability, bounded/corrupt inputs, missing packages, exact extension identities, restore-before-startup and per-profile isolation. Dia needs an actual current export sample; extension arbitrary-origin storage and credential portability remain separate capabilities. Full implementation plans have not been written pending a choice of scope.

## Dia installed-export follow-up — 26 November 2026

The original audit remains a dated snapshot. After the user installed Dia and migrated Arc data, ordinary UI observation of Dia 1.58.2 (91529) supplied its public Markdown export and visible shared-profile settings. No private application-state file or binary implementation was inspected. Standard Chromium metadata, cookie cipher prefixes and metadata-only Keychain service existence were checked; an open Login Data database was locked, and no credential secret/decryption was requested. Independent parser/source integration, synthetic tests and limitations are recorded in `docs/BROWSER_IMPORT.md#dia` and `docs/UI_BEHAVIOR.md#dia-migration`. No new proprietary implementation exposure occurred. The prior search-snippet exposure above remains recorded and was not used.
