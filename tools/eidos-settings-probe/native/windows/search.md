# Hidden WinUI Settings header · QUI-592

**Closed header and separate visible popup verified. Hidden popup blocked.** Keep the popup-enabled
executable out of hidden runs pending qualification of window activation.
The two independent entry points share [control checks](SettingsSearchFixture.h).
[SettingsClosedHost.cpp](SettingsClosedHost.cpp) mounts the inactive
[shared Windows header](../../../../platforms/desktop/settings-view/src/header.rs)
in one 640 × 360 DIP WinUI root. The fixture uses the existing hidden
window, activation guard and watchdog in WinFixture.h. No profile,
browser, Settings navigation, keyboard injection or focus request runs.

The [synthetic frames](../../../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl)
come from the [Settings search owner](../../../../plans/eidos/settings-search.md).
The owner UUIDs are independently fixed in the host. The host passes exact
lines without line endings. Zero bytes revoke the header.

The [closed factory](../SearchProbe.h) accepts only frames 2 and 5 followed
by clear. It never requests suggestions. A property observer fails the run
if popup visibility changes. The probe invokes Back at revision 2, verifies
immediate consumption and its one deferred scoped delivery, then checks
replacement and clear. It checks native editor identity, availability,
placeholder, accessibility name, query, glyph and maximum list height.

## Full sequence for the separate visible exercise

[SettingsSearchHost.cpp](SettingsSearchHost.cpp) retains the separate full
sequence and its strict assertions. These are intended checks.

- Inspect the same AutoSuggestBox before, during and after the sequence.
  Check its name, placeholder, enabled state, empty text and selection policy.
- Inspect the first two ordered native list items and disabled Back.
  Request closure through the public suggestion-list property. Check
  the open and dismissal callbacks and release of the item source.
- Invoke Back at revision 2 through a ButtonAutomationPeer. Check immediate
  consumption and one deferred action for the original window and session.
- Replace the disabled, noninteractive empty message with two new choices
  before the dispatcher settles. Check item identities, names and order.
  Reject any action from the retired Back button, invoking its automation
  peer only if still enabled. Check closure and retirement through frame 5
  and clear.

Visibility markers describe the control property. They cannot establish
visible popup placement or accessibility with a screen reader. The hidden
host does not synthesize native SuggestionChosen, QuerySubmitted, user text
or Escape. Native keyed acceptance, stale popup gestures, IME and interactive
focus remain unverified. No renderer workaround or production route is used.

## Current fixture · QUI-903

The first search frame now names Aven Armour. Its five-line input has
SHA-256 31f1d82abe922c01c7203a3a43d523cc716684b5248c795d98e199ccc20fbbb1 after
normalizing line endings. The [generator test](../../../tests/test_settings_search_frames.py)
checks the emitted UTF-8 bytes and rejection of the earlier title.
Keep the earlier run below tied to its recorded fixture and Eidos version.
Generate fresh headers inside the supervised build session before
compiling either host. Only the closed test is eligible for a hidden run.

## Historical reproduction

Follow the [Settings cross-build](README.md#cross-build) on macOS with the
closed search factory archive, Eidos #33, output directory `.local/closed-win`,
`SettingsClosedHost.cpp` and `SettingsClosedHost.exe`. Before compilation
include the generated header directory.

```python
import subprocess

fixtures = root / "platforms/desktop/settings-view/tests/fixtures"
subprocess.run([sys.executable, "-B", source.parent / "search_frames.py", fixtures, out], check=True)
includes.insert(0, out)
```

Stage the same verified 53 runtime files and the [approved icon font and
license](../../../../assets/icons/README.md) as AvenIcons.ttf and
AvenIcons-LICENSE.txt. The probe checks the regular Back glyph from
`platforms/desktop/icons/aven_font_icons.h` and its decorative treatment.
Run without arguments, console or activation in the isolated ARM64 guest.
Require exit 0, empty stdout and the following stderr line after shutdown.

```text
PASS: WinUI closed Settings header, icons, Back and clear
```

## Provenance · 31 December 2026

Aven draft `076d01d0` supplied the synthetic Windows search sequence and
hidden host conventions. Eidos #31 `40f6ba2847623c399316f386f8cad51fa3e2679a`
supplied the WinUI backend, including deferred property observation and
row identity handling in `backends/windows/suggestions.h`.

### Failed popup attempts

- `63b7320e` with factory `d1973d0a` failed the open-list assertion.
  Executable SHA-256 `814c00d7376f8f1b087980612fac70d91e7d71997e2a8b49c5f985d87a12f1b6`.
- `2e904dfd` with the same factory recorded a loaded and enabled field,
  a loaded root, XamlRoot present, two items and a closed list. It received
  `hidden:1`. After dispatcher settlement the source was absent. The guard
  then reported unexpected activation after the dismissal checkpoint.
  The exact activation trigger remains unknown. Executable SHA-256
  `c89e9c581974539e1e97313a5758830d1d0b82b8e0e3e36bdf83bd8225786562`.

Both guest processes exited unsuccessfully. Both temporary copies and
transfers were retired. The observed initial closure is consistent with
the #31 backend applying suggestions before synchronizing enabled state.
The #33 backend changes that order. The full popup executable was
cross-linked only on #33. Popup activation in a hidden host remains unresolved.

### Windows ARM64 evidence

Mac cross-build at Aven `872ee409e0879ed3bb27b5b902a53f6defd11da7`,
factory `d907193cad3226cee711812c1f63f9d3a64e4980`, Eidos #33
`d4b3c21d070b9e9a6bf92a944929949055fbaf92`. The closed executable
passed twice with the exact stderr marker above, exit 0 and no stdout.
The Back glyph was U+F018. The search icon was U+F132 in the packaged
Aven font at 15 DIP with text scaling disabled. The maximum list height
property was 320 DIP. This verifies assigned properties only.

| Input | SHA-256 |
| --- | --- |
| Synthetic JSONL | `27e7b4a1347a485fbf7bb168ef32d843bdf021bcd830c8cb71af2035cb79d0a9` |
| Windows archive | `e4b517c0d22b0ab9f2c877f9ced75a1be22694789f1b7a9bdf8c36754614c3bd` |
| SettingsClosedHost.exe | `1573bc1c80eacbb2be0e635ee798855017d9e0f32c2463bc3f0b035b0a79e5a1` |
| Non-GUI test executable | `01634839da8fe866d02ddddfa15d7cadb8020c9d0413d3d3869bb383b7846d1f` |

The [Rust factory tests](../../tests/host.rs) ran separately as a Windows
console executable with only the `search_` filter. On #33 both runs passed
five tests each with ten filtered out. The tests feed synthetic ABI events
for a keyed submission, duplicate and stale rejection, empty state, Enter,
Back, edit, dismissal, wrong scope, sequence and the closed-only factory.
An earlier pass at Aven `d70e8de2` and Eidos #32
`495a87d789169e2d8d34e43038f0e011ac06275d` passed the four pre-existing
search tests twice with ten filtered out. Console SHA-256
`dfc2bd53dc1add88e18ad31235b4896e40760ef053931046e22bbbf314003dc3`.
All console runs returned zero. Guest copies and transfers were retired.

### Separate visible guest run · 31 December 2026

With explicit approval for the idle Windows ARM64 VM, a standalone visible
fixture passed twice. Both processes returned zero with empty stdout. Each
opened with two correctly named items and retained both after dispatcher
settlement. The callback sequence was `visible:1`, `hidden:1`, the exact
revision 2 Back action and `visible:4`. Programmatic dismissal cleared the
source. The inert empty item was replaced by two choices, still present
after settlement. Frame 5 closed the list and clear disabled the editor.
The field's reported focus state was 0 at every logged checkpoint. These
runs did not test keyboard or pointer selection, native submission of a
chosen suggestion, IME or Escape. They do not identify the earlier
activation trigger. The hidden host must still reject activation.

#### Reproduction in a separately approved visible guest

Use Aven `84265e9afcfdbd3d32829f25d2634fd27e150fbc` with the #33 pin
above. Rust factory inputs match `d907193c`. The integrated `75adc8e8`
differs in the probe README only across the Settings and Find probes and
desktop components. Build on the Mac with
`CARGO_TARGET_DIR="$PWD/.local/settings-target" cargo build -j4 --manifest-path tools/eidos-settings-probe/Cargo.toml --offline --locked --lib --target aarch64-pc-windows-msvc`.
Verify the same 14 strong factory and runtime symbols. The build used a
fresh Cargo target and the hash-checked #33 backend object from the closed run.

Generate `SearchFrames.h` as above after creating the temporary source.
Use this standalone source recipe from the repository root. It preserves
the full sequence, callbacks, assertions and self-close. Neither the
tracked hidden test nor its guard is modified.

```python
from pathlib import Path
p=Path("tools/eidos-settings-probe/native/windows/SettingsSearchHost.cpp")
src=p.read_text()
host=Path("tools/eidos-find-probe/native/WinFixture.h").read_text()
metadata=host[host.index("template <class Probe>\nstruct HiddenHost"):host.index("  void Later(")].replace("HiddenHost","VisibleSettings")
visible=metadata+'''  void Later(void (Probe::*step)()) {
    Require(panel.DispatcherQueue().TryEnqueue(
                winrt::Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [this, step] {
                  try {
                    Require(window.Visible(), "visible probe is not shown");
                    (static_cast<Probe*>(this)->*step)();
                  } catch (...) {
                    Error(winrt::to_hresult());
                  }
                }),
            "dispatch failed");
  }
  void OnLaunched(const xaml::LaunchActivatedEventArgs&) {
    try {
      this->DispatcherShutdownMode(xaml::DispatcherShutdownMode::OnExplicitShutdown);
      this->Resources().MergedDictionaries().Append(controls::XamlControlsResources{});
      window = xaml::Window();
      window.Title(L"Aven synthetic Settings search verification");
      panel = controls::StackPanel();
      window.Content(panel);
      static_cast<Probe*>(this)->Mount();
      phase = "visible Settings launch";
      window.Activate();
      Later(&Probe::Exercise);
    } catch (...) {
      Error(winrt::to_hresult());
    }
  }

  void Shutdown() {
    phase = "visible Settings shutdown";
    window.Content(nullptr);
    panel = nullptr;
    window.Close();
    window = nullptr;
    completed = true;
    xaml::Application::Current().Exit();
  }
};

'''
src=src.replace('struct Probe : HiddenHost<Probe>',visible+'struct Probe : VisibleSettings<Probe>')
src=src.replace('int wmain() {\n  RunHidden<Probe>();','''int wmain(int argc, wchar_t** argv) {
  if (argc != 2 || std::wstring_view(argv[1]) != L"--visible-synthetic-settings") return 64;
  OwnedFixtureWatchdog watchdog;
  try {
    winrt::init_apartment(winrt::apartment_type::single_threaded);
    xaml::Application::Start([](auto const&) { winrt::make<Probe>(); });
  } catch (...) { Error(winrt::to_hresult()); }
  Require(completed, "visible probe exited early");''').replace('PASS: WinUI Settings','PASS: WinUI visible Settings')
assert 'RunHidden' not in src and 'HiddenHost' not in src
out=Path('.local/visible-win')
out.mkdir(mode=0o700)
(out/'VisibleSettingsProbe.cpp').write_text(src)
```

Use the same Mac ARM64 WinUI compile and console link as above, with
`.local/visible-win` for output and the native Windows probe directory
second in the include list after that output. Compile only
`VisibleSettingsProbe.cpp` as the client and link its object, the backend
object and the rebuilt archive in that order. Verify the staged executable
and app-local runtime, font and license against their preflight digests.

In a fresh owned guest staging directory use `VisibleSettingsProbe.exe`
with the sole argument `--visible-synthetic-settings`, otherwise it exits
64. Use a normal window style, no shell, error dialog or console, redirected
streams, closed stdin and the system directory as PATH. Only this fixture
activates its own titled window. It requires visibility at each dispatcher
step and retains the owned watchdog. Wait up to 25 seconds for process exit.
Check the exact marker below and retire only identity-checked temporary
copies after exit. Both guest copies and the host transfer were retired.

```text
PASS: WinUI visible Settings search rows, dismissal, Back and clear
```

| Artifact | SHA-256 |
| --- | --- |
| Temporary source | `f781a7900e15390b77f29f57a54dfab907348de7e93f87d500a3f13e04da0465` |
| Rebuilt archive | `c4e4639d5da3e6159bc8a6ce2af451ddcda5e9583b5af5ca29b8ee72a8fbb2b1` |
| Backend object | `84f1a7a89b2da797cf406c4c3bb1d4bfb7345ee678cbc5735a402e7fc6c71472` |
| VisibleSettingsProbe.exe | `f8e6eed0ca2eeba52c2124437680011b8d4c34a108d5c1e57cb51f38a2523c2a` |
