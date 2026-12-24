"""Run the Windows Space strip and selected-tab reveal methods on host peers.

The mounted WinUI fixture checks the real controls separately. These peers let
us interrupt a frame or a publication deterministically without a browser.
"""

import importlib.util
import unittest
from pathlib import Path

WINUI = Path(__file__).resolve().parents[1] / "WinUI"
SPEC = importlib.util.spec_from_file_location("space_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SpaceStripTests(unittest.TestCase):
    def compile_run(self, source):
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_reveal_and_fade(self):
        picker = (WINUI / "SpacePicker.h").read_text()
        geometry = picker[picker.index("static double CenterOffset") : picker.index("void RefreshStrip")]
        source = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
GEOMETRY
int main() {
  for (double width : {72., 145., 240., 341.5}) {
    for (int count = 1; count <= 80; ++count) {
      const double maximum = std::max(0., count * 36 - 8 - width);
      for (int i = 0; i < count; ++i) {
        const double center = i * 36 + 14;
        const double offset = CenterOffset(center, width, maximum);
        assert(offset >= 0 && offset <= maximum);
        assert(center - offset >= 14 && center - offset <= width - 14);
        if (offset > 0 && offset < maximum)
          assert(center - offset == width / 2);
        assert(EdgeOpacity(center, width, offset, maximum, 36) == 1.);
      }
    }
  }
  assert(EdgeOpacity(14, 240, 0, 400, 36) == 1);
  assert(EdgeOpacity(230, 240, 0, 400, 36) < .5);
  assert(EdgeOpacity(410, 240, 400, 400, 36) < .5);
  assert(EdgeOpacity(626, 240, 400, 400, 36) == 1);
  assert(EdgeOpacity(205, 240, 200, 400, 36) < .5);
  assert(EdgeOpacity(435, 240, 200, 400, 36) < .5);
}
""".replace("GEOMETRY", geometry)
        self.compile_run(source)

    def test_strip_layout_refresh_focus_and_motion(self):
        picker = (WINUI / "SpacePicker.h").read_text()
        callbacks = picker[
            picker.index("const auto lifetime = std::weak_ptr<int>(strip_lifetime_);") : picker.index(
                "strip_.Visibility(Visibility::Collapsed);"
            )
        ]
        methods = picker[picker.index("void UpdateStrip(") : picker.index("void RetireSpaceSettingsMenu(")]
        methods += PEER.method(picker, "void SettleMotion()")
        methods += PEER.method(picker, "void ApplyTheme()")
        self.compile_run(
            r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

enum class Visibility { Visible, Collapsed };
enum class FocusState { Unfocused, Keyboard };
namespace Input { using PointerEventHandler = std::function<void(int,int)>; }
auto box_value(Input::PointerEventHandler f) { return f; }
struct UIElement {
  static int PointerPressedEvent() { return 0; }
  static int PointerWheelChangedEvent() { return 1; }
};
struct ScrollViewerViewChangedEventArgs {
  bool intermediate;
  bool IsIntermediate() const { return intermediate; }
};
struct Button {
  ::FocusState focus = FocusState::Unfocused;
  mutable double opacity = 1;
  double ActualWidth() const { return 28; }
  ::FocusState FocusState() const { return focus; }
  double Opacity() const { return opacity; }
  void Opacity(double value) const { opacity = value; }
};
struct Control { Button button; bool selected = false; };
struct Scroller {
  bool loaded = false, accept = true;
  double width = 176, maximum = 356, offset = 0;
  std::optional<double> animated;
  ::Visibility visible = Visibility::Collapsed;
  std::function<void(int,int)> mount, resize, layout, focus, blur;
  std::function<void(int,ScrollViewerViewChangedEventArgs)> view;
  Input::PointerEventHandler manual[2];
  void AddHandler(int event, Input::PointerEventHandler f, bool handled) {
    assert(handled);
    manual[event] = f;
  }
  void Loaded(auto f) { mount = f; }
  void SizeChanged(auto f) { resize = f; }
  void LayoutUpdated(auto f) { layout = f; }
  void GotFocus(auto f) { focus = f; }
  void LostFocus(auto f) { blur = f; }
  void ViewChanged(auto f) { view = f; }
  bool IsLoaded() const { return loaded; }
  ::Visibility Visibility() const { return visible; }
  void Visibility(::Visibility value) { visible = value; }
  double ViewportWidth() const { return width; }
  double ScrollableWidth() const { return maximum; }
  double HorizontalOffset() const { return offset; }
  bool ChangeView(double value, std::nullptr_t, std::nullptr_t, bool immediate) {
    if (!accept) return false;
    if (immediate) { offset = value; animated.reset(); }
    else animated = value;
    return true;
  }
};
struct Picker {
  struct {
    std::function<void(int,int)> resize;
    void SizeChanged(std::function<void(int,int)> f) { resize = f; }
    double content = 532;
    double ActualWidth() const { return content; }
    double Spacing() const { return 8; }
  } space_list_;
  struct { bool hc = false; bool high_contrast() const { return hc; } } style_;
  std::vector<Control> controls_ = std::vector<Control>(15);
  Scroller strip_;
  std::shared_ptr<int> strip_lifetime_ = std::make_shared<int>(0);
  bool reveal_pending_ = false, animate_reveal_ = false, motion = true;
  std::optional<double> animated_target_;
  std::string selected_space_;
  bool SidebarAnimationsEnabled() const { return motion; }
  Picker() {
CALLBACKS
  }
  void Select(size_t index, bool reordered = false) {
    for (size_t i = 0; i < controls_.size(); ++i) controls_[i].selected = i == index;
    UpdateStrip(true, std::to_string(index), reordered);
  }
METHODS
};
int main() {
  Picker picker;
  auto& strip = picker.strip_;
  picker.Select(14, true);
  strip.layout(0,0);
  assert(picker.reveal_pending_ && strip.offset == 0);
  strip.maximum = 320; // Previous extent after the list grew.
  strip.loaded = true;
  strip.mount(0,0);
  assert(picker.reveal_pending_ && strip.offset == 0);
  strip.maximum = 356;
  strip.layout(0,0);
  assert(!picker.reveal_pending_ && strip.offset == 356 && !strip.animated);

  strip.offset = 36;
  strip.view(0,{false});
  picker.Select(14);
  strip.layout(0,0);
  assert(strip.offset == 36 && !strip.animated);
  for (size_t i : {1,5}) {
    auto& edge = picker.controls_[i].button;
    const auto faded = edge.Opacity();
    assert(faded >= .32 && faded < 1);
    edge.focus = FocusState::Keyboard;
    strip.focus(0,0);
    assert(edge.Opacity() == 1 && strip.offset == 36);
    edge.focus = FocusState::Unfocused;
    strip.blur(0,0);
    assert(edge.Opacity() == faded && strip.offset == 36);
  }
  picker.style_.hc = true;
  picker.ApplyTheme();
  for (const auto& item : picker.controls_) assert(item.button.Opacity() == 1);
  picker.style_.hc = false;
  picker.ApplyTheme();
  assert(picker.controls_[5].button.Opacity() < 1);
  assert(picker.controls_[14].button.Opacity() == 1);

  picker.Select(7);
  assert(strip.animated == 178 && strip.offset == 36);
  strip.view(0,{true});
  picker.motion = false;
  picker.SettleMotion();
  assert(!strip.animated && strip.offset == 178);
  picker.Select(0);
  assert(!strip.animated && strip.offset == 0);
  picker.motion = true;
  picker.Select(14);
  assert(strip.animated == 356);
  picker.Select(0); // Reverse before the first frame is delivered.
  assert(!strip.animated && strip.offset == 0);
  picker.Select(14);
  picker.Select(7);
  strip.view(0,{false}); // A terminal event from the superseded move to 14.
  assert(picker.animated_target_ == 178);
  picker.Select(0);
  assert(!strip.animated && strip.offset == 0);
  picker.Select(14);
  picker.Select(7);
  strip.view(0,{false});
  picker.motion = false;
  picker.SettleMotion();
  assert(!strip.animated && strip.offset == 178);
  picker.motion = true;
  for (int event : {UIElement::PointerWheelChangedEvent(), UIElement::PointerPressedEvent()}) {
    picker.Select(14);
    assert(strip.animated == 356);
    strip.manual[event](0,0);
    strip.animated.reset();
    strip.offset = 65;
    strip.view(0,{false});
    picker.SettleMotion();
    assert(strip.offset == 65 && !picker.animated_target_);
    picker.Select(0);
    picker.SettleMotion();
    assert(strip.offset == 0);

    for (int reason = 0; reason < 3; ++reason) {
      strip.maximum = 320;
      if (reason == 0) strip.resize(0,0);
      if (reason == 1) picker.Select(0, true);
      if (reason == 2) picker.Select(14);
      strip.layout(0,0);
      assert(picker.reveal_pending_);
      strip.manual[event](0,0);
      strip.offset = 83;
      strip.maximum = 356;
      strip.layout(0,0);
      assert(!picker.reveal_pending_ && !picker.animate_reveal_ && !picker.animated_target_);
      assert(strip.offset == 83 && !strip.animated);
    }
    picker.Select(0);
    picker.SettleMotion();
    assert(strip.offset == 0);
  }
  strip.accept = false;
  picker.Select(14);
  assert(!picker.animated_target_ && !strip.animated);
  strip.accept = true;
  picker.motion = false;
  picker.SettleMotion();
  assert(strip.offset == 0); // A rejected ChangeView must never replay.
  picker.motion = true;
  picker.Select(7);
  strip.offset = *strip.animated;
  strip.animated.reset();
  strip.view(0,{false});
  strip.offset = 0;
  picker.SettleMotion();
  assert(strip.offset == 0); // A finished animation cannot snap back.

  strip.width = 144;
  strip.maximum = 388;
  strip.resize(0,0);
  strip.layout(0,0);
  assert(strip.offset == 194 && !strip.animated);
  picker.Select(14, true);
  picker.space_list_.content = 539; // Fractional spacing after DPI rounding.
  picker.space_list_.resize(0,0);
  strip.maximum = 395;
  strip.layout(0,0);
  assert(strip.offset == 395 && !strip.animated);
  picker.UpdateStrip(false, "", false);
  strip.offset = 0;
  strip.layout(0,0);
  assert(strip.offset == 0 && !picker.reveal_pending_);
}
""".replace("CALLBACKS", callbacks).replace("METHODS", methods)
        )

    def test_selected_row_scroll_focus_suppression_and_transfer(self):
        sidebar = (WINUI / "SidebarSpaces.h").read_text()
        types = sidebar[sidebar.index("struct Pane {") : sidebar.index("void DispatchPinnedAction(")]
        resolve = sidebar[sidebar.index("struct RevealTarget {") : sidebar.index("void QueueScrollRefresh()")]
        reveal = sidebar[sidebar.index("void RefreshScrollControls()") : sidebar.index("struct InlineRename {")]
        publish = PEER.method(sidebar, "if ((reveal_direction_ || reveal_scroll_)")
        view = (WINUI / "AvenView.h").read_text()
        private = (WINUI / "PrivateSplitSurface.h").read_text()
        present = PEER.method(view, "void PresentSidebar(")
        hide = PEER.method(present, "if (changed && !shown)")
        self.compile_run(
            r"""
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND = const int*;
const int window = 1, site = 2, other = 3;
HWND foreground = &window, focus = &site, capture = nullptr;
HWND GetForegroundWindow() { return foreground; }
HWND GetFocus() { return focus; }
HWND GetCapture() { return capture; }
bool IsWindowVisible(HWND) { return true; }
bool IsWindowEnabled(HWND) { return true; }
bool IsIconic(HWND) { return false; }
struct hresult_error {};
using hstring = std::wstring;
enum class SidebarRowKind { kEssential, kSplit, kPin, kFolderTab, kRegular, kFolder };
enum class Visibility { Visible, Collapsed };
enum class VerticalAlignment { Top, Bottom };
enum class FocusState { Programmatic };
namespace Windows::Foundation { struct Rect { float X, Y, Width, Height; }; }
struct Transform {
  float y;
  Windows::Foundation::Rect TransformBounds(Windows::Foundation::Rect r) const {
    r.Y += y;
    return r;
  }
};
struct Timer {
  std::shared_ptr<bool> running;
  Timer() : running(std::make_shared<bool>(false)) {}
  Timer(std::nullptr_t) {}
  explicit operator bool() const { return bool(running); }
  bool operator==(const Timer&) const = default;
  void Interval(std::chrono::milliseconds) {}
  void Tick(auto f) { if (*running) f(*this, 0); }
  void Start() { *running = true; }
  void Stop() const { *running = false; }
};
struct Queue { Timer CreateTimer() const { return {}; } };
struct State {
  double top = 0, offset = 0, height = 200, maximum = 1000;
  Visibility visible = Visibility::Visible;
  std::wstring detail;
  int focused = 0;
};
struct Button {
  std::shared_ptr<State> p = std::make_shared<State>();
  explicit operator bool() const { return bool(p); }
  bool operator==(const Button&) const = default;
  bool IsLoaded() const { return true; }
  bool IsEnabled() const { return true; }
  ::Visibility Visibility() const { return p->visible; }
  void Visibility(::Visibility v) const { p->visible = v; }
  double ActualWidth() const { return 150; }
  double ActualHeight() const { return 20; }
  double ViewportHeight() const { return p->height; }
  double VerticalOffset() const { return p->offset; }
  double ScrollableHeight() const { return p->maximum; }
  Transform TransformToVisual(const Button& view) const {
    return {static_cast<float>(p->top - view.VerticalOffset())};
  }
  bool ChangeView(std::nullptr_t, double y, std::nullptr_t, bool immediate) const {
    assert(immediate);
    p->offset = y;
    return true;
  }
  Queue DispatcherQueue() const { return {}; }
  void Content(int) const {}
  void VerticalAlignment(::VerticalAlignment) const {}
  bool XamlRoot() const { return true; }
  void Focus(FocusState) const { ++p->focused; }
};
using Grid = Button;
using UIElement = Button;
template <typename T> struct weak_ref {
  std::weak_ptr<State> p;
  T get() const { return {p.lock()}; }
};
weak_ref<Button> make_weak(const Button& b) { return {b.p}; }
Button current;
namespace Input {
struct FocusManager { static Button GetFocusedElement(bool) { return current; } };
}
namespace Automation {
struct AutomationProperties {
  static void SetFullDescription(const Button& b, const hstring& s) { b.p->detail = s; }
  static void SetHelpText(const Button&, const hstring&) {}
};
}
int Glyph(const wchar_t*, int) { return 0; }
hstring box_value(const hstring& value) { return value; }
struct ToolTipService { static void SetToolTip(const Button&, auto) {} };
struct Sidebar {
TYPES
RESOLVE
  struct Control { Grid root; Button button; std::vector<Button> pane_buttons; };
  std::vector<Control> controls_{60};
  std::vector<Row> last_{60};
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  struct Drag { bool geometry_refreshing = false, geometry_pending = false; };
  std::optional<Drag> drag_;
  bool active_ = true, inline_rename_ = false, name_dialog_ = false, editing = false;
  bool folder_preview_ = true;
  bool FolderEditing() const { assert(folder_preview_); return editing; }
  std::string manager_space_;
  HWND pinned_owner_ = &window;
  Grid viewport_, scroll_, scroll_above_, scroll_below_, reveal_, reveal_surface_;
  int reveal_direction_ = 0;
  hstring reveal_title_;
  Timer reveal_timer_{nullptr};
  weak_ref<Button> reveal_button_;
  std::optional<RevealScroll> reveal_scroll_;
  struct { bool enabled = true; bool AnimationsEnabled() const { return enabled; } } motion_settings_;
  void CompleteCommittedPreview() {}
  void RefreshDragGeometry() {}
  void UpdatePinsEndGeometry() {}
  void QueueScrollRefresh() {}
  void Publish(const std::vector<Row>& next, bool same_owner = true, bool mode_changed = false) {
PUBLISH
    last_ = next;
  }
  Sidebar() {
    for (size_t i = 0; i < 60; ++i) {
      last_[i].id = std::to_string(i);
      last_[i].kind = SidebarRowKind::kRegular;
      last_[i].ticket = i + 1;
      controls_[i].root.p->top = i * 20;
    }
    last_.back().selected = true;
    last_.back().title = L"Last";
    current = reveal_;
    RefreshScrollControls();
  }
SAME
REVEAL
INTERRUPT
};
struct RegularView {
  Sidebar& spaces_;
  Button sidebar_toggle_{};
  bool SidebarOrDividerFocused() const { return true; }
  void InterruptSidebarGestures() {}
  REGULAR_INTERRUPT
  void Present(bool changed, bool shown) { HIDE }
};
struct PrivateView { Sidebar& sidebar_; PRIVATE_INTERRUPT };
int main() {
  Sidebar s;
  auto& view = *s.scroll_.p;
  assert(s.reveal_direction_ == 1 && s.reveal_.p->detail == L"Scroll down to Last");
  s.RevealSelectedTab();
  assert(s.reveal_timer_ && view.offset == 0);
  s.AdvanceReveal(.5);
  assert(view.offset == 750 && s.controls_.back().button.p->focused == 0);
  s.AdvanceReveal(1);
  s.RefreshScrollControls();
  assert(view.offset == 1000 && !s.reveal_scroll_ && s.controls_.back().button.p->focused == 1);

  s.last_.back().selected = false;
  s.last_.front().kind = SidebarRowKind::kSplit;
  s.last_.front().panes = {{"a", L"First", false, 1}, {"b", L"Second", true, 2}};
  s.controls_.front().pane_buttons.resize(2);
  s.RefreshScrollControls();
  assert(s.reveal_direction_ == -1 && s.reveal_.p->detail == L"Scroll up to Second");
  s.motion_settings_.enabled = false;
  s.RevealSelectedTab();
  assert(!s.reveal_timer_ && view.offset == 0);
  s.RefreshScrollControls();
  assert(s.controls_.front().pane_buttons[1].p->focused == 1);
  assert(!s.controls_.front().button.p->focused);

  for (int reason = 0; reason < 4; ++reason) {
    Sidebar test;
    if (reason == 1) {
      test.last_.back().kind = SidebarRowKind::kSplit;
      test.last_.back().panes = {{"a", L"First", false, 1}, {"b", L"Second", true, 2}};
      test.controls_.back().pane_buttons.resize(2);
      test.RefreshScrollControls();
    }
    auto next = test.last_;
    if (reason == 0) ++next.back().ticket;
    if (reason == 1) ++next.back().panes.back().ticket;
    test.Publish(next, reason != 2, reason == 3);
    test.RevealSelectedTab(); // Same button, new ticket or owner, old cue.
    assert(!test.reveal_scroll_ && !test.reveal_timer_);
    test.RefreshScrollControls();
    test.RevealSelectedTab();
    assert(test.reveal_scroll_ && test.reveal_timer_);
    test.CancelRevealScroll();
  }
  {
    Sidebar test;
    test.scroll_.p->offset = 1000;
    test.RevealSelectedTab(); // Target became visible before the layout callback.
    assert(!test.reveal_scroll_);
    test.scroll_.p->offset = 0;
    foreground = &other;
    test.RevealSelectedTab();
    assert(!test.reveal_scroll_);
    foreground = &window;
    test.folder_preview_ = false;
    test.RefreshScrollControls();
    assert(!test.reveal_direction_);
  }
  for (bool regular : {true, false}) {
    for (double progress : {.5, 1.}) {
      Sidebar test;
      test.RevealSelectedTab();
      auto timer = test.reveal_timer_;
      test.AdvanceReveal(progress);
      foreground = &other;
      if (regular) RegularView{test}.InterruptSelectedTabReveal();
      else PrivateView{test}.InterruptSelectedTabReveal();
      foreground = &window; // Reactivated before the next frame or focus handoff.
      test.RefreshScrollControls();
      assert(!test.reveal_scroll_ && !*timer.running);
      assert(!test.controls_.back().button.p->focused);
    }
  }

  {
    Sidebar test;
    RegularView owner{test};
    test.RevealSelectedTab();
    auto timer = test.reveal_timer_;
    owner.Present(false, true);
    assert(test.reveal_scroll_ && *timer.running);
    owner.Present(true, false);
    owner.Present(true, true); // Reopen before WinUI disables the old controls.
    assert(!test.reveal_scroll_ && !*timer.running);
    assert(owner.sidebar_toggle_.p->focused == 1);
  }

  for (int reason = 0; reason < 10; ++reason) {
    Sidebar test;
    test.RevealSelectedTab();
    test.AdvanceReveal(.5);
    auto timer = test.reveal_timer_;
    auto original = test.last_, changed = original;
    switch (reason) {
      case 0: changed.back().ticket++; break; // Transferred and returned before the next frame.
      case 1: changed.back().selected = false; changed.front().selected = true; break;
      case 2: changed.pop_back(); break; // Removed from the projection.
      case 3: test.Publish(original, false); break;
      case 4: test.controls_.back().button = {}; break;
      case 5: test.controls_.back().root = {}; break;
      case 6: test.scroll_.p->height--; break;
      case 7: foreground = &other; break;
      case 8: test.drag_.emplace(); break;
      case 9: test.inline_rename_ = true; break;
    }
    test.Publish(changed);
    test.Publish(original);
    test.AdvanceReveal(1);
    test.RefreshScrollControls();
    assert(!test.reveal_scroll_ && !*timer.running && test.scroll_.VerticalOffset() == 750);
    assert(!test.controls_.back().button.p->focused);
    foreground = &window;
  }

  for (int reason = 0; reason < 3; ++reason) {
    Sidebar test;
    test.RevealSelectedTab();
    test.AdvanceReveal(1);
    if (reason == 0) focus = &other;
    if (reason == 1) capture = &other;
    if (reason == 2) current = Button{};
    test.RefreshScrollControls();
    assert(!test.controls_.back().button.p->focused && !test.reveal_scroll_);
    focus = &site;
    capture = nullptr;
  }

  Sidebar folder;
  folder.last_.back().kind = SidebarRowKind::kFolderTab;
  folder.last_[58].kind = SidebarRowKind::kFolder;
  folder.scroll_.p->offset = 981; // One DIP is still visible.
  folder.RefreshScrollControls();
  assert(!folder.reveal_direction_);
  folder.scroll_.p->offset = 980;
  for (auto flag : {&folder.editing, &folder.name_dialog_, &folder.inline_rename_}) {
    *flag = true;
    folder.RefreshScrollControls();
    assert(!folder.reveal_direction_);
    *flag = false;
  }
  folder.RefreshScrollControls();
  assert(folder.reveal_direction_ == 1);
  folder.controls_.back().button = {};
  folder.RevealSelectedTab();
  assert(!folder.reveal_scroll_); // A stale cue cannot activate a replacement control.
  folder.RefreshScrollControls();
  folder.RevealSelectedTab();
  assert(folder.reveal_timer_);
  auto collapsed = folder.last_;
  collapsed.pop_back();
  collapsed.back().collapsed = true;
  folder.Publish(collapsed);
  folder.controls_.pop_back();
  folder.RefreshScrollControls();
  assert(!folder.reveal_scroll_ && !folder.reveal_direction_ && folder.scroll_.VerticalOffset() == 980);
}
""".replace("TYPES", types)
            .replace("RESOLVE", resolve)
            .replace("REVEAL", reveal)
            .replace("PUBLISH", publish)
            .replace("HIDE", hide)
            .replace("REGULAR_INTERRUPT", PEER.method(view, "void InterruptSelectedTabReveal()"))
            .replace("PRIVATE_INTERRUPT", PEER.method(private, "void InterruptSelectedTabReveal()"))
            .replace("INTERRUPT", PEER.method(sidebar, "void InterruptReveal()"))
            .replace("SAME", PEER.method(sidebar, "static bool SameDragRows("))
        )
