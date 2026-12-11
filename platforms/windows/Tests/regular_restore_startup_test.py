"""Compile actual startup methods against synchronous/asynchronous restore peers."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source_path: Path | None = None) -> None:
    source = (source_path or ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    begin = "bool BeginRegularRestore()" if "bool BeginRegularRestore()" in source else "void BeginRegularRestore()"
    methods = "\n".join(body(source, marker) for marker in (begin, "void NativePrimaryReady(bool ready)"))
    if "void CompletePrimaryStartup()" in source:
        methods += body(source, "void CompletePrimaryStartup()")
    else:
        methods += "void CompletePrimaryStartup() {}"
    finish = body(source, "void RestoreNextRegularWindow()")
    finish = finish[: finish.index("    if (regular_generation_")] + "  }"
    methods += finish + body(source, "void FailRegularRestore()")
    harness = r"""
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
#define IS_WIN 1
#define BUILDFLAG(value) value
namespace base {
struct FilePath { std::string value; std::string AsUTF8Unsafe() { return value; } };
struct CommandLine {
  std::vector<std::string> args;
  static CommandLine* ForCurrentProcess() { static CommandLine command; return &command; }
  const auto& GetArgs() { return args; }
};
}
struct GURL { std::string value; };
bool IsPageURL(const GURL& url) { return !url.value.empty(); }
struct Layout { int primary_frame = 8; std::vector<int> windows; bool primary_hidden = false; };
struct Window {
  struct Weak { Window* self; Window* GetWeakPtr() { return self; } } weak_{this};
  bool supported = true, available = true, busy = false, admit_busy = true;
  int pages = 0, submits = 0, focus = 0, notices = 0, warnings = 0, closed = 0;
  bool parked = false;
  std::optional<Layout> layout;
  std::vector<int>* order = nullptr;
  int identity = 0;
  std::function<void()> busy_changed;
  bool SupportsMultipleRegularWindows() { return supported; }
  auto ReadRegularWindowLayout() { return layout; }
  bool SetRegularRestoreBusy(bool value) {
    busy = value;
    if (value && busy_changed) busy_changed();
    return !value || admit_busy;
  }
  void RestoreTabs() { assert(!busy); ++pages; if (order) order->push_back(identity); }
  void RestoreRegularWindowTabs() { ++pages; if (order) order->push_back(identity); }
  void Submit(GURL, bool) { assert(!busy); ++submits; }
  int active() { return pages; }
  void FocusRegularTabWhenActive(int) { assert(!busy); ++focus; }
  void ShowStartupPrivateStorageNotice() { ++notices; }
  void ParkRegularWindow() { parked = true; }
  void ReconcileRegularPageHosts() { assert(!busy); }
  void RequestWindowClose() { ++closed; }
  void ShowRegularWindowWarning(std::u16string, std::u16string) { ++warnings; }
};
struct Parts {
  bool primary_closed_ = false, restoring_regular_ = false, regular_restore_failed_ = false;
  bool primary_parked_ = false, external_ready_ = false;
  int primary_frame_ = 0, wake = 0;
  size_t restored_index_ = 0;
  std::shared_ptr<Window> window_ = std::make_shared<Window>();
  struct Entry { std::shared_ptr<Window> window; bool restored = true, native_requested = true; };
  std::map<int, Entry> regular_windows_;
  std::vector<Window*> retired_regular_windows_;
  std::optional<Layout> saved_regular_layout_;
  auto Windows() {
    std::vector<std::shared_ptr<Window>> result{window_};
    for (auto& [id, entry] : regular_windows_) result.push_back(entry.window);
    return result;
  }
  void WindowClosed() { primary_closed_ = true; }
  void WakeExternal() { ++wake; }
ACTUAL_METHODS
};
int main() {
  // The main native window must not claim saved secondary pages before owners exist.
  Parts pending;
  pending.window_->layout = Layout{8, {1}, false};
  base::CommandLine::ForCurrentProcess()->args = {"https://fixture.invalid/startup"};
  pending.NativePrimaryReady(true);
  assert(pending.restoring_regular_ && pending.window_->busy);
  assert(pending.window_->pages == 0 && pending.window_->submits == 0);
  assert(pending.window_->focus == 0 && pending.window_->notices == 0 && pending.wake == 0);
  auto child = std::make_shared<Window>();
  std::vector<int> order;
  pending.window_->order = child->order = &order;
  child->identity = 1;
  child->busy = true;
  pending.regular_windows_[1] = {child};
  pending.restored_index_ = 1;
  pending.RestoreNextRegularWindow();
  assert(!pending.restoring_regular_ && !pending.window_->busy && !child->busy);
  assert(child->pages == 1 && order.front() == 1);
  assert(pending.window_->pages >= 1 && pending.window_->focus == 1 && pending.window_->notices == 1);
  assert(pending.external_ready_ ? pending.wake == 1 : pending.window_->submits == 1);
  for (int scenario = 0; scenario != 6; ++scenario) {
    Parts parts;
    if (scenario == 0) parts.window_->supported = false;
    if (scenario == 2) parts.window_->layout = Layout{};
    if (scenario == 3) parts.primary_closed_ = true;
    if (scenario == 4) parts.window_->layout = Layout{8, {1}, false};
    if (scenario == 5) { parts.window_->layout = Layout{8, {1}, false}; parts.window_->admit_busy = false; }
    parts.NativePrimaryReady(scenario != 1);
    if (scenario == 4) {
      assert(parts.window_->pages == 0);
      auto unopened = std::make_shared<Window>();
      parts.regular_windows_[1] = {unopened, true, false};
      parts.FailRegularRestore();
      assert(parts.regular_windows_.empty() && parts.retired_regular_windows_.size() == 1);
    }
    if (scenario == 1 || scenario == 3) {
      assert(parts.window_->pages == 0 && parts.window_->notices == 0);
    } else {
      assert(parts.window_->pages == 1 && parts.window_->focus == 1 && parts.window_->notices == 1);
      assert(!parts.window_->busy);
      assert(parts.window_->warnings == (scenario >= 4 ? 1 : 0));
    }
  }
}
""".replace("ACTUAL_METHODS", methods)
    with tempfile.TemporaryDirectory(prefix="aven-restore-startup-") as directory:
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
    print("Actual startup ordering, deferred launch, failure and empty-layout cases: PASS")


if __name__ == "__main__":
    import sys

    main(Path(sys.argv[1]) if len(sys.argv) > 1 else None)
