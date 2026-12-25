"""Exercise native Settings admission without a browser, Windows SDK or relay."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

CHROMIUM = Path(__file__).resolve().parents[1] / "chromium"


class DiagnosticsSettingsTests(unittest.TestCase):
    def test_native_actions_require_live_regular_owner_and_active_privacy(self):
        native = (CHROMIUM / "diagnostics_native.h").read_text()
        callback = native[native.index("template <typename Context>") :]
        bridge = (CHROMIUM / "settings_diagnostics_bridge.h").read_text()
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <optional>
#include <string>
using HWND = int;
#include "bridge.h"
using namespace aven;
struct Owner {
  int host_ = 1;
  bool regular = true;
  bool current = true;
  int requests = 0;
  const DiagnosticsSettingsApi* diagnostics_api_;
  template<class T> static Owner* CallbackWindow(void* p) {
    return static_cast<Owner*>(p);
  }
  bool IsPinnedRegularOwner() const { return regular; }
  void* PinnedSettingsContext() { return current ? this : nullptr; }
  bool OwnsPinnedGeneralSettings(HWND settings) const { return settings == 2; }
  std::optional<std::string> DiagnosticsRequest(int action) {
    ++requests;
    return std::to_string(action);
  }
#include "callback.h"
};
int main() {
  static bool editable = true;
  DiagnosticsSettingsApi api{
      sizeof(DiagnosticsSettingsApi), nullptr,
      [](HWND host, void*, HWND settings, bool write) {
        return host == 1 && settings == 2 && (!write || editable);
      }};
  Owner owner;
  owner.diagnostics_api_ = &api;
  std::string received;
  auto invoke = [&](int action, HWND settings = 2) {
    return Owner::ControlDiagnostics<Owner>(
      &owner, settings, static_cast<DiagnosticsAction>(action), &received,
      [](void* sink, const char* value) { *static_cast<std::string*>(sink) = value; });
  };
  assert(!invoke(-1) && !invoke(4) && !invoke(1, 3));
  owner.regular = false;
  assert(!invoke(1) && !invoke(0));
  owner.regular = true;
  owner.current = false;
  assert(!invoke(1) && !invoke(3));
  owner.current = true;
  editable = false;
  assert(!invoke(1) && !invoke(2) && !invoke(3));
  assert(owner.requests == 0);
  assert(invoke(0) && received == "0");
  editable = true;
  for (int i = 1; i <= 3; ++i)
    assert(invoke(i) && received == std::to_string(i));
  assert(owner.requests == 4);
}
"""
        self.compile_run(fixture, {"ui_bridge.h": "", "bridge.h": bridge, "callback.h": callback})

    def test_one_probe_per_workspace_survives_regular_window_retirement(self):
        native = (CHROMIUM / "diagnostics_native.h").read_text()
        desktop = (CHROMIUM.parents[1] / "desktop/chromium/desktop.cc").read_text()
        window = (CHROMIUM / "window.cc").read_text()
        self.assertIn("BindFullRegularControls(regular_child_context_.get());", window)
        self.assertIn("BindFullRegularControls(this);", window)
        self.assertIn("void BindFullRegularControls(Context* bound_context) {\n    StartDiagnostics();", window)
        self.assertIn("window->StartDiagnostics();\n      window->BindDiagnostics();", window)
        # Exercise the real once guard and completion body with delayed tasks,
        # a controllable workspace lifetime and the current owners at completion.
        begin = desktop[desktop.index("  DiagnosticsProbe BeginDiagnosticsProbe()") :]
        begin = begin[: begin.index("  std::optional<std::string> Diagnostics(")]
        reply = native[native.index("[](DiagnosticsProbe finish,") :]
        reply = reply[: reply.index("},\n          std::move(finish),")] + "}"
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>
namespace base {
template<class T> struct WeakPtr {
  std::weak_ptr<T> weak;
  explicit operator bool() const { return !weak.expired(); }
  auto get() const { return weak.lock().get(); }
  auto operator->() const { return get(); }
  WeakPtr GetWeakPtr() const { return *this; }
};
template<class Function, class T>
auto BindOnce(Function f, T value) { return std::bind_front(f, value); }
template<class T> struct RepeatingCallback : std::function<T> {
  using std::function<T>::function;
  auto Run() { return (*this)(); }
};
}
struct DiagnosticsProbe : std::function<bool(const std::string&, const std::string&)> {
  using std::function<bool(const std::string&, const std::string&)>::function;
  bool Run(const std::string& version, const std::string& marker) {
    return (*this)(version, marker);
  }
};
struct DiagnosticInstall { std::string version, marker; };
struct Desktop {};
struct WindowsWindow : Desktop {
  int bound = 0;
  void BindDiagnostics() { ++bound; }
};
struct SwiftWorkspace {
  bool diagnostics_ = true, workspace_ = true, diagnostics_probe_started_ = false;
  base::WeakPtr<SwiftWorkspace> diagnostics_weak_;
  int starts = 0;
  std::optional<std::string> Diagnostics(int action, std::string version, std::string marker) {
    assert(action == -1 && version == "1.0.0" && marker == "local");
    ++starts;
    return "{}";
  }
#include "begin.h"
};
int main() {
  auto reply =
#include "reply.h"
  ;
  auto workspace = std::make_shared<SwiftWorkspace>();
  workspace->diagnostics_weak_ = {workspace};
  auto first = std::make_shared<WindowsWindow>();
  auto other = std::make_shared<WindowsWindow>();
  std::vector<base::WeakPtr<Desktop>> windows{{first}};
  auto dispatch = [&] { return windows; };
  auto finish = workspace->BeginDiagnosticsProbe();
  assert(finish && !workspace->BeginDiagnosticsProbe());
  first.reset();
  windows.push_back({other});
  const DiagnosticInstall install{"1.0.0", "local"};
  reply(std::move(finish), dispatch, install);
  assert(workspace->starts == 1 && other->bound == 1);
  assert(!workspace->BeginDiagnosticsProbe());
  auto retired = std::make_shared<SwiftWorkspace>();
  retired->diagnostics_weak_ = {retired};
  auto pending = retired->BeginDiagnosticsProbe();
  retired.reset();
  reply(std::move(pending), dispatch, install);
  assert(other->bound == 1);
}
"""
        self.compile_run(fixture, {"begin.h": begin, "reply.h": reply})

    def compile_run(self, fixture, headers):
        with tempfile.TemporaryDirectory(prefix="aven-diag-") as directory:
            stage = Path(directory)
            for name, body in headers.items():
                (stage / name).write_text(body)
            (stage / "test.cc").write_text(fixture)
            subprocess.run(
                [
                    os.getenv("CXX", "clang++"),
                    "-std=c++20",
                    "-fsanitize=address,undefined",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "test.cc",
                    "-o",
                    "test",
                ],
                check=True,
                cwd=stage,
            )
            subprocess.run([stage / "test"], check=True, cwd=stage)


if __name__ == "__main__":
    unittest.main()
