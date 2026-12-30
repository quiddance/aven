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
