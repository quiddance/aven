# QUI-617 · Provider Tab exchange

The [Swift owner](../../tools/eidos-command-check/main.swift) and
[Rust editor](../../platforms/desktop/command-view/examples/keyboard_exchange.rs)
keep the Shift-Return exchange first. On macOS and Windows they then
exercise Mac and Windows editor modes in order, each with its own synthetic
workspace and opening. Other targets keep Shift-Return alone because Eidos
does not bind plain Tab there.

Swift supplies real result frames. Rust commits a synthetic edit and checks
that Tab cannot submit before refresh. The plain Tab callback sends only
session, revision, generation and a fixed marker. Swift answers synchronously.
Pending completion returns `pass` without admission or row replacement.
With completion clear, Swift admits and delivers one provider selection,
checks the active provider and replies `handled`. Both peers reject replay.
The workspace file must remain byte-identical. The pipe is test-only.
No browser, search request or real profile is involved.

Reviewed 31 December 2026 against Aven 78e3a914, Eidos #41 1a3539ed,
[owner eligibility](command-keyboard.md) and [field keys](command-field-keys.md).
The existing component checker’s build_peers and exchange helpers ran
the command pair headlessly on Mac ARM64. The Rust example also compiled
for Windows and Linux ARM64. Focus, completion and composition are synthetic
facts. Physical keys, native traversal and live provider routing remain
unverified.
