# Search provider identifiers

The four built-in search choices use monochrome marks from Simple Icons 16.38.1 (CC0-1.0) for Brave, DuckDuckGo, Google and Ecosia. `provenance.json` preserves each source URL, hash, version, brand source and guidelines checked on 26 November 2026. LICENSE.md and DISCLAIMER.md are retained. Trademarks remain their owners’ property. The library’s disclaimer and individual guideline metadata remain relevant; this record is not a publishing clearance.

`tools/build_search_engine_icons.py` normalizes the SVG paths from 24 to 256 units using the same development-only fonttools dependency as the interface icon generator. It writes `platforms/macos/Sources/AvenKit/Resources/SearchEngineIcons.json`, keyed by search keyword; no network or extra runtime package is needed. Other clients can consume these shared source assets/path commands. Aven’s existing path renderer draws them in the surrounding foreground color. Provider names and native radio labels remain authoritative.

Regenerate with `.local/icon-tools/bin/python tools/build_search_engine_icons.py` after reviewing any source/provenance update. The generator asserts source hashes and coverage; the Mac icon regression verifies that every built-in provider has a distinct drawable path. These marks were not copied from Arc or Dia, and no proprietary implementation or extracted artwork was used.
