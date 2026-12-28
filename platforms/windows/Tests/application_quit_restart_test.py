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
    badge = (windows / "update_ready_bridge.h").read_text().split("namespace aven {", 1)[1].split("}  //")[0]
    helper = (windows / "browser_updates.h").read_text()
    shared = (ROOT / "platforms/desktop/chromium/application_quit.h").read_text()
    methods = "\n".join(
        body(source, name)
        for name in (
            "bool ReadPinnedGeneral(",
            "bool CanHostUpdateRestart(",
            "bool ApplicationRestartReady(",
            "void PublishUpdateReady(",
            "bool SaveAutomaticUpdates(",
            "bool ChangePinnedAutomaticUpdates(",
            "bool RequestUpdateReady(",
            "bool RestartBrowserUpdate(",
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
HWND foreground = 42;
bool visible = true, enabled = true;
int GetForegroundWindow() { return foreground; }
bool IsWindowVisible(HWND) { return visible; }
bool IsWindowEnabled(HWND) { return enabled; }
BADGE
struct Route { HWND window, parent; void* context; int generation, scope; };
using ShortcutRouteKey = Route;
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
  uint64_t generation_ = 11;
  OFFER
  bool Ready() const { return ready; }
  bool automatic = true;
  void SetAutomatic(bool value) { automatic = value; }
  bool restarting() const { return starting; }
  bool has_helper = true;
  bool available() const { return has_helper; }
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
  using WindowsWindow = Window;
  struct Presentation {
    Window* owner;
    uint64_t visible_update_offer = 0;
    bool closed = false, retiring = false;
  } initial{this}, replacement{this};
  Presentation* primary_context_ = &initial;
  void* PresentationContext() { return primary_context_; }
  template <typename T> static T* CallbackWindow(void* context) {
    return static_cast<Presentation*>(context)->owner;
  }
  Route RegularApplicationQuitSource() { return {host_, 0, this, 0, 0}; }
  bool valid = true, save = true, automatic = true;
  bool list_updates = true, list_capability = true;
  bool AutomaticListUpdatesAvailable() const { return list_capability; }
  void SetAutomaticListUpdates(bool enabled) { list_updates = enabled; }
  bool ValidApplicationQuitSource(Route) { return valid && !pending; }
  bool SetAutomaticAppUpdates(bool value) {
    if (save) automatic = value;
    return save;
  }
  int publications = 0;
  UpdateReadyDisplay display;
  UpdateReadyRequest request = nullptr;
  SetUpdateReady set_update_ready_ = +[](HWND owner, void* context,
                                          const UpdateReadyDisplay& display, UpdateReadyRequest request) {
    auto& w = *static_cast<Presentation*>(context)->owner;
    assert(w.host_ == owner && w.PresentationContext() == context);
    ++w.publications;
    w.display = display;
    w.request = request;
    return true;
  };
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
  std::optional<bool> GetAutomaticAppUpdates() const { return automatic; }
  bool BeginScopedApplicationQuit(Route route, bool restart) {
    assert(restart && route.context == this && route.window == foreground);
    if (foreground == host_)
      assert(!route.parent && !route.scope);
    else
      assert(route.window == 42 && route.parent == host_ && route.scope == 4);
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
  Window badge;
  badge.PublishUpdateReady(true);
  const auto restart = UpdateReadyAction::kRestart;
  const auto automatic = UpdateReadyAction::kAutomatic;
  auto request = badge.request;
  assert(request && badge.display.offer == 11 && badge.display.can_change && badge.display.automatic);
  assert(!request(badge.PresentationContext(), 7, 11, restart, false));
  foreground = 7;
  // Retiring the main window can leave the helper and offer alive for Glance.
  const int previous = badge.publications;
  auto* retired = badge.PresentationContext();
  badge.initial.retiring = true;
  badge.PublishUpdateReady(true);
  assert(badge.publications == previous);
  badge.primary_context_ = &badge.replacement;
  badge.display = {};
  badge.PublishUpdateReady(false);
  badge.PublishUpdateReady(false);
  assert(badge.publications == previous + 1 && badge.display.offer == 11);
  assert(!request(retired, 7, 11, restart, false));
  assert(!request(retired, 7, 11, automatic, false));
  assert(!request(badge.PresentationContext(), 42, 11, restart, false));
  assert(!request(badge.PresentationContext(), 7, 0, restart, false));
  assert(!request(badge.PresentationContext(), 7, 10, restart, false));
  for (bool* guard : {&badge.primary, &badge.valid, &visible, &enabled, &badge.updates.ready}) {
    *guard = false;
    assert(!request(badge.PresentationContext(), 7, 11, restart, false));
    assert(!request(badge.PresentationContext(), 7, 11, automatic, false));
    *guard = true;
  }
  assert(!badge.requests && !badge.display.offer);
  badge.updates.generation_++;
  badge.PublishUpdateReady(false);
  assert(badge.display.offer == 12 && !request(badge.PresentationContext(), 7, 11, restart, false));
  KeepAliveRegistry::GetInstance()->browser_only = false;
  badge.PublishUpdateReady(false);
  assert(!badge.display.offer);
  KeepAliveRegistry::GetInstance()->browser_only = true;
  badge.PublishUpdateReady(false);
  assert(badge.display.offer == 12);
  badge.save = false;
  assert(!request(badge.PresentationContext(), 7, 12, automatic, false) && badge.updates.automatic);
  assert(badge.list_updates);
  badge.save = true;
  assert(request(badge.PresentationContext(), 7, 12, automatic, false) && !badge.updates.automatic);
  assert(!badge.list_updates);
  assert(!badge.Read().automatic_updates && !badge.ChangePinnedAutomaticUpdates(42, true, nullptr, nullptr));
  foreground = 42;
  badge.updates.has_helper = false;
  assert(badge.Read().can_automatic_updates);
  assert(badge.ChangePinnedAutomaticUpdates(42, true, nullptr, nullptr));
  assert(badge.list_updates);
  badge.list_capability = false;
  assert(!badge.Read().can_automatic_updates);
  assert(!badge.ChangePinnedAutomaticUpdates(42, false, nullptr, nullptr));
  badge.updates.has_helper = true;
  badge.list_capability = true;
  badge.PublishUpdateReady(true);
  assert(badge.display.automatic && badge.updates.automatic);
  foreground = 7;
  badge.admit = false;
  assert(!request(badge.PresentationContext(), 7, 12, restart, false) && badge.updates.cancelled == 1);
  badge.admit = true;
  assert(request(badge.PresentationContext(), 7, 12, restart, false));
  badge.PublishUpdateReady(true);
  assert(badge.display.restarting && !request(badge.PresentationContext(), 7, 12, restart, false));
  assert(!request(badge.PresentationContext(), 7, 12, automatic, false));
  badge.pending = false;
  badge.ApplicationQuitCompleted(1, true, false);
  assert(badge.updates.cancelled == 2 && !badge.updates.committed);
  assert(request(badge.PresentationContext(), 7, 12, restart, false));
  badge.ApplicationQuitCompleted(2, true, true);
  assert(badge.update_application_quit_serial_ == 2 && !badge.updates.committed);
  foreground = 42;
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
        .replace("BADGE", badge)
        .replace("OFFER", body(helper, "uint64_t ready_offer()"))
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
