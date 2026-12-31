# QUI-593 · About version information

[aven-about-view](../../platforms/desktop/about-view/src/lib.rs) is a standalone,
inactive Rust model. The [version controls](about-version.md) added in
QUI-596 use Eidos. The model itself has no window, clipboard, network
or browser dependency. The native owners provide
trusted display metadata and capabilities. Keep paths, profiles, device
identifiers, clipboard contents and arbitrary error text outside the model.

## Presentation contract

Use one `About` per native owner on the UI thread. Call `present` for each
new opening or replacement, including changes to metadata, owner, admission
or capabilities. Capture its opaque `Presentation` with each control. Keep
that same handle for a retained presentation, including reactivation of an
already-open Windows About window. Call `clear` on close or withdrawal.
Missing Mac name, blank name, control characters and Unicode line or paragraph
separators are invalid inputs. Failed presentation retires previous actions,
pending copy and status. Version values preserve the native missing-versus-empty
distinction. The model does not parse release channels or validate updates.

- **Mac** supplies the exact display name from BrowserDistribution. The
  Nightly bundle gets Aven Nightly. All other bundles, including development,
  get Aven. Do not derive the name from the app filename. Missing short
  version uses Development. An absent engine produces the interface preview
  line. The native owner must retain the private-source substitution,
  attached-sheet guard and feedback checks for both source and presenter.
  Chromium targets the current profile when an engine is present and the
  system otherwise. Acknowledgments opens a sheet. The separate browser
  information command is outside About.
- **Windows** always shows Aven. An empty installed version uses Development
  preview. The host supplies Chromium's version and the binary's ARM64 or
  x64 build target. Acknowledgments is an expander. Only Windows offers a
  copy button. The three LF-separated version lines are the entire payload,
  without the separate copyright or trailing newline.

Use `details` for rendering and resolve `intent` at dispatch. The typed
targets identify capabilities only. Native owners must recheck admission
and handle actions immediately, including the fixed Chromium destination.
No sheet, external link, feedback or notice is opened here.

Call `begin_copy` once per Windows click and keep its request handle for
that operation. Resolve `copy_text` immediately before the native operation.
Report `Copied` or `Failed` through `complete_copy` on the same owner.
Only the pending request can update the polite status. A retry retains
the prior status until completion and gets fresh authority even if the
versions are identical. Replies from a retired presentation, a peer or a
completed request leave a newer pending request untouched.

## Implementation evidence

Reviewed Aven `75adc8e8` on 31 December 2026. The basis was the existing
[About behavior](../../docs/UI_BEHAVIOR.md#about-aven-and-acknowledgments),
[design](../../DESIGN.md), [AboutView](../../platforms/macos/Sources/AvenUI/AboutWindow.swift),
[Mac owner](../../platforms/macos/Sources/AvenUI/AvenWindow.swift),
[distribution selector](../../platforms/macos/Sources/AvenKit/BrowserDistribution.swift),
[Windows About](../../platforms/windows/WinUI/AppRelease.h),
[retained release display](../../platforms/windows/WinUI/AvenView.h) and
[installed release publication](../../platforms/windows/chromium/window.cc).
AvenCore and AvenKit retain release policy. QUI-593 covered the model only. Artwork, text selection, assistive announcements, external
actions and native window behavior remain unverified by this slice.

[Six synthetic tests](../../platforms/desktop/about-view/tests/model.rs)
exercise both hosts, fallbacks, typed targets, exact copy text, retries,
cross-window replies and invalid replacement. From the crate on the Mac
host these checks passed, including cross-checking the Windows ARM64 target.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
```
