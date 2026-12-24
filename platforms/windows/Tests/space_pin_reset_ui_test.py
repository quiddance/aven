"""Exercise the actual Space Settings reset command with controlled WinUI peers."""

import importlib.util
import unittest
from pathlib import Path

WINUI = Path(__file__).resolve().parents[1] / "WinUI"
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class SpacePinResetUiTests(unittest.TestCase):
    def test_invocation_busy_feedback_and_return_focus(self):
        manager = (WINUI / "SpacesManager.h").read_text()
        control = manager.index('append(L"Reset Pinned Tabs in This Space…",')
        intent = manager[control : manager.index("menu.Items().Append", control)]
        result = manager.index("if (pending_pin_reset_ && pending_pin_reset_->request == result.request)")
        publication = manager[result : manager.index("return true;", result)]
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
using hstring = std::wstring;
struct hresult_error {};
enum class Visibility { Visible, Collapsed };
bool hidden = false;
enum class FocusState { Programmatic };
enum class SpacesManagerAction { kResetSpacePins };
enum class SpacesManagerProtectionMethod { kNone };
constexpr uint64_t SpacesManagerCapability(SpacesManagerAction) { return 1ULL << 48; }
struct SpacesManagerResult { uint64_t request; bool busy, succeeded; };
int front = 9, focused = 0, announcements = 0;
int GetForegroundWindow() { return front; }
bool IsWindowEnabled(int) { return true; }
bool IsWindowVisible(int) { return true; }
bool IsIconic(int) { return false; }
bool GetCapture() { return false; }
struct Root {
  operator bool() const { return true; }
  int ContentIsland() const { return 1; }
};
struct Button {
  int id;
  Button(int n) : id(n) {}
  Button(std::nullptr_t) : id(0) {}
  operator bool() const { return id != 0; }
  bool operator==(const Button&) const = default;
  Root XamlRoot() const { return {}; }
  bool IsEnabled() const { return true; }
  bool IsLoaded() const { return true; }
  ::Visibility Visibility() const {
    return id == 8 && hidden ? ::Visibility::Collapsed : ::Visibility::Visible;
  }
  double Opacity() const { return 1; }
  template<class T> T try_as() const { return *this; }
  void Focus(FocusState) const { assert(!focused); focused = id; }
};
using DependencyObject = Button;
using UIElement = Button;
namespace VisualTreeHelper {
Button GetParent(Button button) { return button.id == 8 ? Button(nullptr) : Button(8); }
}
template<class T> struct weak_ref { T value; T get() const { return value; } };
weak_ref<Button> make_weak(Button b) { return {b}; }
bool lose_focus = false;
namespace Microsoft::UI::Input {
struct InputFocusController {
  static InputFocusController GetForIsland(int) { return {}; }
  operator bool() const { return true; }
  bool TrySetFocus() const { if (lose_focus) front = 3; return true; }
};
}
namespace Automation::Peers {
enum class AutomationNotificationKind { Other };
enum class AutomationNotificationProcessing { CurrentThenMostRecent };
struct FrameworkElementAutomationPeer {
  static FrameworkElementAutomationPeer CreatePeerForElement(Button) { return {}; }
  operator bool() const { return true; }
  void RaiseNotificationEvent(AutomationNotificationKind, AutomationNotificationProcessing,
                              const hstring& text, const wchar_t* channel) {
    assert(hstring(channel) == L"Aven.ResetSpacePins");
    assert(text.find(L"Work") != hstring::npos);
    ++announcements;
  }
};
}
struct Column {
  std::shared_ptr<int> menu_lifetime = std::make_shared<int>();
  std::wstring name = L"Work";
  uint64_t ticket = 42, capabilities = 1ULL << 48;
  bool locked = false;
  Button more{7};
};
struct Editor { bool presented() const { return false; } };
struct Manager {
  PendingPlaceholder;
  std::optional<PendingPinReset> pending_pin_reset_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>();
  int owner_ = 9;
  Editor* editor_ = nullptr;
  bool busy_ = false, drag_ = false, dialog_ = false;
  bool admit = true, mounted = true;
  uint64_t request_serial_ = 0;
  bool bound() const { return true; }
  Column work, home;
  std::map<std::string, Column*> entries_{{"home", &home}, {"work", &work}};
  void CompleteGroup(SpacesManagerResult) {}
  void CompleteColumnMove(SpacesManagerResult) {}
  void Publish(const SpacesManagerResult& result) { PUBLICATION }
  bool Send(const std::string& id, SpacesManagerAction action, std::string, std::string,
            std::wstring, std::wstring, SpacesManagerProtectionMethod, uint64_t ticket) {
    assert(id == "work" && ticket == work.ticket && action == SpacesManagerAction::kResetSpacePins);
    ++request_serial_;
    if (admit) Publish({request_serial_, true, false});
    return admit;
  }
  std::function<void()> Choose(Button anchor) {
    const auto id = std::string("work");
    const auto& column = work;
    auto pending = std::make_shared<std::function<void()>>();
    std::function<bool()> current = [this]{ return mounted; };
    auto append = [&](const wchar_t*, SpacesManagerAction action, std::function<void()> click) {
      if (Allowed(column, action)) click();
    };
    INTENT
    return *pending;
  }
  METHODS
};
int main() {
  Manager m;
  m.work.capabilities = 0;
  assert(!m.Choose(4));
  m.work.capabilities = 1ULL << 48;
  auto stale = m.Choose(4);
  ++m.work.ticket;
  stale();
  m.work.locked = true;
  m.Choose(4)();
  assert(!m.request_serial_);
  m.work.locked = false;
  m.admit = false;
  m.Choose(4)();
  assert(!m.pending_pin_reset_ && !announcements);
  m.admit = true;
  // Inactive card header returns to its own ellipsis after cancellation.
  m.Choose(nullptr)();
  m.Choose(4)();
  m.Publish({2, true, false});
  m.Publish({1, false, true});
  assert(m.request_serial_ == 2 && announcements == 1 && !focused);
  m.Publish({2, false, false});
  m.Publish({2, false, false});
  assert(focused == 7 && !m.pending_pin_reset_);
  // A successful commit rotates tickets. The same sidebar button survives.
  focused = 0;
  m.Choose(4)();
  ++m.work.ticket;
  m.Publish({3, false, true});
  assert(focused == 4 && announcements == 2);
  // Retired controls, replacement columns and foreground loss never take focus.
  focused = 0;
  m.Choose(4)();
  m.mounted = false;
  m.Publish({4, false, false});
  m.mounted = true;
  m.Choose(4)();
  m.work.menu_lifetime = std::make_shared<int>();
  m.Publish({5, false, true});
  m.Choose(4)();
  hidden = true;
  m.Publish({6, false, true});
  hidden = false;
  m.Choose(4)();
  lose_focus = true;
  m.Publish({7, false, true});
  assert(!focused && announcements == 6 && !m.pending_pin_reset_);
}
"""
        signatures = (
            "static bool Allowed(const Column&",
            "static bool VisibleInTree(",
            "void ResetPins(",
            "Button PinResetAnchor(",
            "void UpdatePinReset(",
        )
        fixture = fixture.replace("PendingPlaceholder", PEERS.method(manager, "struct PendingPinReset {"))
        fixture = fixture.replace("METHODS", "\n".join(PEERS.method(manager, signature) for signature in signatures))
        fixture = fixture.replace("INTENT", intent).replace("PUBLICATION", publication)
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)
