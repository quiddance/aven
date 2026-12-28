"""Exercise real Settings shortcut and Traffic Control dismissal methods with host peers."""

import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("traffic_peer", Path(__file__).with_name("links_settings_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class TrafficControlEscapeTests(unittest.TestCase):
    def test_dismissal_stays_in_the_dialog_and_focus_returns_after_closed(self):
        winui = Path(__file__).resolve().parents[1] / "WinUI"
        settings = (winui / "SettingsWindow.h").read_text()
        dialog = (winui / "TrafficControl.h").read_text()
        methods = (
            "  bool CanShortcutInput(",
            "  bool PerformShortcutInput(",
            "  void Shortcut(",
            "  void OpenTraffic(",
            "  bool DismissTraffic(",
        )
        source = (
            r"""
#include <cassert>
#include <functional>
#include <memory>
#include <string_view>
#include <utility>
using HWND = int;
enum class FocusState { Programmatic };
enum class Visibility { Visible };
struct FrameworkElement {};
namespace Windows::System {
enum class VirtualKey { Escape, W };
enum class VirtualKeyModifiers { None, Control };
}
using namespace Windows::System;
struct Event {
  VirtualKey key;
  mutable bool handled = false;
  const Event& KeyboardAccelerator() const { return *this; }
  VirtualKey Key() const { return key; }
  void Handled(bool value) const { handled = value; }
};
namespace Microsoft::UI::Xaml::Input {
struct KeyboardAccelerator {
  VirtualKey key;
  std::function<void(int, const Event&)> invoke;
  void Key(VirtualKey value) { key = value; }
  void Modifiers(VirtualKeyModifiers) {}
  void Invoked(decltype(invoke) callback) { invoke = std::move(callback); }
};
}
struct Root {
  Microsoft::UI::Xaml::Input::KeyboardAccelerator shortcut;
  std::function<void()> pending;
  explicit operator bool() const { return true; }
  Root& KeyboardAccelerators() { return *this; }
  void Append(decltype(shortcut) value) { shortcut = std::move(value); }
  int XamlRoot() { return 1; }
  Root& DispatcherQueue() { return *this; }
  void TryEnqueue(decltype(pending) callback) { assert(!pending); pending = std::move(callback); }
  void Drain() { std::exchange(pending, {})(); }
};
struct TrafficControl {
  bool composing_ = false;
  struct Dialog {
    std::function<void(bool)> closed;
    explicit operator bool() const { return !!closed; }
    void Hide() { std::exchange(closed, {})(false); }
  } dialog_;
  bool Open(int, HWND, void*, int, std::weak_ptr<int>, std::function<void(bool)> closed) {
    dialog_.closed = std::move(closed);
    return true;
  }
"""
            + PEER.method(dialog, "  void Dismiss(")
            + r"""
};
struct Settings {
  HWND pinned_hwnd_ = 2, pinned_owner_ = 1;
  void* context_ = this;
  std::shared_ptr<int> pinned_apply_lifetime_ = std::make_shared<int>();
  struct WorkspaceExport { bool DismissRestore(){return false;} } *workspace_export_=nullptr;
  std::unique_ptr<TrafficControl> traffic_;
  int traffic_callbacks_ = 0, edits = 0, closes = 0, refreshes = 0;
  Root root_;
  struct Launcher {
    bool enabled = true;
    int focuses = 0;
    explicit operator bool() const { return true; }
    void IsEnabled(bool value) { enabled = value; }
    void Focus(FocusState) { assert(enabled); ++focuses; }
  } traffic_launcher_;
  struct Window {
    explicit operator bool() const { return true; }
    Window& Content() { return *this; }
    template <class T> T as() { return {}; }
  } window_;
  struct Surface {
    bool search = false;
    bool DismissSearch() { return std::exchange(search, false); }
    bool dialog_open() const { return false; }
    FrameworkElement editing_root() const { assert(false); return {}; }
    bool composing() const { return false; }
    bool Dismiss() { return false; }
    explicit operator bool() const { return false; }
    bool IsDropDownOpen() const { return false; }
    void IsDropDownOpen(bool) { assert(false); }
    void Hide() { assert(false); }
    void Text(const wchar_t*) { assert(false); }
    void Visibility(::Visibility) { assert(false); }
  } header, search_remove_dialog_, website_dialog_, search_profile_, error_;
  Surface *settings_header_ = &header, *shortcuts_settings_ = &header, *profile_settings_ = nullptr,
          *integrations_ = nullptr, *browser_import_ = nullptr, *site_styles_ = nullptr;
  bool OwnsPinnedInput(HWND) const { return true; }
  bool CanRoutePinnedInput(HWND) const { return true; }
  bool AdmitTraffic(HWND, void*, HWND, bool) { return true; }
  void RefreshLinks(HWND, void*) { ++refreshes; }
  bool IsShortcutEditing(std::string_view id) const { return id == "copy"; }
  bool PerformShortcutEditing(FrameworkElement, std::string_view) { ++edits; return true; }
  auto CloseFromControl() { return [this] { ++closes; }; }
"""
            + "\n".join(PEER.method(settings, signature) for signature in methods)
            + r"""
};
int main() {
  Settings s;
  auto route = [&](std::string_view id) { return s.PerformShortcutInput(2, &s, id); };
  auto accelerator = [&](VirtualKey key) {
    s.Shortcut(key, key == VirtualKey::Escape ? VirtualKeyModifiers::None : VirtualKeyModifiers::Control);
    Event event{s.root_.shortcut.key};
    s.root_.shortcut.invoke(0, event);
    assert(event.handled);
  };
  int dismissed = 0;
  auto verify = [&] {
    assert(s.root_.pending && s.traffic_ && !s.traffic_launcher_.enabled);
    assert(s.closes == 0 && s.header.search && s.traffic_launcher_.focuses == dismissed);
    // A second delivery before the Closed callback retires the editor stays modal.
    assert(route("dismissFeature") && !s.closes);
    s.root_.Drain();
    ++dismissed;
    assert(!s.traffic_ && s.traffic_launcher_.enabled && s.traffic_launcher_.focuses == dismissed);
    assert(!s.refreshes && !s.closes);
  };

  s.header.search = true;
  for (auto command : {"dismissFeature", "closeTab", "closeWindow"}) {
    s.OpenTraffic();
    // Reset belongs to a regular browser window, never this settings dialog.
    assert(!route("resetSpacePins") && s.traffic_ && !s.root_.pending);
    assert(!s.PerformShortcutInput(3, &s, command) && !s.PerformShortcutInput(2, nullptr, command));
    s.traffic_->composing_ = true;
    assert(route("copy") && s.edits == dismissed + 1);
    assert(route(command) && !s.root_.pending && !s.closes);
    s.traffic_->composing_ = false;
    assert(route(command));
    verify();
  }
  for (auto key : {VirtualKey::Escape, VirtualKey::W}) {
    s.OpenTraffic();
    s.traffic_->composing_ = true;
    accelerator(key);
    assert(!s.root_.pending && !s.closes);
    s.traffic_->composing_ = false;
    accelerator(key);
    verify();
  }
  // Outside the dialog Escape still clears search first, then closes Settings.
  assert(route("dismissFeature") && !s.header.search && !s.closes);
  assert(route("dismissFeature") && s.closes == 1);
  accelerator(VirtualKey::Escape);
  assert(s.closes == 2);
}
"""
        )
        PEER.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
