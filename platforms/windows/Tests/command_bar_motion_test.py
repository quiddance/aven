"""Exercise WinUI command dismissal and rendering callbacks with a controlled host clock."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1] / "WinUI"


class CommandBarMotionTests(unittest.TestCase):
    def test_reopened_popup_focus_is_claimed_once(self):
        source = (ROOT / "CommandBar.h").read_text()
        methods = "\n".join(
            links_settings_test.method(source, signature)
            for signature in ("  void CancelPopupFocus(", "  void RequestPopupFocus(")
        )
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
using HWND = int;
int front = 1, capture = 0;
int GetForegroundWindow() { return front; }
bool IsWindowVisible(int) { return true; }
bool IsWindowEnabled(int) { return true; }
bool IsIconic(int) { return false; }
int GetCapture() { return capture; }
int GetWindowThreadProcessId(int, void*) { return 3; }
int GetCurrentThreadId() { return 3; }
struct hresult_error { std::wstring message() const { return {}; } };
void OutputDebugStringW(const wchar_t*) { assert(false); }
constexpr int auto_revoke = 0;
enum class FocusState { Programmatic };
struct Event {
  std::function<void(int,int)> fire;
  void revoke() { fire = {}; }
};
struct Popup {
  int id = 1;
  explicit operator bool() const { return id != 0; }
  bool operator==(const Popup&) const = default;
  Popup get() const { return *this; }
  Event Opened(int, std::function<void(int,int)> callback) { return {callback}; }
};
Popup make_weak(Popup p) { return p; }
namespace Microsoft::UI::Input {
struct InputFocusController {
  static inline int calls;
  static inline bool ready = true;
  static InputFocusController GetForIsland(void*) { return {}; }
  explicit operator bool() const { return true; }
  bool TrySetFocus() const { ++calls; return ready; }
};
}
using Controller = Microsoft::UI::Input::InputFocusController;
struct Field {
  bool loaded = false;
  int focuses = 0, selects = 0;
  std::function<void()> layout;
  bool IsLoaded() const { return loaded; }
  void UpdateLayout() { if (layout) layout(); }
  struct Root {
    explicit operator bool() const { return true; }
    void* ContentIsland() const { return &front; }
    bool operator==(const Root&) const = default;
  };
  Root XamlRoot() const { return {}; }
  bool Focus(FocusState) { ++focuses; return true; }
  void SelectAll() { ++selects; }
  Event Loaded(int, std::function<void(int,int)> callback) { return {callback}; }
};
struct Bar {
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  uint64_t presentation_generation_ = 1;
  std::optional<uint64_t> popup_focus_generation_;
  bool presented_ = true, composing_ = false, quit_key_ = false;
  Popup popup_;
  Field input_;
  Event popup_opened_, popup_loaded_;
  bool covers_page() const { return presented_; }
  METHODS
};
int main() {
  // Loaded before the new request: rapid reuse need not fire Opened again.
  Bar reused;
  reused.input_.loaded = true;
  reused.RequestPopupFocus(1);
  assert(reused.input_.focuses == 1 && reused.input_.selects == 1 && Controller::calls == 1);
  assert(!reused.popup_loaded_.fire && !reused.popup_opened_.fire);

  Bar late;
  late.RequestPopupFocus(1);
  auto opened = late.popup_opened_.fire, loaded = late.popup_loaded_.fire;
  opened(0,0);
  assert(!late.input_.focuses);
  late.input_.loaded = true;
  loaded(0,0);
  opened(0,0);
  loaded(0,0);
  assert(late.input_.focuses == 1 && late.input_.selects == 1);

  // A loaded TextBox can precede the native Island accepting focus.
  Bar island;
  island.RequestPopupFocus(1);
  island.input_.loaded = true;
  Controller::ready = false;
  auto early = island.popup_loaded_.fire, ready = island.popup_opened_.fire;
  early(0,0);
  assert(!island.input_.focuses);
  Controller::ready = true;
  ready(0,0);
  early(0,0);
  assert(island.input_.focuses == 1 && island.input_.selects == 1);

  Bar nested;
  nested.RequestPopupFocus(1);
  auto stale = nested.popup_opened_.fire;
  nested.CancelPopupFocus();
  ++nested.presentation_generation_;
  nested.RequestPopupFocus(1);
  nested.input_.loaded = true;
  stale(0,0);
  assert(!nested.input_.focuses && nested.popup_loaded_.fire);
  auto next = nested.popup_loaded_.fire;
  nested.input_.layout = [&] { nested.CancelPopupFocus(); };
  next(0,0);
  assert(!nested.input_.focuses);

  for (int reason = 0; reason < 7; ++reason) {
    Bar b;
    b.RequestPopupFocus(1);
    auto attempt = b.popup_loaded_.fire;
    b.input_.loaded = true;
    if (reason == 0) front = 9;
    if (reason == 1) capture = 1;
    if (reason == 2) b.quit_key_ = true;
    if (reason == 3) b.composing_ = true;
    if (reason == 4) b.popup_.id = 2;
    if (reason == 5) b.presented_ = false;
    if (reason == 6) b.lifetime_.reset();
    attempt(0,0);
    front = 1;
    capture = 0;
    attempt(0,0);
    assert(!b.input_.focuses && !b.input_.selects);
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("METHODS", methods))

    def test_editor_releases_input_before_scrim_fade(self):
        source = (ROOT / "CommandBar.h").read_text()
        methods = "\n".join(
            links_settings_test.method(source, signature)
            for signature in (
                "  void Dismiss(",
                "  void CancelPopupFocus(",
                "  bool EndSession(",
                "  void StopTransition(",
                "  void PrepareOpening(",
                "  bool FadeScrim(",
                "  void SettleOpening(",
                "  void FinishClosingForMenu(",
                "  bool SetApplicationQuit(",
            )
        ).replace("std::chrono::steady_clock", "TestClock")
        scrim = (ROOT / "CommandScrim.h").read_text()
        native = "\n".join(
            links_settings_test.method(scrim, signature)
            for signature in ("  bool SetPassive(", "  void SetOpacity(", "  void CloseAfterInput(")
        )
        opening = links_settings_test.method(source, "  void AnimateOpening()")
        renderer = opening[opening.index("    transition_rendering_ =") : opening.index("    transition_.Begin();")]
        fixture = r"""
#include "platforms/desktop/prototype/appearance.h"
#include "platforms/windows/WinUI/SidebarMotion.h"
#include <cassert>
#include <functional>
#include <memory>
#include <string>
using aven::winui::SidebarSlide;
namespace appearance = aven::desktop::appearance;
struct TestClock {
  static inline int ms;
  static auto now() { return std::chrono::milliseconds(ms); }
};
struct hresult_error {};
struct CompositionTarget {
  struct Rendering_revoker {
    std::function<void(int,int)> tick;
    void revoke() { tick = {}; }
  };
  static inline bool fail;
  static Rendering_revoker Rendering(int, std::function<void(int,int)> tick) {
    if (fail) throw hresult_error();
    return {tick};
  }
};
constexpr int auto_revoke = 0;
enum { GWL_EXSTYLE, WS_EX_LAYERED = 1, WS_EX_TRANSPARENT = 2, LWA_ALPHA };
struct Scrim {
  bool shown = true, captured = false, close_pending_ = false, fail = false;
  int window_ = 1, style = WS_EX_LAYERED;
  mutable double alpha = 1;
  bool visible() const { return shown && !close_pending_; }
  bool input_pending() const { return captured; }
  int GetWindowLongPtrW(int,int) const { return style; }
  int SetWindowLongPtrW(int,int,int next) {
    if (fail) return 0;
    style = next;
    return 1;
  }
  double DimAlpha(double value) const { return value; }
  void SetLayeredWindowAttributes(int, int, double opacity, int) const { alpha = opacity; }
  void RetireLostMousePress() {}
  void WatchLostCapture() {}
  void Destroy() { shown = false; }
  PASSIVE
};
using PreparedCloseKey = int;
using hstring = std::string;
enum class Action { kEndCommandSession };
enum class Visibility { Visible, Collapsed };
template<typename T> T unbox_value(double x) { return x; }
struct UIElement {
  bool hit = true;
  double opacity = 1;
  enum Visibility visibility = Visibility::Visible;
  void IsHitTestVisible(bool yes) { hit = yes; }
  void Visibility(enum Visibility state) { visibility = state; }
  auto Visibility() { return visibility; }
  void Opacity(double value) { opacity = value; }
  static int OpacityProperty() { return 0; }
  double GetValue(int) const { return opacity; }
};
struct Bar {
  Scrim native_scrim_;
  UIElement root_;
  struct { double y = 0; void Y(double value) { y = value; } } offset_;
  struct {
    bool open = true;
    explicit operator bool() const { return true; }
    bool IsOpen() const { return open; }
    void IsOpen(bool value) { open = value; }
  } popup_;
  struct {
    void Completed(int) {}
    void Stop() {}
    explicit operator bool() const { return false; }
    void operator=(std::nullptr_t) {}
  } transition_;
  CompositionTarget::Rendering_revoker popup_opened_, popup_loaded_, transition_rendering_;
  std::optional<int> popup_focus_generation_;
  bool empty_search_ = false;
  void ResetEmptyRows() {}
  struct {
    void IsReadOnly(bool) {}
    hstring Text() const { return "draft"; }
    void Text(const wchar_t*) {}
  } input_;
  struct {
    Bar* context;
    void action(Bar* b, Action, int) {
      assert(!b->presented_ && !b->frequent && b->root_.visibility == Visibility::Visible);
      b->events += 'E';
      if (b->on_end) b->on_end();
    }
    void submit(Bar* b) { assert(!b->popup_.open); b->events += 'S'; }
  } callbacks_{this};
  bool presented_ = true, composing_ = false, quit_popup_visible_ = false, motion = true;
  int presentation_generation_ = 1, transition_generation_ = 1, binding_generation_ = 1;
  int quit_key_ = 0, completed_ = 0;
  Visibility quit_root_visibility_ = Visibility::Collapsed;
  double scrim_opacity_ = 1;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>();
  std::function<void()> on_end;
  std::string events;
  bool SidebarAnimationsEnabled() const { return motion; }
  void ShowPopup() { popup_.open = native_scrim_.shown = true; }
  bool frequent = true;
  void ClearFrequent() { frequent = false; }
  void ClearCompletion() {}
  void CancelPendingInlineFocus() {}
  void visibility_changed_(bool shown, bool restore) {
    assert(!shown && !popup_.open && !root_.hit && root_.visibility == Visibility::Collapsed);
    events += restore ? 'F' : 'N';
  }
  METHODS
  void Reopen() {
    ++presentation_generation_;
    PrepareOpening();
    root_.hit = presented_ = true;
    root_.visibility = Visibility::Visible;
    ShowPopup();
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto generation = ++transition_generation_;
    const bool travel = motion;
    RENDERER
  }
};
int main() {
  for (const int ms : {1, 45, 89}) {
    TestClock::ms = 0;
    Bar b;
    b.Dismiss();
    b.Dismiss();
    assert(b.events == "EF" && (b.native_scrim_.style & WS_EX_TRANSPARENT));
    auto close = b.transition_rendering_.tick;
    TestClock::ms = ms;
    close(0,0);
    const double alpha = b.native_scrim_.alpha;
    assert(alpha > 0 && alpha < 1);
    b.Reopen();
    assert(b.native_scrim_.style == WS_EX_LAYERED && b.offset_.y == -6);
    auto open = b.transition_rendering_.tick;
    open(0,0);
    assert(b.native_scrim_.alpha == alpha);
    TestClock::ms = 120;
    close(0,0);
    assert(b.popup_.open && b.root_.hit && b.native_scrim_.shown && b.events == "EF");
    b.root_.opacity = 0.5;
    open(0,0);
    const double partial = b.native_scrim_.alpha;
    assert(partial > alpha && partial < 1);
    b.Dismiss();
    open(0,0);
    assert(!b.popup_.open && b.native_scrim_.alpha == partial && b.events == "EFEF");
    TestClock::ms += 90;
    auto last = b.transition_rendering_.tick;
    last(0,0);
    assert(!b.native_scrim_.shown && !b.transition_rendering_.tick);
    last(0,0);
    assert(b.events == "EFEF");
  }
  Bar held;
  held.native_scrim_.captured = true;
  held.Dismiss();
  assert(held.native_scrim_.close_pending_ && held.native_scrim_.shown && held.events == "EF");
  assert(!held.transition_rendering_.tick && held.native_scrim_.style == WS_EX_LAYERED);
  assert(held.native_scrim_.alpha == 0);
  held.Reopen();
  held.root_.opacity = 0.5;
  held.transition_rendering_.tick(0,0);
  assert(held.native_scrim_.alpha == 0 && !held.native_scrim_.visible());
  held.SettleOpening();
  assert(held.native_scrim_.alpha == 0 && held.root_.opacity == 1);
  held.native_scrim_.captured = false;
  held.native_scrim_.CloseAfterInput();
  assert(!held.native_scrim_.shown && held.popup_.open && held.root_.hit && held.events == "EF");
  Bar captured_quit;
  captured_quit.native_scrim_.captured = true;
  assert(captured_quit.SetApplicationQuit(9, true));
  assert(captured_quit.native_scrim_.close_pending_ && captured_quit.native_scrim_.alpha == 0);
  Bar fallback;
  fallback.native_scrim_.fail = true;
  fallback.Dismiss();
  assert(!fallback.native_scrim_.shown && fallback.events == "EF");
  Bar failed;
  CompositionTarget::fail = true;
  failed.Dismiss();
  CompositionTarget::fail = false;
  assert(!failed.native_scrim_.shown && failed.events == "EF");
  Bar menu;
  menu.Dismiss();
  auto late = menu.transition_rendering_.tick;
  menu.FinishClosingForMenu();
  assert(!menu.native_scrim_.shown && !menu.transition_rendering_.tick);
  menu.Reopen();
  late(0,0);
  assert(menu.native_scrim_.shown && menu.events == "EF");
  menu.motion = false;
  auto moving = menu.transition_rendering_.tick;
  moving(0,0);
  assert(menu.offset_.y == 0 && menu.root_.opacity == 1 && !menu.transition_rendering_.tick);
  menu.Dismiss();
  menu.Reopen();
  assert(menu.offset_.y == 0);
  Bar quit;
  quit.Dismiss();
  auto interrupted = quit.transition_rendering_.tick;
  assert(quit.SetApplicationQuit(7, true));
  interrupted(0,0);
  assert(quit.SetApplicationQuit(7, false));
  assert(!quit.popup_.open && !quit.native_scrim_.shown && quit.events == "EF");
  Bar legacy;
  const hstring text = "draft";
  assert(legacy.EndSession(true, true, &text) && legacy.events == "ESF");
  Bar rebound;
  rebound.on_end = [&]{ ++rebound.binding_generation_; };
  assert(!rebound.EndSession(false, false, &text) && rebound.events == "EN");
  Bar nested;
  nested.on_end = [&]{ nested.Reopen(); };
  assert(!nested.EndSession(true, true, &text));
  assert(nested.events == "E" && nested.root_.hit && nested.popup_.open);
  Bar retired;
  retired.on_end = [&]{ retired.lifetime_.reset(); };
  retired.Dismiss();
  assert(retired.events == "E");
}
"""
        fixture = fixture.replace("PASSIVE", native).replace("METHODS", methods).replace("RENDERER", renderer)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()
