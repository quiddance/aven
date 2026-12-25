"""Exercise the shared WinUI sidebar edge against an explicit clock."""

import unittest
from pathlib import Path

import links_settings_test


class SidebarMotionTests(unittest.TestCase):
    def test_pinned_and_overlay_edges_follow_the_same_slide(self):
        source = Path(__file__).resolve().parents[1] / "WinUI/SidebarMotion.h"
        fixture = r"""
#include <cassert>
#include <initializer_list>
#include "ACTUAL"
using namespace aven::winui;
int main() {
  using namespace std::chrono_literals;
  const SidebarSlide::Clock::time_point now{};
  SidebarReveal reveal;
  assert(!reveal.Ready(true, now));
  assert(!reveal.Ready(true, now + 99ms));
  reveal.Hold(false);
  assert(!reveal.Ready(true, now + 120ms));
  assert(reveal.Ready(true, now + 220ms));
  assert(!reveal.Ready(true, now + 221ms));
  assert(!reveal.Ready(false, now + 230ms));
  assert(!reveal.Ready(false, now + 449ms));
  reveal.Hold(true);
  assert(!reveal.Ready(false, now + 800ms));
  assert(!reveal.Ready(false, now + 1019ms));
  assert(reveal.Ready(false, now + 1020ms));
  // Escape/failed clipping at the hot edge must wait for a fresh crossing.
  reveal.Dismiss();
  reveal.Hold(false);
  assert(!reveal.Ready(true, now + 2s));
  assert(!reveal.Ready(false, now + 2100ms));
  assert(!reveal.Ready(true, now + 2110ms));
  assert(reveal.Ready(true, now + 2210ms));
  for (bool pinned : {false, true}) {
    for (bool left : {false, true}) {
      const auto hidden = SidebarFrame::For(326, false, pinned);
      const auto shown = SidebarFrame::For(326, true, pinned);
      for (bool opening : {false, true}) {
        SidebarSlide motion(opening ? hidden : shown, opening ? shown : hidden);
        const int duration = pinned ? 260 : 180;
        double previous = opening ? 0 : 326;
        for (int ms = 0; ms <= duration; ++ms) {
          assert(motion.Advance(now + std::chrono::milliseconds(ms)) == (ms < duration));
          const auto frame = motion.current;
          const double edge = 326 - std::abs(frame.Offset(326, left));
          assert(frame.Offset(326, left) * (left ? -1 : 1) >= 0);
          assert(frame.inset == (pinned ? edge : 0));
          assert(frame.clip == (pinned ? 0 : edge));
          assert(opening ? edge >= previous : edge <= previous);
          previous = edge;
          if (ms == 50) {
            assert(edge > 0 && edge < 326);
            SidebarSlide reverse(frame, motion.from);
            assert(reverse.Advance(now));
            assert(reverse.current.Offset(326, left) == frame.Offset(326, left));
            assert(!reverse.Advance(now + 1s));
            assert(reverse.current.Offset(326, left) == motion.from.Offset(326, left));
          }
        }
        assert(previous == (opening ? 326 : 0));
      }
    }
  }
  // Each curve at parameter 0.5. A linear translation or the old 250 ms
  // spring would miss both edges.
  SidebarSlide dock({}, {400, 0});
  dock.Advance(now);
  dock.Advance(now + 63700us);
  assert(dock.current.inset == 308);
  SidebarSlide hover({}, {0, 400});
  hover.Advance(now);
  hover.Advance(now + 61650us);
  assert(hover.current.clip == 350);

  for (double width : {257.0, 325.5, 480.0}) {
    SidebarSlide pin({0, width}, {width, 0});
    for (int ms = 0; ms <= 260; ++ms) {
      pin.Advance(now + std::chrono::milliseconds(ms));
      assert(pin.current.Offset(width, true) == 0);
      assert(pin.current.inset + pin.current.clip == width);
    }
    SidebarSlide fade({}, {0, width}, true);
    fade.Advance(now);
    assert(fade.current.opacity == 0 && fade.current.clip == width);
    fade.Advance(now + 40ms);
    assert(fade.current.opacity > 0 && fade.current.opacity < 1);
    SidebarSlide reverse(fade.current, {}, true);
    assert(reverse.current.opacity == fade.current.opacity);
    reverse.Advance(now);
    assert(reverse.Advance(now + 99ms));
    assert(reverse.current.opacity < fade.current.opacity);
    assert(reverse.current.Offset(width, false) == 0);
    assert(!reverse.Advance(now + 100ms));
    assert(reverse.current.opacity == 0 && reverse.current.clip == 0);
  }
}
""".replace("ACTUAL", str(source))
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_pointer_holds_and_resize_use_the_window_store(self):
        ui = Path(__file__).resolve().parents[1] / "WinUI"
        view = (ui / "AvenView.h").read_text()
        fixture = r"""
#include <cassert>
#include <initializer_list>
#include "platforms/desktop/prototype/aven_store.h"
#include "platforms/windows/WinUI/SidebarMotion.h"
using namespace aven::winui;
namespace desktop = aven::desktop;
namespace appearance = aven::desktop::appearance;

struct POINT { float x, y; };
enum { VK_RBUTTON, VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2 };
struct Peer {
  bool drag = false, rename = false, menu = false, capture = false;
  bool keyboard = false, blocked = false, editor = false;
  bool pointer_pressed_ = false, pointer_armed_ = false, resizing_ = false;
  bool pinned_sidebar_pointer_ = true, unload_prompt_presented_ = false;
  bool naming_presented_ = false, editing_presented_ = false;
  double width_ = 1200, height_ = 800, caption_inset_ = 100, title_height_ = 40;
  double resize_origin_ = 0, resize_start_ = 0;
  int native_ = 1, layouts = 0;
  std::optional<POINT> return_pointer_;
  std::optional<bool> sidebar_motion_, sidebar_motion_shown_;
  aven::desktop::AvenStore store_;
  SidebarReveal reveal_;
  struct { bool clip_page = true; } callbacks_;
  Peer& root_ = *this;
  Peer& spaces_ = *this;
  Peer& library_ = *this;
  Peer& command_bar_ = *this;
  Peer& background_ = *this;
  Peer& divider_ = *this;
  Peer& style() { return *this; }
  int clear() { return 0; }
  int divider() { return 1; }
  void Background(int) {}
  bool Swiping() { return false; }
  bool CanSwipeSpace() { return false; }
  bool InsideSpace(POINT) { return false; }
  int Root() { return 0; }
  Peer& TransformToVisual(int) { return *this; }
  POINT TransformPoint(POINT p) { return p; }
  bool website=false;
  void CancelSpaceSwipe() {}
  void PreviewDrawer(int) {}
  void CancelReturn() {}
  void CancelMotion() {}
  void CancelDrag() { drag = false; }
  bool DragActive() { return drag; }
  bool InlineTabRenameActive() { return rename; }
  void StopSidebarMotion(bool) { sidebar_motion_.reset(); }
  bool GetCursorPos(POINT*) { return false; }
  bool SidebarEditorOpen() { return editor; }
  bool presented() { return false; }
  bool IsWindowEnabled(int) { return true; }
  int GetForegroundWindow() { return 1; }
  bool BrowsingFocusAvailable(bool) { return !blocked; }
  bool GetCapture() { return capture; }
  bool ShortcutMenuOpen(Peer&) { return menu; }
  int GetAsyncKeyState(int) { return 0; }
  bool SidebarKeyboardFocus() { return keyboard; }
  bool RetryDeferredSidebarLayout() { return false; }
  void LayoutPage() { ++layouts; }
  void Resize(double, double, double) { LayoutPage(); }
ACTUAL
};

int main() {
  for (bool left : {false, true}) {
    Peer host;
    auto& store = host.store_;
    using Side = aven::desktop::SidebarPosition;
    store.SetSidebarPosition(left ? Side::kLeft : Side::kRight);
    auto sample = [&](double edge, bool down = false, double y = 120) {
      host.TrackSidebarPointer(left ? edge : host.width_ - edge, y, down);
    };
    const double pos = host.SidebarWidth() - 2;
    sample(pos);
    sample(pos, true);
    sample(pos + 29.5, true);
    sample(pos + 50.5, true);
    sample(pos + 50.5);
    assert(store.sidebar_width() == 370.5 && !host.resizing_);
    store.ToggleSidebar();
    sample(2, false, 12);  // caption
    assert(!host.reveal_.deadline);
    sample(2);
    assert(host.reveal_.deadline);
    host.HoldSidebarReveal();  // Owned popup takes activation between ticks.
    assert(!host.reveal_.deadline);
    sample(2);
    assert(host.reveal_.deadline && !store.sidebar_revealed());
    host.reveal_.deadline = SidebarReveal::Clock::time_point{};
    sample(2);
    assert(store.sidebar_revealed());
    sample(550);
    assert(host.reveal_.deadline);
    host.HoldSidebarReveal();
    assert(!host.reveal_.deadline && store.sidebar_revealed());
    for (bool* hold : {&host.menu, &host.keyboard, &host.drag, &host.rename,
                       &host.capture, &host.blocked}) {
      sample(550);
      assert(host.reveal_.deadline);
      host.reveal_.deadline = SidebarReveal::Clock::time_point{};
      *hold = true;
      sample(550);
      assert(store.sidebar_revealed() && !host.reveal_.deadline);
      *hold = false;
      sample(550);
      assert(host.reveal_.deadline && store.sidebar_revealed());
    }
    sample(host.SidebarWidth() - 3, true);
    sample(550, true);
    assert(!host.resizing_ && store.sidebar_width() == 370.5);
    host.editor = true;
    assert(!host.DismissSidebarReveal());
    host.editor = false;
    assert(host.DismissSidebarReveal() && !store.sidebar_revealed());
    host.HoldSidebarReveal();
    sample(2, true);
    sample(2);
    assert(!host.reveal_.deadline);
    for (bool* hold : {&host.menu, &host.capture, &host.blocked}) {
      *hold = true;
      sample(2);
      *hold = false;
      sample(2);
      assert(!host.reveal_.deadline);
    }
    sample(550);
    sample(2);
    assert(host.reveal_.deadline && host.DismissSidebarReveal());
    host.sidebar_motion_ = true;
    assert(host.DismissSidebarReveal() && !host.sidebar_motion_);
    store.ToggleSidebar();
    assert(store.sidebar_width() == 370.5 && !host.DismissSidebarReveal());
  }
}
"""
        methods = (
            "void TrackSidebarPointer(",
            "double SidebarWidth(",
            "bool LeftSidebar(",
            "void StopPinnedSidebarResize(",
            "void CancelReveal(",
            "void ResetReveal(",
            "void HoldSidebarReveal(",
            "bool DismissSidebarReveal(",
        )
        source = "\n".join(links_settings_test.method(view, f"  {method}") for method in methods)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", source))

    def test_failed_mixed_clip_reapplies_the_reset_viewport_once(self):
        native = (Path(__file__).resolve().parents[1] / "chromium/window.cc").read_text()
        layout = links_settings_test.method(native, "  void Layout(int x, int y, int width, int height, bool visible)")
        capture = layout[: layout.index("    if (pinned_settings_layout_)")]
        retry = native[native.index("    if (reveal && !resetting_sidebar_reveal_)") :]
        retry = retry[: retry.index("    if (!owns_viewport())\n      return false;\n    library_page_fade_.Settle")]
        fixture = r"""
#include <cassert>
#include <optional>
#include <utility>
struct Host {
  struct NativeLayout {
    int x, y, width, height;
    bool visible;
    bool operator==(const NativeLayout&) const = default;
  };
  bool resetting_sidebar_reveal_ = false, owner_live = true, fit = true;
  bool publish = true, stale_owner = false, stale_library = false, fail_retry = false;
  std::optional<NativeLayout> sidebar_reset_layout_;
  int pinned_library_serial_ = 1, attempts = 0, cancellations = 0;
  double sidebar_clip_left_ = 0, sidebar_clip_right_ = 0;
  NativeLayout target{326, 40, 874, 700, true};
  NativeLayout positioned{}, input{};
  CAPTURE
    assert(false);  // Cancellation and retry must defer synchronous layouts.
  }
  bool LayoutFitsOwner(const NativeLayout& value) { return fit && value == target; }
  int PinnedSettingsContext() { return 4; }
  bool cancel_pinned_sidebar_reveal_(int owner, int context) {
    assert(owner == 5 && context == 4 && ++cancellations == 1);
    sidebar_clip_left_ = sidebar_clip_right_ = 0;
    if (publish) {
      Layout(0, 0, 0, 0, false);
      Layout(target.x, target.y, target.width, target.height, target.visible);
    }
    if (stale_owner) owner_live = false;
    if (stale_library) ++pinned_library_serial_;
    return true;
  }
  bool ApplyLayout(const NativeLayout& layout) {
    assert(++attempts <= 2);
    const int owner = 5, library_serial = pinned_library_serial_;
    const bool window = true;
    const auto owns_viewport = [&] { return owner_live; };
    positioned = layout;
    if (attempts == 2) {
      assert(resetting_sidebar_reveal_ && positioned == target);
      Layout(12, 20, 52, 22, false);
      if (!fail_retry) {
        assert(!sidebar_clip_left_ && !sidebar_clip_right_);
        input = positioned;
        return true;
      }
    }
    const bool reveal = true;
    RETRY
    return false;
  }
};
int main() {
  for (bool left : {false, true}) {
    for (int reason = 0; reason <= 5; ++reason) {
      Host host;
      host.target.x = left ? 326 : 0;
      (left ? host.sidebar_clip_left_ : host.sidebar_clip_right_) = 162;
      host.stale_owner = reason == 1;
      host.stale_library = reason == 2;
      host.fit = reason != 3;
      host.publish = reason != 4;
      host.fail_retry = reason == 5;
      assert(host.ApplyLayout({left ? 164 : 0, 40, 1036, 700, true}) == (reason == 0));
      assert(host.cancellations == 1 && !host.resetting_sidebar_reveal_);
      assert(!host.sidebar_reset_layout_);
      assert(host.attempts == ((reason == 0 || reason == 5) ? 2 : 1));
      if (reason == 0) assert(host.input == host.target);
      else assert(!host.input.visible);
    }
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("CAPTURE", capture).replace("RETRY", retry)
        )

    def test_private_library_opens_from_a_settled_dock(self):
        private = (Path(__file__).resolve().parents[1] / "WinUI/PrivateWindow.h").read_text()
        method = links_settings_test.method(private, "  bool OpenDownloadLibrary(")
        fixture = r"""
#include <cassert>
#include <memory>
enum class LibrarySection { kDownloads, kMedia };
struct Host : std::enable_shared_from_this<Host> {
  struct Key { int window = 7; bool operator==(const Key&) const = default; } key_;
  struct { struct { int context = 4; } browser; } callbacks_;
  Host* library_ = this;
  Host* downloads_ = this;
  void (*library_activation_)(int, bool) = nullptr;
  bool library_available_ = true, sidebar_visible_ = true, sidebar_motion_ = true;
  bool opened = false, accept = true, retire = false, change_focus = false;
  int calls = 0, foreground = 7;
  double layout_sidebar_width_ = 125;
  bool CanPresentPinnedLibrary(int owner, int context) {
    return owner == key_.window && context == 4;
  }
  int GetForegroundWindow() { return foreground; }
  bool MediaPanelBound() { return false; }
  bool open() { return opened; }
  void Close() {}
  void StopSidebarMotion(bool publish) { assert(!publish); sidebar_motion_ = false; }
  void Layout() {
    assert(!sidebar_motion_);
    layout_sidebar_width_ = sidebar_visible_ ? 326 : 0;
    if (retire) ++key_.window;
    if (change_focus) foreground = 0;
  }
  bool Open(bool, double width, int owner, LibrarySection) {
    ++calls;
    assert(owner == 7 && width == 326 && layout_sidebar_width_ == width);
    return opened = accept;
  }
  LibrarySection section() { return LibrarySection::kDownloads; }
  void BlockBrowsing(bool) {}
  void FocusAfterOwnerLayout(LibrarySection) {}
  METHOD
};
int main() {
  for (int reason = 0; reason < 4; ++reason) {
    auto host = std::make_shared<Host>();
    host->accept = reason != 1;
    host->retire = reason == 2;
    host->change_focus = reason == 3;
    assert(host->OpenDownloadLibrary() == (reason == 0));
    assert(host->calls == (reason < 2 ? 1 : 0));
    assert(host->layout_sidebar_width_ == 326 && !host->sidebar_motion_);
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("METHOD", method))

    def test_keyboard_and_restored_focus_keep_the_regular_sidebar(self):
        view = (Path(__file__).resolve().parents[1] / "WinUI/AvenView.h").read_text()
        methods = ("bool SidebarOrDividerFocused(", "bool SidebarKeyboardFocus(", "void ToggleSidebar(")
        actual = "\n".join(links_settings_test.method(view, f"  {method}") for method in methods)
        fixture = r"""
#include <cassert>
#include "platforms/desktop/prototype/aven_store.h"
enum class FocusState { Unfocused, Pointer, Keyboard, Programmatic };
enum class PinnedSidebarPreference { kVisible };
enum class WorkspaceCommand { kSetSidebarVisible };
enum class Action { kDismiss };
constexpr size_t kRegularSidebarFocusArgument = 2;
struct Control {
  ::FocusState focus = ::FocusState::Unfocused;
  explicit operator bool() const { return focus != ::FocusState::Unfocused; }
  template<typename T> T try_as() const { return *this; }
  ::FocusState FocusState() const { return focus; }
  void Focus(::FocusState state) { focus = state; }
};
struct Host {
  aven::desktop::AvenStore store_;
  Control sidebar_host_, sidebar_toggle_, divider_, empty_search_;
  bool regular_child_ = false;
  size_t argument = 0;
  struct { ::Control Control() { return {}; } } address_;
  struct {
    void (*workspace_action)(int, WorkspaceCommand, const char*, const wchar_t*) = nullptr;
    int context = 0;
  } callbacks_;
  Host& library_ = *this;
  Host& command_bar_ = *this;
  Host& quick_view_ = *this;
  Host& recent_tabs_ = *this;
  Host& downloads_ = *this;
  bool foreground = true, has_page_ = true, pinned_sidebar_save_ = false;
  bool restoring_pinned_sidebar_ = false;
  int width_ = 1000, height_ = 800, caption_inset_ = 0, dismissals = 0;
  bool open() const { return false; }
  bool presented() const { return false; }
  bool SidebarEditorOpen() const { return false; }
  bool ChromeHasFocus() const { return foreground; }
  Control ShortcutFocusedElement(Control element) const { return element; }
  bool RequestPinnedSidebarPreference(PinnedSidebarPreference, bool) { return true; }
  void Close() {}
  void CancelReveal() {}
  void Resize(int, int, int) {}
  void Perform(Action, size_t index) { ++dismissals; argument = index; }
  ACTUAL
};
int main() {
  Host h;
  h.sidebar_host_.focus = FocusState::Pointer;
  assert(!h.SidebarKeyboardFocus());
  h.sidebar_host_.focus = FocusState::Programmatic;
  assert(h.SidebarKeyboardFocus());
  h.foreground = false;
  assert(!h.SidebarKeyboardFocus());
  h.ToggleSidebar();
  assert(h.dismissals == 1);  // Chromium owned focus despite stale XAML focus.
  h.foreground = true;
  h.ToggleSidebar();
  h.sidebar_host_.focus = FocusState::Keyboard;
  assert(h.SidebarKeyboardFocus());
  h.ToggleSidebar();
  assert(h.dismissals == 2);
  h.ToggleSidebar();
  h.sidebar_host_ = {};
  h.divider_.focus = FocusState::Keyboard;
  h.ToggleSidebar();
  assert(h.dismissals == 3);
  h.ToggleSidebar();
  h.divider_ = {};
  h.ToggleSidebar();
  assert(h.dismissals == 5);  // Title-button hide retains normal page focus.
  h.sidebar_toggle_.focus = FocusState::Keyboard;
  h.pinned_sidebar_save_ = true;
  h.ToggleSidebar();
  assert(h.argument == kRegularSidebarFocusArgument);
  h.ToggleSidebar();
  assert(h.argument == kRegularSidebarFocusArgument);
  h.foreground = false;
  h.ToggleSidebar();
  assert(h.argument == 0);  // Ctrl+S from the page with stale title focus.
  h.foreground = true;
  h.regular_child_ = true;
  h.ToggleSidebar();
  assert(h.argument == 0);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", actual))

    def test_secondary_title_toggle_preserves_split_and_page_focus(self):
        windows = Path(__file__).resolve().parents[1]
        ui = (windows / "WinUI/window.cpp").read_text()
        bridge = (windows / "chromium/ui_bridge.h").read_text()
        native = (windows / "chromium/window.cc").read_text()
        argument = next(line for line in bridge.splitlines() if "kRegularSidebarFocusArgument =" in line)
        callback = ui[ui.index("    view_callbacks_.action = ") :]
        callback = callback[: callback.index("    view_callbacks_.resolve = ")]
        focus = native[native.index("        const bool sidebar_title = index") :]
        focus = focus[: focus.index("        // A fast navigation")]
        fixture = r"""
#include <cassert>
#include <cstddef>
#include <optional>
#include <utility>
ARGUMENT
enum class Action { kDismiss, kSelect };
struct AvenWindow {
  bool secondary = false, split_layout_ = false, command_open_ = false;
  bool pinned_sidebar_preferences_bound_ = true, pinned_tab_focus_bound_ = true;
  bool can_use_page_history_ = true;
  int host_ = 1, split = 0, page = 0, title = 0, fallback = 0;
  std::optional<int> command_focus_target_;
  int pending_catalog_action_ = 0;
  struct { void Reset() {} } catalog_origin_;
  struct Callbacks {
    void* context;
    void (*action)(void*, Action, size_t);
  } view_callbacks_{}, callbacks_{this, [](void* context, Action action, size_t index) {
    static_cast<AvenWindow*>(context)->Dispatch(action, index);
  }};
  bool IsRegularSecondary() { return secondary; }
  bool IsPrimaryOwner(int) { return !secondary; }
  bool IsPinnedRegularChildCommandOwner() { return secondary; }
  int GetForegroundWindow() { return host_; }
  bool IsWindowVisible(int) { return true; }
  bool IsWindowEnabled(int) { return true; }
  bool CanTraversePageFocus() { return true; }
  AvenWindow* active() { return this; }
  int CaptureRegularChildReturnTarget() { return 7; }
  void QueueSidebarTitleReturn() { ++title; }
  void QueuePinnedPageFocus(AvenWindow&, std::optional<int>, std::nullopt_t,
                            std::nullopt_t, bool, bool) { ++page; }
  void FocusPinnedSplitAfterCommand() { ++split; }
  void Focus() { ++fallback; }
  void Dispatch(Action action, size_t index) {
    switch (action) {
      case Action::kDismiss: {
        FOCUS
        (void)run;
        break;
      }
      case Action::kSelect: assert(index == kRegularSidebarFocusArgument); break;
    }
  }
  void Send(size_t index = kRegularSidebarFocusArgument, Action action = Action::kDismiss) {
    CALLBACK
    view_callbacks_.action(this, action, index);
  }
};
int main() {
  AvenWindow host;
  host.secondary = true;
  host.split_layout_ = true;
  host.Send();
  host.Send(1);
  host.Send(kRegularSidebarFocusArgument, Action::kSelect);
  assert(host.split == 1 && !host.page && !host.title);
  host.split_layout_ = false;
  host.Send();
  assert(host.page == 1 && !host.title);
  host.secondary = false;
  host.Send();
  assert(host.title == 1);
  host.pinned_tab_focus_bound_ = false;
  host.Send();
  host.pinned_tab_focus_bound_ = true;
  host.can_use_page_history_ = false;
  host.Send();
  assert(host.fallback == 2 && host.title == 1);
}
"""
        source = fixture.replace("ARGUMENT", argument).replace("CALLBACK", callback).replace("FOCUS", focus)
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_title_toggle_returns_only_to_the_same_unique_renderer(self):
        native = (Path(__file__).resolve().parents[1] / "chromium/window.cc").read_text()
        actual = links_settings_test.method(native, "  void QueueSidebarTitleReturn()")
        fixture = r"""
#include <cassert>
#include <functional>
#include <optional>
#include <utility>
using HWND = int;
namespace base {
template<typename T> using WeakPtr = T*;
constexpr auto BindRepeating = [](auto fn, auto... args) {
  return std::bind_front(fn, args...);
};
}
HWND focus = 2, capture = 0;
HWND GetFocus() { return focus; }
HWND GetCapture() { return capture; }
struct WindowsWindow {
  struct PinnedRendererFocusTarget { HWND hwnd; int document; };
  WindowsWindow& weak_factory_ = *this;
  WindowsWindow* GetWeakPtr() { return this; }
  int host_ = 1, page = 4, document = 5;
  HWND child = 7;
  bool current = true;
  int* active() { return &page; }
  bool IsPrimarySiteFocus(HWND owner, HWND site) { return owner == 1 && site == 2; }
  HWND PinnedFocusableViewport(int*) { return current ? 3 : 0; }
  bool MatchesPinnedRendererFocusTarget(PinnedRendererFocusTarget target, int&, HWND viewport) {
    return viewport == 3 && target.document == document;
  }
  HWND UniquePinnedRendererFocusChild(int&, HWND) { return child; }
  std::optional<PinnedRendererFocusTarget> CaptureRegularChildReturnTarget() {
    if (!child) return std::nullopt;
    return PinnedRendererFocusTarget{child, document};
  }
  std::function<bool()> allowed;
  void QueuePinnedPageFocus(int& source, std::optional<PinnedRendererFocusTarget> target,
                            std::nullopt_t, std::nullopt_t, bool closing, bool returning,
                            std::function<bool()> guard) {
    assert(&source == active() && target && target->hwnd == 7 && !closing && !returning);
    allowed = std::move(guard);
  }
  ACTUAL
};
int main() {
  WindowsWindow owner;
  focus = 9;
  owner.QueueSidebarTitleReturn();
  assert(!owner.allowed);
  focus = 2;
  owner.child = 0;
  owner.QueueSidebarTitleReturn();
  assert(!owner.allowed);
  owner.child = 7;
  owner.QueueSidebarTitleReturn();
  assert(owner.allowed());
  focus = 7;
  assert(owner.allowed());
  focus = 9;
  assert(!owner.allowed());
  focus = 2;
  capture = 1;
  assert(!owner.allowed());
  capture = 0;
  owner.child = 8;
  assert(!owner.allowed());
  owner.child = 7;
  owner.current = false;
  assert(!owner.allowed());
  owner.current = true;
  ++owner.document;
  assert(!owner.allowed());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", actual))
