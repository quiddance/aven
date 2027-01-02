# Windows ARM64 combined host · QUI-511

On 31 December 2026 the Mac host built Aven `022034f4` against a clean
[Eidos #16](https://github.com/quiddance/eidos/pull/16) sibling. The
[combined crate](Cargo.toml) keeps Folio as the default factory. The
[WinUI presentation consumer](../presentation/FindPresentation.cpp)
requests `aven_find_presented_create` explicitly, so it can link the same
combined crate as the Mac template experiment.

## Reproduce from the Aven root

Use the Mac [WinUI toolchain and guest staging procedure](../native/README.md#winui)
with cached dependencies, both ARM64 Rust targets and a private build directory.
The feature on the dependency enables the Apple variant without enabling
Find's competing default factory.

```sh
set -e
test "$(git -C ../eidos rev-parse HEAD)" = 51130b8ad168589a6e1099be2fe72863c9c02ab7
test -z "$(git -C ../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/.local/combined-target"
probe=tools/eidos-find-probe/combined/Cargo.toml
feature=aven-find-probe/apple-templates
cargo tree --offline --locked --manifest-path "$probe" --features "$feature" -i eidos
for target in aarch64-pc-windows-msvc aarch64-apple-darwin; do
  cargo build --offline --locked --manifest-path "$probe" --features "$feature" --target "$target" --lib
done
archive="$CARGO_TARGET_DIR/aarch64-pc-windows-msvc/debug/aven_combined_probe.lib"
"$EIDOS_LLVM_BIN/llvm-nm" --defined-only --extern-only "$archive" |
  grep -E ' (eidos_app_create|aven_lorica_privacy|aven_lorica_page|aven_find_create|aven_find_presented_create|eidos_ui_updates)$'
```

Require a single Eidos package and one definition per listed symbol.
Use the linked WinUI Python recipe with these substitutions before compilation.

```python
source = Path("tools/eidos-find-probe/presentation/FindPresentation.cpp").resolve()
archive = Path(".local/combined-target/aarch64-pc-windows-msvc/debug/aven_combined_probe.lib").resolve()
```

Name the output `FindPresentation.exe`. Build the backend and consumer with
the same #16 checkout. Stage the [icon font and license](../presentation/README.md)
with the app-local runtime. Run hidden without activation, require the full
[30-step sequence](../presentation/README.md#mounted-winui-width-boundary--qui-547),
success line and exit 0. Use the standalone Find crate with
`--features apple-templates` for [find_host.cpp](../native/find_host.cpp).
That consumer passes a null factory and needs Find as the default.

## Results and limits

- The combined archive passed the symbol check. Its mounted Find row passed
  all 30 steps, including button names, glyphs, enabled states, count
  announcements and width transitions. DirectWrite found three distinct
  button glyphs. The standalone consumer passed two-root routing and disposal.
- The Mac host also built test binaries with `cargo test --tests --no-run`
  using the corresponding manifests and features, offline and locked, with
  the ARM64 MSVC target, host LLD and ARM64 MSVC, UCRT and Windows SDK libraries.
  The guest listed and ran them with one test thread. All 20 passed, including
  11 Find unit, six surface, two selection and one combined
  [four-root snapshot test](tests/factories.rs). The last checks logical
  routing. Only Find was mounted in the combined WinUI run.
- A separate synthetic diagnostic called `TextBox.Select(1, 1)` on 東京
  at the first width of each theme. The unfocused editor retained 京 at
  start 1 and length 1 through all ten nonempty steps per theme. This
  diagnostic used a temporary consumer and did not exercise
  [focus and select all](https://github.com/quiddance/eidos/blob/51130b8ad168589a6e1099be2fe72863c9c02ab7/backends/windows/focus.h#L105-L121).
- The [presentation source](../src/presentation.rs) gates template images
  and selected-text foreground inheritance on macOS. Windows uses the
  packaged Aven glyphs and native text selection. The Windows backend
  source was unchanged from Eidos #13. No focused selection colors,
  keyboard repeat, live IME, browser, pixel comparison or shipping
  compatibility were verified here.

## Combined selection build and paired snapshots · QUI-511

On 31 December 2026 the Mac host built Aven
`212064e7d28e1ca68d2b7da0f826d74b9a2cfff3` against clean
[Eidos #17](https://github.com/quiddance/eidos/pull/17) at
`b25384ab0e3d75af01814d74b1f19e0de76962c7`. Repeat the build above
with this sibling revision and `feature=aven-find-probe/apple-submit-selection`
on both ARM64 targets. Cargo resolved one Eidos package. The Windows
archive defined each of the six symbols once. Folio retained the default
factory. Use the [Windows collector](../visual/windows/README.md) with
that combined archive, the same #17 headers and backend, and Python 3.14
for the strict paired checker. Its native reference inputs and icon assets
matched fetched main `a3cfd503a83a29eeb315b8295dae404918f97a3d`.

| Artifact | SHA-256 |
| --- | --- |
| Apple ARM64 archive | `df31a78f73052944f7c68f1923d2ceca96bac130195fce871b171cfb23ab192f` |
| Windows ARM64 archive | `55cef64f99f06acaf9a8170622b15868cae3814f23ba064fc158416fe989e75b` |
| Windows collector | `2fea8a6dc4731de87a6ded40f6db0082aece2d6896edcdd6671c60290d0d977f` |

The environment and required frame sets matched the #16 run. A transport
failure returned no frames before the first panel run. The guest had no
staged copy or collector process before resuming. All eight hidden runs
then exited successfully, with 24 frames each. Both strict paired checks
exited 1. Cells show changed frames / changed pixels / maximum channel delta.

| Setup | Main vs candidate | Repeat vs repeat | Main stability | Candidate stability |
| --- | --- | --- | --- | --- |
| Fresh | 2 / 2 / 8 | 1 / 1 / 8 | 3 / 3 / 10 | 2 / 2 / 10 |
| Mounted | 16 / 2,368 / 219 | 15 / 2,367 / 219 | 0 / 0 / 0 | 1 / 1 / 10 |

Each of the four candidate streams differed from its corresponding #16
stream by one pixel. Fresh differed at light short 249 DIP on the first
run and dark empty 250 DIP on repeat. Mounted differed at light empty
250 DIP in both runs. The mounted query color discrepancy persists.
No additional multi-pixel difference appeared. These are static synthetic
samples from two build configurations. They establish neither exact parity
nor a causal effect of the Apple feature. No baseline was promoted.
