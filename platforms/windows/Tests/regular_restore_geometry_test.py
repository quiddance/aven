"""Check the native saved-frame conversion and fitting against a controlled monitor."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    ui = (ROOT / "platforms/windows/WinUI/window.cpp").read_text()
    show = body(native, "void ShowFullRegularWindow(")
    conversion = show[show.index("const auto normal =") : show.index("const PrimaryPlacementApi::Moved moved")]
    harness = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
#include <utility>

using LONG = int32_t;
using UINT = uint32_t;
struct RECT { LONG left, top, right, bottom; };
struct MONITORINFO { UINT size; RECT rcWork; };
constexpr int MONITOR_DEFAULTTONEAREST = 2;
int MonitorFromRect(const RECT*, int flag) {
  assert(flag == MONITOR_DEFAULTTONEAREST);
  return 1;
}
bool GetMonitorInfoW(int, MONITORINFO* info) {
  info->rcWork = {0, 0, 1600, 900};
  return true;
}
int MulDiv(int value, UINT dpi, int units) { return value * dpi / units; }
namespace desktop::appearance { constexpr int kMinimumWindowHeight = 400; }
namespace winui::BrowserTitleBar { constexpr int kMinimumWindowWidth = 600; }

struct PrimaryWindowPlacement { double x, y, width, height; };
enum class RegularWindowOpenMode { kNewWindow, kRestore };
struct Ready { void Run(bool) { assert(false && "invalid geometry aborted restoration"); } };
NATIVE_CONVERSION
FIT_FRAME

void restore(PrimaryWindowPlacement saved, bool expect_default) {
  std::optional<PrimaryWindowPlacement> frame = saved;
  auto mode = RegularWindowOpenMode::kRestore;
  Ready regular_child_ready_;
  CHILD_CONVERSION
  assert(normal.has_value() != expect_default);
  if (normal) {
    const auto initial = FitPrimaryFrame(*normal, 0);
    assert(initial);
    const auto fitted = FitPrimaryFrame(*initial, 144);
    assert(fitted && fitted->left >= 0 && fitted->right <= 1600);
    assert(fitted->top >= 0 && fitted->bottom <= 900);
    assert(fitted->right - fitted->left >= 900 && fitted->bottom - fitted->top >= 600);
  }
}
int main() {
  restore({-2900, 1400, 1200, 780}, false);
  restore({3500, 1200, 5000, 3000}, false);
  restore({-10, -100, 8, 20}, false);
  restore({0, 0, 0.1, 800}, true);
  restore({2147483640, 30, 1200, 800}, true);
  restore({-1e12, 30, 1200, 800}, true);
}
"""
    harness = (
        harness.replace("NATIVE_CONVERSION", body(native, "std::optional<RECT> NativePrimaryFrame("))
        .replace("FIT_FRAME", body(ui, "std::optional<RECT> FitPrimaryFrame("))
        .replace("CHILD_CONVERSION", conversion)
    )
    with tempfile.TemporaryDirectory(prefix="aven-restore-geometry-") as directory:
        path = Path(directory)
        source = path / "test.cc"
        source.write_text(harness)
        executable = path / "test"
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", source, "-o", executable],
            check=True,
        )
        subprocess.run([executable], check=True)
    print("Regular restore fallback, lost monitor and DPI fitting: PASS")


if __name__ == "__main__":
    main()
