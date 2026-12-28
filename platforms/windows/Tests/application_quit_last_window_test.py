"""Exercise actual last-window close routing without changing ordinary window close."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source_root: Path | None = None) -> None:
    root = source_root or ROOT / "platforms/windows/chromium"
    method = body((root / "application_quit_native.h").read_text(), "bool RequestLastRegularWindowQuit()")
    source = (root / "window.cc").read_text()
    start = source.index("  void OnAction(Action action, size_t index) {")
    dispatch = source[start : source.index("    if (native_spaces_.open)", start)]
    dispatch += "    ++ordinary_closes;\n  }"
    switch = body(source, "bool PrepareSpaceSwitch() override").replace(" override", "")
    harness = r"""
#include <algorithm>
#include <cassert>
#include <vector>
enum class Action { kCloseWindow, kOther };
struct WindowsWindow;
struct Weak {
  WindowsWindow* value;
  WindowsWindow* get() const { return value; }
  explicit operator bool() const { return value; }
};
struct WindowsWindow {
  bool application_quit_ui_ = true, pinned_settings_shortcut_icon_ = true;
  bool owned = true, busy = false, parked_ = false, accept_quit = true;
  int quit_requests = 0, ordinary_closes = 0;
  bool saved = true, visible = true;
  bool FlushLocalFolios() { return saved; }
  bool FinishPinnedSpaceEdit() { return FlushLocalFolios(); }
  bool NativeMediaOpen() { return false; }
  struct { bool open = false; } native_spaces_;
  void CloseNativeMediaPreview(bool, bool) { assert(false); }
  void ClosePinnedLibrary(bool) { visible = false; }
  void ClosePinnedChildDownloads() {}
  void ClosePinnedPageActions(bool) {}
  ACTUAL_SWITCH
  std::vector<Weak> owners;
  WindowsWindow() : owners{{this}} {}
  bool IsPinnedRegularOwner() { return owned; }
  bool RegularRestoreBusy() { return busy; }
  auto RegularWindowOwners() { return owners; }
  int RegularApplicationQuitSource() { return 4; }
  bool BeginScopedApplicationQuit(int source, bool restart = false) {
    assert(source == 4 && !restart); ++quit_requests; return accept_quit;
  }
ACTUAL_METHOD
ACTUAL_DISPATCH
};
int main() {
  {
    WindowsWindow window, other;
    window.owners.push_back({&other});
    window.saved = false;
    window.OnAction(Action::kCloseWindow, 0);
    assert(!window.ordinary_closes && !window.quit_requests);
    assert(!window.PrepareSpaceSwitch() && window.visible);
    window.saved = true;
    assert(window.PrepareSpaceSwitch() && !window.visible);
    window.OnAction(Action::kCloseWindow, 0);
    assert(window.ordinary_closes == 1);
  }
  for (int scenario = 0; scenario != 9; ++scenario) {
    WindowsWindow window, other;
    if (scenario == 1) window.owners.push_back({&other});
    if (scenario == 2) { other.parked_ = true; window.owners.push_back({&other}); }
    if (scenario == 3) window.owners.push_back({nullptr});
    if (scenario == 4) window.owners.clear();
    if (scenario == 5) window.busy = true;
    if (scenario == 6) window.owned = false;
    if (scenario == 7) window.application_quit_ui_ = window.pinned_settings_shortcut_icon_ = false;
    if (scenario == 8) window.accept_quit = false;
    window.OnAction(Action::kCloseWindow, 0);
    const bool quit = scenario == 0 || scenario == 2 || scenario == 8;
    assert(window.quit_requests == quit);
    assert(window.ordinary_closes == !quit);
    window.OnAction(Action::kOther, 0);
    assert(window.quit_requests == quit);
  }
}
""".replace("ACTUAL_METHOD", method).replace("ACTUAL_DISPATCH", dispatch).replace("ACTUAL_SWITCH", switch)
    with tempfile.TemporaryDirectory(prefix="aven-quit-last-window-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Last regular close, parked primary, extra/busy/missing owners and refused quit: PASS")


if __name__ == "__main__":
    main()
