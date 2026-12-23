"""Check actual Windows restart admission and shutdown with inert native peers."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    windows = ROOT / "platforms/windows/chromium"
    source = (windows / "window.cc").read_text()
    quit_source = (windows / "application_quit_native.h").read_text()
    general = (windows / "settings_general_bridge.h").read_text()
    shared = (ROOT / "platforms/desktop/chromium/application_quit.h").read_text()
    methods = "\n".join(
        body(source, name)
        for name in (
            "bool ReadPinnedGeneral(",
            "bool CanHostUpdateRestart(",
            "bool ApplicationRestartReady(",
            "bool RestartPinnedUpdate(",
            "void CommitBrowserUpdateAtShutdown(",
        )
    )
    methods += body(quit_source, "void ApplicationQuitCompleted(")
    harness = (
        r"""
#include <cassert>
#include <cstdint>
#include <optional>
#include <string>
#include <iostream>
#define LOG(level) std::cerr
using HWND = int;
int GetForegroundWindow() { return 42; }
struct Route { HWND window, parent; void* context; int generation, scope; };
DISPLAY
using GeneralSettingsSnapshot = void (*)(void*, const GeneralSettingsDisplay&);
WARNING
struct GlobalBrowserCollection {
  static auto GetInstance() { static GlobalBrowserCollection instance; return &instance; }
  bool empty = true;
  bool IsEmpty() const { return empty; }
};
struct KeepAliveRegistry {
  static auto GetInstance() { static KeepAliveRegistry instance; return &instance; }
  bool browser_only = true, active = true;
  bool IsKeepingAliveOnlyByBrowserOrigin() const { return browser_only; }
  bool IsKeepingAlive() const { return active; }
};
struct PinnedGlanceController {
  static inline bool live = true;
  static bool HasLive() { return live; }
};
struct Updates {
  bool ready = true, starting = false;
  int cancelled = 0, committed = 0;
  bool Ready() const { return ready; }
  bool restarting() const { return starting; }
  bool available() const { return true; }
  bool can_check() const { return false; }
  std::wstring status() const { return L"Ready"; }
  bool BeginRestart() { assert(ready && !starting); starting = true; return true; }
  void CancelRestart() { assert(starting); starting = false; ++cancelled; }
  bool CommitForShutdown() { assert(ready && starting); ++committed; return true; }
  void OwnerClosed(bool) {}
};
struct Window {
  struct Weak { bool GetWeakPtr() { return true; } } weak_factory_;
  struct PrivateKey { HWND window = 15; } private_key_;
  HWND host_ = 7;
  Updates updates;
  Updates* browser_updates_ = &updates;
  Updates* BrowserUpdates() const { return browser_updates_; }
  bool primary = true, pending = false, admit = true, pinned_settings_shortcut_icon_ = true;
  std::optional<bool> warning = std::nullopt;
  int requests = 0;
  uint64_t update_application_quit_serial_ = 0, terminal = 0;
  const Window* ApplicationPrimaryOwner() const { return primary ? this : nullptr; }
  bool IsPinnedRegularOwner() const { return true; }
  bool OwnsPinnedGeneralSettings(HWND settings) const { return settings == 42; }
  bool ApplicationQuitPending() const { return pending; }
  bool ApplicationQuitSucceeded(uint64_t serial) const { return serial && serial == terminal; }
  void* PinnedSettingsContext() { return this; }
  std::optional<bool> GetRestoreSession() const { return true; }
  std::optional<bool> GetWarnBeforeQuitting() const { return warning; }
  std::optional<bool> GetAutomaticAppUpdates() const { return true; }
  bool BeginScopedApplicationQuit(Route route, bool restart) {
    assert(restart && route.window == 42 && route.parent == host_ && route.context == this && route.scope == 4);
    ++requests;
    pending = admit;
    return admit;
  }
  METHODS
  bool Start() { return RestartPinnedUpdate(42, nullptr, nullptr); }
  GeneralSettingsDisplay Read() {
    GeneralSettingsDisplay result{};
    assert(ReadPinnedGeneral(42, &result, [](void* out, const GeneralSettingsDisplay& display) {
      auto& copy = *static_cast<GeneralSettingsDisplay*>(out);
      copy = display;
      copy.status = copy.update_status = nullptr;
    }));
    return result;
  }
};
int main() {
  Window w;
  assert(w.Read().warn_before_quitting && !w.Read().can_warn_before_quitting);
  w.warning = false;
  assert(!w.Read().warn_before_quitting && w.Read().can_warn_before_quitting);
  auto* keep = KeepAliveRegistry::GetInstance();
  auto* browsers = GlobalBrowserCollection::GetInstance();
  for (bool* guard : {&w.primary, &w.pinned_settings_shortcut_icon_, &keep->browser_only,
                      &browsers->empty, &w.updates.ready}) {
    *guard = false;
    assert(!w.Read().can_restart_update && !w.Start() && !w.requests);
    *guard = true;
  }
  // Private and Glance owners are admitted into the ordinary quit transaction.
  assert(w.private_key_.window && PinnedGlanceController::HasLive());
  assert(w.Read().can_restart_update && w.Start() && !w.Start());
  assert(!w.Read().can_restart_update && w.requests == 1 && w.ApplicationRestartReady());
  w.updates.ready = false;
  assert(!w.ApplicationRestartReady());
  w.pending = false;
  w.ApplicationQuitCompleted(1, true, false);
  assert(w.updates.cancelled == 1 && !w.update_application_quit_serial_);
  w.updates.ready = true;
  w.admit = false;
  assert(!w.Start() && w.updates.cancelled == 2);
  w.admit = true;
  assert(w.Start());
  w.ApplicationQuitCompleted(3, true, true);
  assert(!w.updates.committed);
  for (int blocked = 0; blocked <= 5; ++blocked) {
    Window shutdown = w;
    shutdown.browser_updates_ = &shutdown.updates;
    shutdown.private_key_.window = blocked == 0;
    PinnedGlanceController::live = blocked == 1;
    keep->active = blocked == 2;
    browsers->empty = blocked != 3;
    shutdown.terminal = blocked == 4 ? 2 : 3;
    shutdown.CommitBrowserUpdateAtShutdown();
    assert(shutdown.updates.committed == (blocked == 5));
  }
}
""".replace("DISPLAY", body(general, "struct GeneralSettingsDisplay") + ";")
        .replace("WARNING", body(shared, "inline bool ShouldWarnBeforeQuitting"))
        .replace("METHODS", methods.replace(" override", ""))
    )
    with tempfile.TemporaryDirectory(prefix="aven-quit-restart-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-fsanitize=address,undefined",
                str(path / "test.cc"),
                "-o",
                str(path / "test"),
            ],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Application restart admission, cancellation, expiry and shutdown approval passed")


if __name__ == "__main__":
    main()
