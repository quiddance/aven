# About Aven

## Requirements and behavior — 8 November 2026

The owner requested a centered About window with Aven branding, the current Aven and Chromium versions, copyright attributed to Aven LLC, and acknowledgments of the libraries and frameworks Aven uses. The owner then explicitly set Aven’s version to **1.0.0** and requested that it be recorded in source.

About Aven and Help → Aven Info open one reusable, nonmodal native window. It presents the current Aven icon, name, packaged application version, running engine’s Chromium version, and “Copyright © 2026 Aven LLC. All rights reserved.” The engine-free preview identifies that no Chromium engine is running. Reopening the window after closing it works without creating duplicate controllers. Native system colors support both light and dark appearances.

Open Source Acknowledgments opens a scrollable sheet crediting Chromium and its dependencies, Swift, SQLite, Brave’s adblock-rust and its dependencies, EasyList/EasyPrivacy, and Zen Internet styles. Apple system frameworks are acknowledged separately. Project/license links open in Aven when an engine is available; the preview uses the system URL handler. Chromium’s upstream third-party source/license directory is linked. Existing packaged content-blocking and Zen Internet notices open as local documents. Done, Return, and Escape dismiss the sheet.

`tools/engine.py:AVEN_VERSION` is the single source for application version **1.0.0**. Browser branding and preview packaging write it to both `CFBundleShortVersionString` and `CFBundleVersion`; the main browser bundle no longer inherits Chromium’s version. Engine/framework/helper versions remain Chromium’s own metadata. A future build-number policy can be introduced when distribution needs separate builds of the same marketing version.

## Provenance

Behavioral sources: the owner’s written requests on 8 November 2026. The attached artifact `codex-clipboard-5858c5d6-b764-4f3c-8b5f-37f9cc64e5bb.png` was optional visual inspiration only. No dimensions, assets, typography, colors, or timing were adopted as requirements from that image. This change uses existing Aven artwork and independently authored native layout and copy. No proprietary third-party implementation material was accessed for this task; this does not establish provenance for earlier work.

Implementation sources: existing Aven window/menu ownership, icon selection, `AVEngine.chromiumVersion` (official Chromium `version_info::GetVersionNumber()`), SwiftUI/AppKit controls, `Package.swift`, `tools/engine.py` resource staging, `chromium/lock.json` (Chromium 158.0.8127.18, commit `6449d9f9a6a906edff724b7b220199b3fde4615c`), `chromium/adblock/Cargo.toml`, `chromium/adblock/THIRD_PARTY_NOTICES.txt`, and `Sources/AvenKit/Resources/Zen-Internet-LICENSE.txt`.

Public attribution references checked on 8 November 2026:

- [Chromium project](https://www.chromium.org/), [Chromium license](https://chromium.googlesource.com/chromium/src/+/main/LICENSE), and [third-party source/license directory](https://chromium.googlesource.com/chromium/src/+/main/third_party/).
- [Swift license and Runtime Library Exception](https://github.com/swiftlang/swift/blob/main/LICENSE.txt).
- [SQLite public-domain dedication](https://sqlite.org/copyright.html).
- [Brave adblock-rust](https://github.com/brave/adblock-rust), with bundled version 0.13.5 and transitive notices retained from the existing blocker packaging.
- [EasyList license](https://easylist.to/pages/licence.html), with the bundled lists’ existing CC BY-SA 3.0 attribution retained.
- [Zen Internet](https://github.com/sameerasw/zeninternet) and [website styles](https://github.com/sameerasw/my-internet), alongside the existing bundled MIT notice and catalog provenance.

Implementation: `Sources/AvenUI/AboutWindow.swift`, the About menu action in `Sources/AvenUI/AvenWindow.swift`, `tools/engine.py`, and `tools/preview.py`. Tests: `Tests/AvenUITests/AboutWindowTests.swift` and browser-branding assertions in `tools/tests/test_engine.py`.

This acknowledgment UI is not a release license audit or permission to distribute proprietary components. Existing distribution/provenance limits remain documented in the repository.

## Validation

On 8 November 2026, all 134 Swift tests and all 26 engine-tool tests passed. The new window test covers preview layout in light/dark appearances, native close behavior, and reopening the same window. The browser-branding test checks both version keys, copyright, idempotent staging, and preservation of helper metadata. The first restricted Swift run could not access macOS clipboard/window services; the complete rerun with those services available passed without changing assertions.

The isolated preview at `.local/about-window-preview/AvenPreview.app` was inspected in dark appearance: Aven icon, version 1.0.0, explicit engine-free status, copyright, acknowledgments, and packaged notice links were visible without clipping. Return and Escape both dismissed the acknowledgment sheet. Full VoiceOver navigation and manual light-appearance inspection were not performed.

New Swift files and `tools/preview.py` pass lint/format checks; `tools/engine.py` and `tools/tests/test_engine.py` pass formatting. Scoped lint reports pre-existing import/exception/loop findings in those older Python files and a delegate-ownership finding in `AvenWindow.swift`; that existing Swift file also has broad pre-existing formatting findings. These were observed before editing and were not suppressed or reformatted as part of this task.

The initial signed development refresh passed its mandatory 134 Swift tests and strict certificate/signature checks at `.local/development/out/Aven.app`. The main bundle contains version 1.0.0 in both version keys and the Aven LLC copyright. A first refresh correctly rejected a formatting edit made during verification; the next refresh validated its source unchanged.

A concurrent edit to the native engine then invalidated the quick-refresh baseline before the final acknowledgment-link correction could be installed. Full combined verification passed with 134 Swift tests, 33 tooling tests, and all 70 browser checks on both the candidate and saved copy. The accepted snapshot is `.local/verified/build-xh4nd2tt/out/Aven.app`. Logs: `.local/about-window-combined-verification.log` and `.local/about-window-acceptance.log`. The final development refresh uses that verified baseline; its receipt is `.local/development/receipt.json` and log is `.local/about-window-development-final.log`. This About task did not author the concurrent native change.

The official Chromium startup file `chrome/app/chrome_exe_main_mac.cc` in the pinned official checkout was also checked for framework loading/version dependencies. No proprietary third-party material was involved.

The signed browser’s About window was visually verified showing Aven 1.0.0 and Chromium Engine Version 158.0.8127.18. A live check found that this development engine’s `chrome://credits/` is Chromium’s sample page (`generate_about_credits` is not enabled). The final UI therefore links to the official upstream third-party sources/licenses instead. That directory was verified through the web tool; attempts to verify the pinned release tag/commit URLs were unavailable through that tool, so the link uses upstream main. Generating a complete per-build Chromium credits artifact remains a distribution check, not a claim made by this About UI. The temporary check tab was closed.

The final development refresh completed across midnight into 9 November 2026, passing all 134 Swift tests and strict signature checks. The installed signed UI library matches its final development verification receipt by SHA-256; both application version keys and the copyright were checked again. Cold native-library validation on macOS delayed the interactive startup checks; no startup bypass or security-setting change was used.

The final browser reached its normal Aven window. The last interactive replay after the acknowledgment-link correction was blocked by CUA returning stale menu-element IDs and an unavailable screenshot, including after reconnecting. The final correction is compiled, covered by the complete verification above, and installed, but that final replay is not claimed as a visual pass. Earlier live/preview visual checks are recorded separately above.
