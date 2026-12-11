# Development snapshot — 11 December 2026

Nick explicitly requested pushing the pending Aven and Barbar work to their private repositories. Aven's current `codex/windows-linux-port` development branch contains the accumulated Core, macOS, Linux and Windows work, assets, tests and behavior/provenance documentation. This push does not tag a release, deploy a website, replace a browser or establish release readiness.

## Verification performed for the push

- Scanned pending source for high-confidence credential patterns, executable payloads and merge markers. The only credential-pattern match was the deliberately expired, self-signed localhost TLS fixture in `platforms/windows/Tests/fixtures/expired-loopback-key.pem`; its test certificate expired on 2 January 2020 and is used only by the owned loopback certificate test.
- Parsed all 114 initially pending Python files successfully and passed the seven style-runner tests.
- Verified the generated shared icon outputs using the documented `fonttools==4.60.1` development dependency, in a temporary isolated tool environment. The check did not rewrite assets.
- Ran the repository-wide read-only style check. It failed on formatting and lint findings; there was no bulk reformat, rule suppression or baseline change. These findings remain open.
- Feature-specific checks and platform qualification are recorded alongside the owning changes in `UI_BEHAVIOR.md` and their tests. Full cross-platform builds, full native/window tests and release qualification were not repeated for this source snapshot. macOS testing remains subject to the hidden/isolated-session policy in `AGENTS.md`.

## Copyright, dependency, asset and trademark checks

Reviewed the recorded provenance and notices for shared Phosphor/MIT icons, search-provider artwork, Aven onboarding artwork, Chromium fixtures, import adapters, content-blocking code/lists and VPN dependencies. The corresponding notice/provenance files remain in the source snapshot. The icon check validates current generated runtime assets against the canonical catalog and artwork. Search-provider marks retain their owners' trademarks and documented limitations; no endorsement or trademark clearance is asserted.

An offline attempt to refresh the adblock Cargo dependency inventory could not resolve the uncached `adblock` crate. Existing pinned dependency/license records remain available, but this push does not claim a freshly resolved complete transitive license inventory. OpenConnect bundling/source/relinking obligations, Widevine vendor permission, historical authorship/exposure questions and other unresolved release findings remain recorded in `PROVENANCE.md` and the component notices. No proprietary runtime module or new third-party implementation extract is included in this push.

Ignored build outputs, personal profiles, runtime receipts, local UI-review screenshots under `.impeccable/review/`, and four patch-tool `.orig` backups are excluded. They are preserved locally; this push does not delete unknown or user data. Source-only publication to the private development branch is not a public-release or legal-clearance claim.

Local check manifests and results are retained under `.local/publish-2026-12-11/`.
