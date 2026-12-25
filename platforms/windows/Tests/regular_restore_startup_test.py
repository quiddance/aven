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
    methods += body(source, "void RegularClosed(uint64_t generation)")
    if "bool PrimaryIsOrWillBeParked() const" in source:
        methods += body(source, "bool PrimaryIsOrWillBeParked() const")
    routing = body(source, "std::optional<int32_t> Desktop::RegularPageHost(")
    harness = r"""
#include <cassert>
#include <cstdint>
#include <deque>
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
template<typename T> using WeakPtr = std::shared_ptr<T>;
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
struct Window;
using Desktop = Window;
struct Parts;
struct RegularWindow;
struct Workspace;
struct Window {
  Parts* parts_ = nullptr;
  std::optional<int32_t> RegularPageHost(
      const std::string&, const std::vector<base::WeakPtr<Desktop>>&, bool) const;
  Workspace* swift_workspace_ = nullptr;
  std::shared_ptr<RegularWindow> regular_window_;
  bool closing_ = false;
  bool IsRegularChild() const { return !!regular_window_; }
  bool foreground = false;
  bool RegularWindowHasForeground() const { return !regular_window_ || foreground; }
  bool RegularBrowsingContainerAvailable() const { return true; }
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
  bool can_focus = true;
  int raised = 0;
  void ActivateRegularWindow() { ++raised; parked = false; }
  bool CanTraversePageFocus() const { return can_focus; }
  void RefreshAfterChildClose() {}
  void Update() {}
  void ApplicationCloseRetired(bool) {}
  void RestoreTabs(bool request_focus = true) {
    assert(!busy && (raised == 0 || !request_focus));
    ++pages;
    if (order) order->push_back(identity);
  }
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
  bool PrimaryCloseComplete() const { return primary_closed_; }
  bool primary_parked_ = false, external_ready_ = false;
  int primary_frame_ = 0, wake = 0;
  size_t restored_index_ = 0;
  std::shared_ptr<Window> window_ = std::make_shared<Window>();
  struct Entry { std::shared_ptr<Window> window; bool restored = true, native_requested = true, published = true; };
  std::map<int, Entry> regular_windows_;
  std::vector<Window*> retired_regular_windows_;
  std::optional<Layout> saved_regular_layout_;
  auto Windows() {
    std::vector<std::shared_ptr<Window>> result{window_};
    for (auto& [id, entry] : regular_windows_) result.push_back(entry.window);
    return result;
  }
  bool application_quit_ = false, windowless_external_ = false;
  std::shared_ptr<int> keep_alive_;
  std::deque<int> external_links_;
  bool CompleteRestorePrimaryClose() { return false; }
  void SaveRegularLayout(Window&) {}
  void WindowClosed() { primary_closed_ = true; }
  void WakeExternal() { ++wake; }
ACTUAL_METHODS
};
struct RegularWindow {};
struct Workspace {
  std::optional<int32_t> alternative = 1;
  std::optional<int32_t> RegularPageHost(const std::string&,
      const std::vector<const RegularWindow*>& children, const std::vector<int32_t>& visible, int32_t focused) {
    if(children.size()==2) {
      assert((visible==std::vector<int32_t>{0,1,1}) && focused==2);
      return alternative;
    }
    assert(visible.size() == 2 && visible[1] == 1 && focused == 0);
    return visible[0] ? std::optional<int32_t>{0} : alternative;
  }
};
ACTUAL_ROUTING
int main() {
  // The primary still has foreground while the nonactivating child loads.
  Parts hidden;
  Workspace workspace;
  hidden.window_->parts_ = &hidden;
  auto peer = std::make_shared<Window>();
  peer->regular_window_ = std::make_shared<RegularWindow>();
  hidden.window_->swift_workspace_ = peer->swift_workspace_ = &workspace;
  hidden.regular_windows_[1] = {peer};
  const auto host = [&](bool visible_only) {
    return hidden.window_->RegularPageHost("shared", hidden.Windows(), visible_only);
  };
  assert(host(false) == 0);
  hidden.restoring_regular_ = true;
  hidden.saved_regular_layout_ = Layout{8, {1}, true};
  assert(host(false) == 1);
  hidden.restoring_regular_ = false;
  hidden.saved_regular_layout_.reset();
  hidden.primary_parked_ = true;
  assert(host(false) == 1);
  workspace.alternative = -1;
  assert(host(false) == 0 && host(true) == -1);
  workspace.alternative = std::nullopt;
  assert(!host(false));
  // A cold external launch retains the workspace without a primary surface.
  auto second = std::make_shared<Window>();
  second->regular_window_ = std::make_shared<RegularWindow>();
  second->swift_workspace_ = &workspace;
  second->foreground = true;
  const auto child_host = [&] {
    return hidden.window_->RegularPageHost("shared", {peer,second}, false);
  };
  assert(!child_host());
  hidden.primary_closed_ = true;
  for (int elected : {-1,0,1,2,3}) {
    workspace.alternative = elected;
    const auto selected = child_host();
    if (elected == 0 || elected == 3) assert(!selected);
    else assert(selected == (elected > 0 ? elected-1 : -1));
  }
  hidden.primary_closed_ = false;
  hidden.RegularClosed(1);
  assert(!hidden.primary_parked_ && hidden.window_->raised == 1 && hidden.window_->pages == 1);
  for (bool has_page : {false, true}) {
    Parts closing;
    closing.primary_parked_ = true;
    closing.window_->pages = has_page;
    closing.window_->can_focus = has_page;
    closing.regular_windows_[1] = {std::make_shared<Window>()};
    closing.RegularClosed(1);
    assert(closing.window_->pages == has_page);
  }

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
""".replace("ACTUAL_METHODS", methods).replace("ACTUAL_ROUTING", routing)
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
    print("Actual startup ordering, parked page ownership, last-child close, failure and empty-layout cases: PASS")


if __name__ == "__main__":
    import sys

    main(Path(sys.argv[1]) if len(sys.argv) > 1 else None)
