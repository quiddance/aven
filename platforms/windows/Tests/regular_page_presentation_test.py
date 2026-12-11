"""Exercise the actual paint/focus gates with an independently opened Settings window."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source_path: Path | None = None) -> None:
    source = (source_path or ROOT / "platforms/windows/WinUI/window.cpp").read_text()
    methods = "\n".join(
        body(source, marker)
        for marker in (
            "bool CanPresentRegularPages(HWND owner) const",
            "bool CanUsePageHistory(HWND owner) const",
            "bool CanRestorePageFocus(HWND owner) const",
        )
    )
    harness = r"""
#include <cassert>
#include <memory>
using HWND = int;
bool enabled = true, visible = true, minimized = false;
bool IsWindowEnabled(HWND) { return enabled; }
bool IsWindowVisible(HWND) { return visible; }
bool IsIconic(HWND) { return minimized; }
struct View {
  bool presentation = true;
  bool CanPresentRegularPages() const { return presentation; }
  bool CanUsePageHistory() const { return true; }
  bool CanRestorePageFocus() const { return true; }
};
struct Window {
  HWND hwnd_ = 1;
  bool primary_ready_ = true, primary_close_queued_ = false;
  bool regular_close_queued_ = false, island_ = true, unload_dialog_ = false;
  bool full_regular_window_ = false, restore_regular_window_ = false;
  std::unique_ptr<View> view_ = std::make_unique<View>();
  struct Settings { bool shown = false; bool open() const { return shown; } } settings_;
  struct QuickView { int context = 0, key = 0; };
  std::unique_ptr<QuickView> pinned_quick_view_;
  bool OwnsPinnedQuickView(int, int) const { return false; }
  bool Windowed() const { return true; }
ACTUAL_METHODS
};
int main() {
  Window window;
  assert(window.CanPresentRegularPages(1));
  window.settings_.shown = true;
  // Settings owns input without replacing or covering the page's native host.
  assert(window.CanPresentRegularPages(1));
  assert(!window.CanUsePageHistory(1));
  assert(!window.CanRestorePageFocus(1));
  window.settings_.shown = false;
  assert(window.CanPresentRegularPages(1));
  assert(window.CanUsePageHistory(1));
  assert(window.CanRestorePageFocus(1));
  assert(!window.CanPresentRegularPages(0));
  assert(!window.CanPresentRegularPages(2));
  for (bool* gate : {&window.primary_close_queued_, &window.regular_close_queued_,
                     &window.unload_dialog_}) {
    *gate = true;
    assert(!window.CanPresentRegularPages(1));
    *gate = false;
  }
  for (bool* gate : {&window.primary_ready_, &window.island_, &enabled,
                     &visible, &window.view_->presentation}) {
    *gate = false;
    assert(!window.CanPresentRegularPages(1));
    *gate = true;
  }
  minimized = true;
  assert(!window.CanPresentRegularPages(1));
  minimized = false;
  window.view_.reset();
  assert(!window.CanPresentRegularPages(1));
}
""".replace("ACTUAL_METHODS", methods)
    with tempfile.TemporaryDirectory(prefix="aven-page-presentation-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-fsanitize=address,undefined",
                "-fno-omit-frame-pointer",
                str(path / "test.cc"),
                "-o",
                str(path / "test"),
            ],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Actual page presentation, Settings focus isolation and unavailable-owner gates: PASS")


if __name__ == "__main__":
    import sys

    main(Path(sys.argv[1]) if len(sys.argv) > 1 else None)
