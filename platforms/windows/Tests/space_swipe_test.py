"""Exercise the Windows sidebar swipe policy with a controlled clock."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method


class SpaceSwipeTests(unittest.TestCase):
    def test_distance_reversal_flick_and_limits(self):
        fixture = r"""
#include <cassert>
#include "platforms/windows/WinUI/SpaceSwipe.h"

int main() {
  using aven::winui::SpaceSwipe;
  using namespace std::chrono_literals;
  const auto now = SpaceSwipe::Clock::time_point{};
  const std::vector<std::string> order{"one", "two", "three"};
  for (const auto& spaces : {order, std::vector<std::string>{"one"}}) {
    SpaceSwipe drawer{"one", 320};
    drawer.Advance(spaces, -80, now, true);
    assert(drawer.OpensDownloads(spaces) && !drawer.ShouldCommit(now));
    drawer.Advance(spaces, 80, now + 15ms, true);
    assert(!drawer.OpensDownloads(spaces) && drawer.Progress() == 0);
    drawer.Advance(spaces, -240, now + 40ms, true);
    assert(drawer.OpensDownloads(spaces) && drawer.ShouldCommit(now + 40ms));
    assert(drawer.Target(spaces).empty());
    SpaceSwipe back{{}, 320};
    back.Track(50, now);
    back.Track(75, now + 30ms);
    assert(back.ShouldCommit(now + 30ms));
    back.Track(-115, now + 50ms);
    assert(!back.ShouldCommit(now + 50ms));
  }
  assert(SpaceSwipe::DrawerWidth(320, 460, -1) == 240);
  assert(SpaceSwipe::DrawerWidth(320, 460, 0.25) == 295);
  assert(SpaceSwipe::DrawerWidth(320, 460, 0.5) == 350);
  assert(SpaceSwipe::DrawerWidth(320, 460, 1.5) == 460);
  assert(SpaceSwipe::DrawerWidth(0, 460, 0.5) == 230);
  SpaceSwipe reverse{"one", 320};
  reverse.Advance(order, -120, now, true);
  assert(reverse.OpensDownloads(order));
  reverse.Advance(order, 240, now + 10ms, true);
  assert(!reverse.OpensDownloads(order) && reverse.Target(order) == "two");
  reverse.Advance(order, -240, now + 20ms, true);
  assert(reverse.OpensDownloads(order) && !reverse.ShouldCommit(now + 20ms));
  reverse.Advance(order, -12, now + 30ms, true);
  assert(reverse.ShouldCommit(now + 30ms));
  SpaceSwipe middle{"two", 320};
  middle.Advance(order, -240, now, true);
  assert(!middle.OpensDownloads(order) && middle.Target(order) == "one");
  SpaceSwipe end{"three", 320};
  end.Advance(order, 240, now, true);
  assert(!end.OpensDownloads(order) && end.Progress() == 0);
  for (int sign : {-1, 1}) {
    aven::winui::SpaceSwipeAxis axis;
    for (int i = 0; i < 24; ++i) {
      const auto tick = now + i * 12ms;
      assert(!axis.Accept(false, sign * 28, tick));
      assert(!axis.Accept(true, sign * 4, tick));
    }
    assert(!axis.Accept(false, 2, now + 290ms));
    assert(axis.Accept(true, sign * 47, now + 292ms));
    assert(!axis.Accept(false, 120, now + 300ms));
    assert(!axis.Accept(true, sign, now + 500ms));
    assert(!axis.Accept(false, sign * 20, now + 501ms));
    assert(!axis.Accept(true, sign * 5, now + 502ms));
    axis.Reject(now + 510ms);
    assert(!axis.Accept(true, sign * 120, now + 550ms));
    assert(axis.Accept(true, sign * 120, now + 710ms));
  }
  for (const int sign : {-1, 1}) {
    SpaceSwipe drag{"two", 320};
    drag.Advance(order, sign * 120, now);
    assert(!drag.ShouldCommit(now));
    assert(drag.Target(order) == (sign > 0 ? "three" : "one"));
    drag.Advance(order, sign * 72, now + 100ms);
    assert(drag.Progress() == 0.5 && drag.ShouldCommit(now + 100ms));
    drag.Advance(order, -sign * 48, now + 115ms);
    assert(!drag.ShouldCommit(now + 115ms));
    drag.Advance(order, -sign * 144, now + 125ms);
    assert(drag.Progress() == 0 && drag.Target(order).empty());
    drag.Advance(order, -sign * 60, now + 140ms);
    drag.Advance(order, -sign * 60, now + 170ms);
    assert(drag.Direction() == -sign && drag.ShouldCommit(now + 170ms));
    drag.Advance(order, -sign * 3000, now + 230ms);
    assert(drag.Progress() == 1);
    assert(drag.AtLimit(-sign) && !drag.AtLimit(sign));
    static_assert(SpaceSwipe::idle < SpaceSwipe::axis_lock);
    drag.dispatched = true;
    drag.Advance(order, sign * 3000, now + 240ms);
    assert(drag.Direction() == -sign);
    SpaceSwipe edge{sign > 0 ? "three" : "one", 320};
    edge.Advance(order, sign * 400, now);
    assert(edge.Target(order).empty() && !edge.ShouldCommit(now));
    edge.Advance(order, -sign * 60, now + 15ms);
    edge.Advance(order, -sign * 60, now + 130ms);
    assert(!edge.ShouldCommit(now + 130ms));
    assert(edge.Target(order) == "two");
    assert(edge.Target({"two"}).empty());
    assert(edge.Target({}).empty());
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_selection_revalidates_adjacency_and_locks(self):
        winui = Path(__file__).resolve().parents[1] / "WinUI"
        picker = (winui / "SpacePicker.h").read_text()
        start = picker.index("  void ChooseAdjacent(")
        choose = picker[start : picker.index("\n  }", start) + 4]
        sidebar = (winui / "SidebarSpaces.h").read_text()
        start = sidebar.index("  void CheckSwipeProtection(")
        protect = sidebar[start : sidebar.index("\n  }", start) + 4]
        fixture = r"""
#include <cassert>
#include <optional>
#include "platforms/windows/WinUI/SpaceSwipe.h"
struct Adapter {
  struct SpaceControl { std::string id; bool selected; bool button; };
  std::vector<SpaceControl> controls_{{"one",true,true},{"two",false,true},{"three",false,true}};
  std::vector<std::string> locked_spaces_, space_order_{"one","two","three"};
  int calls = 0, menu_lifetime_ = 0;
  std::string snapshot_space_;
  std::optional<aven::winui::SpaceSwipe> swipe_;
  void Choose(const std::string& id, bool, int) {
    assert(id == "two");
    ++calls;
  }
  void StopSpaceMotion() { swipe_.reset(); snapshot_space_.clear(); }
  void ApplyRowMotion() {}
  CHOOSE
  PROTECT
};
int main() {
  Adapter view;
  view.ChooseAdjacent("one", "three");
  view.ChooseAdjacent("two", "three");
  view.ChooseAdjacent("one", "missing");
  view.locked_spaces_ = {"two"};
  view.ChooseAdjacent("one", "two");
  assert(view.calls == 0);
  view.swipe_.emplace(aven::winui::SpaceSwipe{"one",320});
  view.swipe_->Advance(view.space_order_, 240, {});
  view.CheckSwipeProtection({"three"});
  assert(view.swipe_);
  view.CheckSwipeProtection(view.locked_spaces_);
  assert(!view.swipe_);
  view.snapshot_space_ = "two";
  view.CheckSwipeProtection(view.locked_spaces_);
  assert(view.snapshot_space_.empty());
  view.locked_spaces_.clear();
  view.ChooseAdjacent("one", "two");
  assert(view.calls == 1);
}
""".replace("CHOOSE", choose).replace("PROTECT", protect)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_release_requests_the_page_before_the_animation_completes(self):
        sidebar = (Path(__file__).resolve().parents[1] / "WinUI/SidebarSpaces.h").read_text()
        start = sidebar.index("              if (lifetime.expired() || timer != swipe_timer_")
        release = sidebar[start : sidebar.index("            });", start)]
        fixture = r"""
#include <cassert>
#include <memory>
#include <optional>
#include "platforms/windows/WinUI/SpaceSwipe.h"
using aven::winui::SpaceSwipe;
struct Timer {
  int milliseconds = 0, starts = 0;
  void Interval(std::chrono::milliseconds interval) { milliseconds = interval.count(); }
  void Start() { ++starts; }
  bool operator==(const Timer&) const = default;
};
struct Adapter {
  enum class SpaceSlide { kAccept, kReturn };
  std::optional<SpaceSwipe> swipe_;
  std::vector<std::string> space_order_{"one", "two"};
  SpaceSwipe::Clock::time_point momentum_until_{};
  bool commit_swipe_ = false, space_motion_ = false, motion = true;
  int calls = 0;
  double accepted = 0;
  std::string destination;
  Timer swipe_timer_;
  bool SidebarAnimationsEnabled() const { return motion; }
  void AnimateSpace(int, double, SpaceSlide mode) {
    space_motion_ = mode == SpaceSlide::kAccept;
  }
  void StopSpaceMotion() { swipe_.reset(); space_motion_ = false; }
  void StopSpaceAnimation() { space_motion_ = false; }
  void ResetSwipe(bool, bool) { swipe_.reset(); }
  void commit(std::string source, std::string target, double progress) {
    assert(source == "one");
    assert(!target.empty() ? swipe_ && swipe_->dispatched : !swipe_);
    destination = target;
    accepted = progress;
    ++calls;
  }
  void release(Timer& timer, std::weak_ptr<int> lifetime) {
    RELEASE
  }
};
int main() {
  auto life = std::make_shared<int>(0);
  for (const bool motion : {false,true}) {
    for (const int direction : {-1,1}) {
      Adapter view;
      view.motion = motion;
      view.swipe_.emplace(SpaceSwipe{"one",320});
      view.swipe_->Advance(view.space_order_, direction * 60, {}, true);
      view.swipe_->Advance(view.space_order_, direction * 60, {}, true);
      view.commit_swipe_ = view.swipe_->ShouldCommit({});
      view.release(view.swipe_timer_, {});
      assert(view.calls == 0);
      view.release(view.swipe_timer_, life);
      assert(view.calls == 1 && view.accepted == 0.3125);
      assert(view.destination == (direction > 0 ? "two" : ""));
      assert(view.space_motion_ == (motion && direction > 0));
      // The single watchdog callback after a declined request only returns
      // the preview. It cannot submit a second selection.
      view.release(view.swipe_timer_, life);
      assert(view.calls == 1 && !view.swipe_ && !view.space_motion_);
    }
  }
}
""".replace("RELEASE", release)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_interruption_reversal_and_window_round_trip(self):
        winui = Path(__file__).resolve().parents[1] / "WinUI"
        sidebar = (winui / "SidebarSpaces.h").read_text()
        library = (winui / "LibraryView.h").read_text()
        regular = (winui / "AvenView.h").read_text()
        private = (winui / "PrivateWindow.h").read_text()
        start = sidebar.index("      swipe_->Advance(space_order_, delta, now, downloads);")
        admission = sidebar[start : sidebar.index("      if (SidebarAnimationsEnabled())", start)]
        start = library.index("    if (!return_axis_.Accept(")
        return_input = library[start : library.index("    if (!return_swipe_) {", start)]
        fixture = r"""
#include <cassert>
#include <functional>
#include <optional>
#include <span>
#include "platforms/windows/WinUI/SpaceSwipe.h"
using namespace aven::winui;
using namespace std::chrono_literals;
struct Timer {
  bool armed = true;
  operator bool() const { return armed; }
  void Stop() { armed = false; }
  void operator=(std::nullptr_t) { assert(!armed); }
};
enum class SidebarRowKind { kSpace };
struct SidebarRowDisplay {
  const char* id;
  SidebarRowKind kind = SidebarRowKind::kSpace;
  bool collapsed = false;
};
struct Sidebar {
  SpaceSwipeAxis swipe_axis_;
  std::optional<SpaceSwipe> swipe_;
  Timer swipe_timer_;
  std::vector<std::string> space_order_{"one","two"}, collapsed_pins_;
  std::string snapshot_space_;
  int momentum_direction_ = 0;
  bool tabs_only_ = false, allow = true;
  double clip = 0, opacity = 1;
  std::function<void(double,bool)> preview_drawer_ = [this](double p,bool) {
    clip = p * 460;
    opacity = 1 - p;
  };
  std::function<void(const std::string&)> swipe_theme_;
  void StopSpaceMotion() { ResetSwipe(); }
  void InterruptReveal() {}
  void ApplyRowMotion() {}
  bool can_preview(const std::string&) { return allow; }
  bool Sample(int delta, bool downloads = true) {
    if (!AcceptSwipeInput(true, delta)) return false;
    const auto now = SpaceSwipe::Clock::now();
    if (!swipe_) swipe_.emplace(SpaceSwipe{"one",320});
    ADMISSION
    if (drawer) preview_drawer_(swipe_->Progress(),false);
    return true;
  }
  SIDEBAR
};
struct Library {
  SpaceSwipeAxis return_axis_;
  Timer return_timer_;
  std::optional<SpaceSwipe> return_swipe_;
  std::function<void(bool)> return_preview_;
  bool open_ = true;
  struct Panel {
    double Opacity() { return 1; }
    double Width() { return 460; }
  } panel_, root_;
  double BrowserOpacity() { return 0; }
  void PresentMotion(double, double, bool, double) {}
  void SettleMotion(bool) {}
  void Sample(bool across, int delta) {
    const auto now = SpaceSwipe::Clock::now();
    struct Args { void Handled(bool) {} } args;
    RETURN_INPUT
    if (!return_swipe_) return_swipe_.emplace(SpaceSwipe{{},320});
    return_swipe_->Track(delta, now);
  }
  LIBRARY
};
struct Owner {
  Sidebar spaces_;
  Library library_;
  struct Store {
    bool revealed = true;
    void SetSidebarRevealed(bool shown) { revealed = shown; }
  } store_;
  bool drawer_motion_ = false;
  std::optional<int> return_pointer_ = 1;
  int width_ = 1, height_ = 1, caption_inset_ = 0;
  void CancelReveal() {}
  void PreviewDrawer(double) {}
  void Resize(int,int,int) {}
  REGULAR
};
enum class WindowActivationState { Deactivated, Active };
struct Private {
  Library* library_;
  bool window_=true, close_queued_=false;
  struct {int exits=0; void Exit(){++exits;}} website_{};
  Owner* split_surface_ = nullptr;
  void StopSidebarMotion() {}
  void Activate(bool active) {
    auto* self = this;
    struct Args {
      bool active;
      auto WindowActivationState() const {
        return active ? ::WindowActivationState::Active : ::WindowActivationState::Deactivated;
      }
    } args{active};
    PRIVATE
  }
};
int main() {
  for (const int reversal : {60, 120, 240}) {
    Sidebar s;
    if (reversal == 240) s.space_order_.resize(1);
    assert(s.Sample(-60) && s.clip > 0 && s.opacity < 1);
    s.allow = false;
    assert(s.Sample(reversal) && !s.swipe_ && s.clip == 0 && s.opacity == 1);
    if (reversal == 60) {
      s.allow = true;
      assert(s.Sample(60) && s.swipe_->Target(s.space_order_) == "two");
    }
  }
  for (int interrupt : {0,1,2,3}) {
    Owner owner;
    auto& s = owner.spaces_;
    assert(s.Sample(240) && s.swipe_);
    if (interrupt == 0) s.CancelSpaceSwipe(); // Escape
    if (interrupt == 1) s.CheckSwipeProtection({"two"});
    if (interrupt == 2) {
      const SidebarRowDisplay rows[] = {{"one"},{"three"},{"two"}};
      s.SetSpaceOrder(rows);
    }
    if (interrupt == 3) {
      owner.InterruptSelectedTabReveal(); // immediately regain foreground
      assert(!owner.return_pointer_ && !owner.store_.revealed);
    }
    assert(!s.swipe_ && !s.swipe_timer_);
    for (int i=0; i<8; ++i) assert(!s.Sample(80) && !s.swipe_);
    const auto resume = s.swipe_axis_.last + SpaceSwipe::idle;
    assert(s.swipe_axis_.Accept(true, 120, resume));
  }
  for (bool regular : {true,false}) {
    Owner owner;
    auto& lib = owner.library_;
    lib.Sample(true,240);
    assert(lib.return_swipe_);
    if (regular) owner.InterruptSelectedTabReveal();
    else {
      Private guest{&lib};
      guest.Activate(false);
      guest.Activate(true);
      assert(guest.website_.exits==1);
    }
    assert(!lib.return_swipe_ && !lib.return_timer_);
    lib.Sample(true,240);
    assert(!lib.return_swipe_);
  }
  for (int vertical : {5,120}) {
    Sidebar s;
    Library lib;
    for (int i=0; i<4; ++i) {
      s.Sample(30);
      s.AcceptSwipeInput(false, vertical);
      lib.Sample(true,30);
      lib.Sample(false,vertical);
    }
    assert(s.Swiping() == (vertical == 5));
    assert(lib.return_swipe_.has_value() == (vertical == 5));
  }
}
"""
        fixture = (
            fixture.replace("ADMISSION", admission)
            .replace("RETURN_INPUT", return_input)
            .replace(
                "SIDEBAR",
                "\n".join(
                    method(sidebar, symbol)
                    for symbol in (
                        "void SetSpaceOrder(",
                        "bool Swiping()",
                        "bool AcceptSwipeInput(",
                        "bool CancelSpaceSwipe()",
                        "void CheckSwipeProtection(",
                        "void ResetSwipe(",
                    )
                ),
            )
            .replace("LIBRARY", method(library, "void StopReturn(") + method(library, "bool CancelReturn("))
            .replace(
                "REGULAR",
                method(regular, "void InterruptSelectedTabReveal(") + method(regular, "void InterruptSidebarGestures("),
            )
            .replace("PRIVATE", method(private, "if (args.WindowActivationState() =="))
        )
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_lock_during_native_post_or_profile_loading(self):
        platforms = Path(__file__).resolve().parents[2]
        native = (platforms / "windows/chromium/window.cc").read_text()
        desktop = (platforms / "desktop/chromium/desktop.cc").read_text()
        finish = method(desktop, "void Desktop::FinishSpaceSwitch(")
        guard = finish[finish.index("  switching_space_ = false;") : finish.index("  auto space =")]
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <memory>
#include <string>
#include <vector>
namespace base {
template<typename T> using WeakPtr = T*;
struct SingleThreadTaskRunner {
  std::function<void()> pending;
  static SingleThreadTaskRunner* GetCurrentDefault() {
    static SingleThreadTaskRunner instance;
    return &instance;
  }
  void PostTask(int, std::function<void()> task) { pending = std::move(task); }
};
template<class F, class... A> auto BindOnce(F cb, A... args) {
  return [=]{ cb(args...); };
}
}
using HWND = int;
using RegularWindowHandle = int;
constexpr int FROM_HERE = 1;
bool IsRegularChildOwner(int) { return true; }
int GetForegroundWindow() { return 1; }
bool IsWindowEnabled(int) { return true; }
bool IsWindowVisible(int) { return true; }
struct SpaceDisplay { std::string id; bool selected; };
struct WindowsWindow {
  struct Weak {
    WindowsWindow* window;
    WindowsWindow* GetWeakPtr() { return window; }
  } weak_factory_{this};
  int host_ = 1, regular_child_handle_ = 1, selections = 0;
  bool regular_child_ready_ = false, pinned_close_queued_ = false;
  bool pinned_retire_failed_ = false, available = true;
  bool CanTraversePageFocus() { return true; }
  bool CanFocusAfterSpaceSwitch() { return true; }
  bool IsWorkspaceSpaceAccessible(const std::string& id) { return available && id == "two"; }
  std::vector<SpaceDisplay> Spaces() { return {{"one",true},{"two",false}}; }
  void SelectSpace(const std::string& id, bool) { assert(id == "two"); ++selections; }
  CHILD
  PRIMARY
  bool switching_space_ = true, space_switch_canceled_ = false;
  bool CanSwitchSpace() { return true; }
  std::string active_space_id_ = "one";
  struct Workspace {
    std::string space_id = "one";
    Workspace Space(std::string, int*) { return {}; }
  } workspace, *swift_workspace_ = &workspace;
  std::unique_ptr<int> regular_window_;
  void Finish(const std::string& id, bool was_accessible) {
    GUARD
    ++selections;
  }
};
int main() {
  for (bool child : {true,false}) {
    for (bool initially_open : {true,false}) {
      WindowsWindow w;
      w.available = initially_open;
      if (child) w.SelectSpaceFromPinnedRegularChildFooter("two");
      else w.SelectSpaceFromFooter("two");
      assert(w.selections == 0);
      w.available = false;
      base::SingleThreadTaskRunner::GetCurrentDefault()->pending();
      // An explicit click on an already locked Space can show unlock.
      assert(w.selections == !initially_open);
    }
  }
  WindowsWindow w;
  w.available = false;
  w.Finish("two", true);
  assert(!w.switching_space_ && w.selections == 0);
  w.available = true;
  w.Finish("two", true);
  assert(w.selections == 1);
}
"""
        fixture = (
            fixture.replace("CHILD", method(native, "void SelectSpaceFromPinnedRegularChildFooter("))
            .replace("PRIMARY", method(native, "void SelectSpaceFromFooter("))
            .replace("GUARD", guard)
        )
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_backdrop_interruption_and_motion_fallback(self):
        source = (Path(__file__).resolve().parents[1] / "WinUI/BrowserBackground.h").read_text()
        start = source.index("struct BackdropFrame {")
        end = source.index("class SpacePalette {", start)
        fixture = r"""
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <optional>
namespace Windows::UI {
struct Color {
  uint8_t A, R, G, B;
  bool operator==(const Color&) const = default;
};
}
ACTUAL
int main() {
  using namespace std::chrono_literals;
  const BackdropTransition::Clock::time_point now{};
  const BackdropFrame solid{{255, 28, 65, 180}, {255, 28, 65, 180}, {}, 0};
  const BackdropFrame gradient{{180, 235, 65, 100}, {180, 38, 215, 165},
                               {120, 100, 140, 255}, .15};
  BackdropTransition blend;
  blend.Set(solid, false);
  assert(blend.current == solid && !blend.running);
  blend.Set(gradient, true);
  blend.Advance(now);
  assert(blend.current == solid);
  blend.Advance(now + 45ms);
  const auto midway = blend.current;
  assert(midway.first.A < 255 && midway.first.A > 180);
  assert(midway.first.R > 28 && midway.first.R < 235);
  assert(midway.last.G > 65 && midway.last.G < 215);
  assert(midway.bottom.A > 0 && midway.bottom.A < 120 && midway.bottom.B == 255);
  assert(midway.grain > 0 && midway.grain < gradient.grain);
  blend.Set(gradient, true);
  assert(blend.start == now);
  blend.Set(solid, true);
  blend.Advance(now + 61ms);
  assert(blend.current == midway);
  blend.Advance(now + 101ms);
  assert(blend.current.grain < midway.grain && blend.current.bottom.B == 255);
  const auto reversing = blend.current;
  blend.Set(gradient, true);
  blend.Advance(now + 108ms);
  assert(blend.current == reversing && blend.from == reversing);
  blend.Advance(now + 187ms);
  assert(blend.current.first.A < reversing.first.A && blend.current.grain > reversing.grain);
  blend.Advance(now + 348ms);
  assert(blend.current == gradient && !blend.running);
  blend.Set(solid, false);
  blend.Set(gradient, true);
  blend.Advance(now + 350ms);
  blend.Set(gradient, false);
  blend.Advance(now + 380ms);
  assert(blend.current == gradient && !blend.running);
  blend.Set(gradient, true);
  assert(!blend.running);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", source[start:end]))

    def test_palette_preview_and_publication(self):
        source = (Path(__file__).resolve().parents[1] / "WinUI/BrowserBackground.h").read_text()
        start = source.index("class SpacePalette {")
        end = source.index("class BrowserBackground {", start)
        fixture = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <optional>
#include <string_view>
namespace Windows::UI { using Color = int; }
namespace appearance { constexpr double kDefaultBackgroundOpacity = 1; }
enum class SpaceAppearance { kAutomatic, kLight, kDark };
struct SpaceStyleDisplay {
  SpaceAppearance appearance;
  double effective_opacity, effective_grain;
  const wchar_t* tint;
  int gradient_count;
  double hue, second_hue, third_hue, saturation;
};
std::optional<int> ParseSpaceTint(std::wstring_view tint) {
  if (tint.empty()) return {};
  return tint.front();
}
ACTUAL
int main() {
  SpacePalette palette;
  wchar_t tint[] = L"one";
  SpaceStyleDisplay first{SpaceAppearance::kLight, .8, .1, tint, 0, 0, 0, 0, 0};
  SpaceStyleDisplay next{SpaceAppearance::kDark, .7, .2, nullptr, 3, .1, .2, .3, .9};
  assert(palette.Set(first));
  const auto original = palette.Current();
  assert(palette.Preview(&next));
  const auto preview = palette.Current();
  assert(preview.mode == SpaceAppearance::kDark && !preview.tint);
  assert(preview.gradient_count == 3 && preview.hues[2] == .3);
  assert(preview.opacity == .7 && preview.grain == .2 && preview.saturation == .9);
  assert(!palette.Preview(&next));
  tint[0] = L'x';
  assert(palette.Preview(nullptr) && palette.Current() == original);
  assert(palette.Current().tint == L'o' && palette.Current().grain == .1);
  assert(palette.Preview(&next));
  assert(!palette.Set(first));
  assert(palette.Current() == preview);
  assert(palette.Preview(nullptr) && palette.Current().tint == L'x');
  assert(palette.Preview(&next));
  assert(!palette.Set(next));
  assert(!palette.Preview(nullptr) && palette.Current() == preview);
}
""".replace("ACTUAL", source[start:end])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_backdrop_effects_disabled_and_high_contrast(self):
        winui = Path(__file__).resolve().parents[1] / "WinUI"
        source = (winui / "BrowserBackground.h").read_text()
        style = (winui / "SidebarStyle.h").read_text()
        fixture = r"""
#include <cassert>
#include <optional>
#include "platforms/desktop/prototype/appearance.h"
namespace Windows::UI {
struct Color {
  uint8_t A, R, G, B;
  bool operator==(const Color&) const = default;
};
}
namespace appearance = aven::desktop::appearance;
BYTE
COLOR
FRAME;
struct SpacePalette {
  struct Values {
    double opacity, grain;
    std::optional<Windows::UI::Color> tint;
    int gradient_count;
    std::array<double, 3> hues;
    double saturation;
  };
};
struct Paint {
  Windows::UI::Color surface_{255, 245, 248, 250};
  OVERLAY
  RESOLVE
};
int main() {
  Paint p;
  SpacePalette::Values palette{0, .7, Windows::UI::Color{255, 200, 120, 15},
                               3, {.21, .52, .68}, .7};
  for (const auto count : {0, 2, 3}) {
    palette.gradient_count = count;
    const auto normal = p.Resolve(palette, false, true, true, false);
    assert(normal.first.A > 0 && normal.first.A < 255 && normal.grain > 0);
    const auto opaque = p.Resolve(palette, false, false, false, false);
    assert(opaque.first.A == 255 && opaque.last.A == 255 && opaque.grain == 0);
    assert(opaque.first != p.surface_ && (opaque.bottom.A != 0) == (count == 3));
    const auto contrast = p.Resolve(palette, false, false, false, true);
    assert(contrast.first == p.surface_ && contrast.last == p.surface_);
    assert(contrast.bottom.A == 0 && contrast.grain == 0);
  }
}
"""
        fixture = (
            fixture.replace("BYTE", method(style, "inline uint8_t Byte("))
            .replace("COLOR", method(style, "inline Windows::UI::Color Color("))
            .replace("FRAME", method(source, "struct BackdropFrame {"))
            .replace("OVERLAY", method(source, "static Windows::UI::Color Overlay("))
            .replace("RESOLVE", method(source, "BackdropFrame Resolve("))
        )
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_editor_clamps_wheel_geometry_and_flushes_accepted_draft(self):
        source = (Path(__file__).resolve().parents[1] / "WinUI/SpaceEditor.h").read_text()
        fixture = r"""
#include <cassert>
#include <chrono>
#include <optional>
#include <string>
#include "platforms/desktop/prototype/appearance.h"
struct SpaceStyleDisplay {
  const char* id;
  const wchar_t *name, *symbol, *tint;
  double hue, spread, saturation, second_hue, third_hue, grain;
  int gradient_count;
};
STYLE_DRAFT;
struct Editor {
  struct Slider {
    double v = .0;
    double Value() const { return v; }
    void Value(double next) { v = next; }
    void IsChecked(bool) {}
    void IsEnabled(bool) {}
  } grain_, opacity_, custom_opacity_, remove_color_, add_color_;
  struct Field {
    std::wstring text;
    auto Text() const { return text; }
  } tint_;
  struct Clock {
    int starts = 0;
    void Start(){ ++starts; }
    void Stop(){}
    void Interval(std::chrono::milliseconds duration) { assert(duration.count() == 160); }
  } save_timer_;
  std::chrono::steady_clock::time_point save_at_;
  struct Draft {
    std::string id;
    std::wstring tint;
    struct Values { double grain = -1, effective_grain = 0, opacity = -1, effective_opacity = 0;
                    int gradient_count = 3; } values;
    auto Display() const { return values; }
  } draft_, written;
  std::optional<Draft> saved_;
  bool open_ = true, dirty_ = false, quit_key_ = false, composing_ = false, committing_ = false;
  bool pinned_owner_ = false, updating_ = false, save_failed_ = false, refuse = false;
  int commits = 0;
  const void* resolve_gradient_ = this;
  static auto ParseSpaceTint(std::wstring_view text) {
    return aven::desktop::appearance::ParseSpaceTint(text);
  }
  bool autosave() const { return true; }
  void StopTimer(){}
  bool CollectText() { return CollectTint(); }
  struct Sample { void PreviewSample(Draft::Values) {} } sample_background_;
  void UpdatePercentages(){}
  void UpdateAutosaveError(){}
  void Hide(bool){ open_ = false; }
  void preview_(Draft::Values) {}
  void PreviewTheme(){ DraftChanged(); }
  bool commit_(Draft::Values v){ ++commits; written.values = v; written.tint = draft_.tint; return !refuse; }
  struct Drag { size_t index; double dx, dy, start_x, start_y; bool moved = false; };
  std::optional<Drag> drag_;
  struct Surface {
    double width = 354, height = 0;
    double Width() const { return width; }
    void Width(double next) { width = next; }
    void Height(double next) { height = next; }
  } panel_, ring_, wheel_;
  void DrawHandles() {}
  double height_ = 520;
  double wheel_size_ = 324, raw_hue = 0, raw_saturation = 0;
  static constexpr double kTurn = 6.283185307179586;
  double HandleHue(size_t) const { return .42; }
  void MoveHandle(size_t index, double h, double s) {
    assert(index == 0);
    raw_hue = h;
    raw_saturation = s;
    DraftChanged();
  }
  void StopDrag(){drag_.reset();}
  METHODS
};
int main() {
  Draft projection({"edited", L"Space", L"star", L"#223344", .4, .3, .6, .2, .9, .42, 0});
  const auto solid = projection.Display();
  assert(solid.grain == .42 && !solid.hue && !solid.spread && !solid.saturation);
  assert(!solid.second_hue && !solid.third_hue);
  projection.values.gradient_count = 3;
  const auto gradient = projection.Display();
  assert(gradient.spread == .3 && gradient.third_hue == .9 && gradient.grain == .42);
  Editor e;
  for (double height : {520., 560., 650.}) {
    e.height_ = height;
    e.SizeWheel();
    assert(e.wheel_.height == e.wheel_.width && e.ring_.height == e.ring_.width);
    assert(e.wheel_.width >= 204 && e.wheel_.width <= 324);
    assert(std::abs(e.ring_.width * 143 / 324 - e.RadiusForWheel()) < .000001);
    assert(std::abs(e.ring_.width * 143 / 324 * 25 / 59 - e.InnerRadius()) < .000001);
    assert(e.RadiusForWheel() + 16 <= e.wheel_.width / 2);
  }
  e.drag_ = Editor::Drag{0, 0, 0, 162, 19};
  e.MoveDrag(162, 19);
  e.MoveDrag(162.3, 19.4);
  assert(!e.dirty_ && !e.drag_->moved && e.save_timer_.starts == 0);
  e.MoveDrag(162, 162);
  assert(e.raw_hue == .42 && e.raw_saturation > 1);
  e.MoveDrag(162, -20);
  assert(std::abs(e.raw_hue) < .000001 && e.raw_saturation < 0);
  assert(e.dirty_ && e.save_timer_.starts == 0);
  e.EndDrag();
  assert(e.save_timer_.starts == 1 && !e.drag_);
  e.tint_.text = L"#12Ab45";
  assert(e.CollectTint() && !e.draft_.values.gradient_count);
  e.tint_.text = L"#12Ab4Z";
  assert(!e.CollectTint() && e.draft_.tint == L"#12Ab45");
  e.grain_.v = 73;
  e.ChangeTexture(true);
  e.opacity_.v = 42;
  e.ChangeTexture(false);
  assert(e.save_timer_.starts == 3 && e.commits == 0);
  e.refuse = true;
  assert(!e.Finish(false) && e.dirty_ && e.open_ && e.save_failed_);
  e.refuse = false;
  assert(e.Finish(false) && !e.dirty_ && !e.open_ && e.commits == 2);
  assert(e.written.values.grain == .73 && e.written.values.opacity == .42);
  assert(e.written.tint == L"#12Ab45" && !e.written.values.gradient_count);
}
"""
        signatures = (
            "void SizeWheel(",
            "double RadiusForWheel(",
            "double InnerRadius(",
            "void MoveDrag(",
            "void EndDrag(",
            "bool CollectTint(",
            "void ChangeTexture(",
            "void DraftChanged(",
            "bool Flush(",
            "bool Finish(",
        )
        methods = "\n".join(method(source, signature) for signature in signatures)
        fixture = fixture.replace("STYLE_DRAFT", method(source, "struct Draft {"))
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("METHODS", methods))

    def test_manager_reauthorizes_only_unchanged_edit_and_refreshes_the_sample(self):
        windows = Path(__file__).resolve().parents[1]
        native = (windows / "chromium/spaces_manager_native.h").read_text()
        ui = (windows / "WinUI/SpacesManager.h").read_text()
        desktop = (windows.parent / "desktop/chromium/desktop.h").read_text()
        fixture = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <map>
#include <optional>
#include <string>
#include <vector>
BACKDROP;
DRAFT;
struct SpacesManagerSnapshot {
  struct Row { std::string id, folder; int kind = 0; };
  struct Column {
    std::string id, profile;
    int flags = 0, protection = 0;
    std::optional<SpaceEditorDraft> style;
    std::vector<Row> rows;
  };
  uint64_t revision = 1, rows_revision = 1;
  std::vector<Column> columns;
};
struct Native {
  struct {
    std::string editor_space = "work", editor_profile = "profile";
    bool editor_commit = false;
    std::optional<SpaceEditorDraft> editor;
    std::optional<SpacesManagerSnapshot> snapshot;
    uint64_t serial = 10, editor_ticket = 10;
    std::map<std::pair<std::string, std::string>, uint64_t> tickets;
  } native_spaces_;
  bool sealing = false;
  std::string PrivateSpaceStatus(const std::string&) const { return sealing ? "busy" : ""; }
  NATIVE
};
using ElementTheme = int;
namespace Windows::UI { using Color = int; }
enum class SpacesManagerAction { kEditSpace };
constexpr uint64_t kSpacesEditorCurrent = uint64_t{1} << 61;
constexpr uint64_t SpacesManagerCapability(SpacesManagerAction) { return 1; }
struct Column {
  std::string id = "work", profile_id = "profile";
  uint64_t ticket = 10;
  bool locked = false, protected_space = false, has_style = true, sample = true;
  int method = 0;
};
struct SpacesManagerColumn {
  const char* id = "work";
  const char* profile_id = "profile";
  struct {const char* id = "work";} style;
  uint64_t ticket = 11, capabilities = kSpacesEditorCurrent | 1;
  bool locked = false, protected_space = false;
  int method = 0;
};
struct UI {
  struct Editor {
    struct {std::string id = "work";} draft_;
    bool open = true;
    bool presented() const { return open; }
    void ApplyTheme(int, int) {}
  } editor, *editor_ = &editor;
  std::map<std::string, Column*> entries_;
  int editor_surface_ = 1, editor_theme_ = 2, cards = 0, all = 0;
  bool editor_contrast_ = false;
  struct { bool high_contrast() const {return false;} } style_;
  void RefreshBrushes() {++all;}
  void PaintColumn(Column& value) {assert(value.id == "work"); ++cards;}
  UI_METHODS
};
int main() {
  Native owner;
  auto& state = owner.native_spaces_;
  auto& old = state.snapshot.emplace();
  auto& work = old.columns.emplace_back();
  work.id = "work";
  work.profile = "profile";
  auto& saved = work.style.emplace();
  saved.id = work.id;
  saved.name = u"Work";
  saved.backdrop.gradient = SpaceBackdropStyle::Gradient{{.25, .75, 0}, .7, false};
  state.editor = saved;
  state.tickets[{"work", ""}] = 10;
  state.tickets[{"work", "tab"}] = 7;
  auto next = old;
  ++next.revision;
  owner.RefreshNativeSpacesTickets(next);
  assert(state.editor && state.editor_ticket == 11 && state.tickets.size() == 1);
  assert(owner.NativeSpacesTicket("work") == 11 && owner.NativeSpacesTicket("work", "tab") != 7);
  ++next.rows_revision;
  owner.RefreshNativeSpacesTickets(next);
  assert(state.editor && state.editor_ticket == 13);
  next.columns[0].rows.emplace_back();
  owner.RefreshNativeSpacesTickets(next);
  assert(state.editor && state.editor_ticket == 14);
  auto& target = next.columns[0];
  target.style->backdrop.opacity = .32;
  assert(owner.NativeSpaceEditorCurrent(next));
  target.style->grain = .51;
  assert(!owner.NativeSpaceEditorCurrent(next));
  target.style = saved;
  target.style->backdrop.gradient->saturation = .5;
  assert(!owner.NativeSpaceEditorCurrent(next));
  target.style = saved;
  target.style->name = u"Renamed";
  assert(!owner.NativeSpaceEditorCurrent(next));
  state.editor_commit = true;
  assert(owner.NativeSpaceEditorCurrent(next));
  target.profile = "other";
  assert(!owner.NativeSpaceEditorCurrent(next));
  target.profile = work.profile;
  for (int changed : {8, 16, 128}) {
    target.flags = changed;
    assert(!owner.NativeSpaceEditorCurrent(next));
  }
  target.flags = 0;
  target.protection = 1;
  assert(!owner.NativeSpaceEditorCurrent(next));
  target.protection = 0;
  owner.sealing = true;
  assert(!owner.NativeSpaceEditorCurrent(next));
  owner.sealing = false;
  state.editor_commit = false;
  owner.RefreshNativeSpacesTickets(next);
  assert(!state.editor && !state.editor_ticket && owner.NativeSpacesTicket("work") != 14);
  UI manager;
  Column before;
  SpacesManagerColumn after;
  assert(UI::EditorCurrent(before, after));
  after.capabilities = 1;
  assert(!UI::EditorCurrent(before, after));
  after.capabilities = kSpacesEditorCurrent;
  assert(!UI::EditorCurrent(before, after));
  after.capabilities |= 1;
  after.locked = true;
  assert(!UI::EditorCurrent(before, after));
  after.locked = false;
  after.profile_id = "other";
  assert(!UI::EditorCurrent(before, after));
  manager.entries_[before.id] = &before;
  manager.ApplyTheme(1, 2);
  assert(manager.cards == 1 && !manager.all);
  manager.editor.open = false;
  manager.ApplyTheme(1, 2);
  assert(manager.cards == 1 && !manager.all);
  manager.ApplyTheme(1, 3);
  assert(manager.cards == 1 && manager.all == 1);
}
"""
        ticket_start = native.index("uint64_t NativeSpacesTicket(")
        ticket = native[ticket_start : native.index("\n}", ticket_start) + 2]
        methods = (
            "static bool SameNativeSpacesRows(",
            "static bool SameNativeSpaceStyle(",
            "bool NativeSpaceEditorCurrent(",
            "void RefreshNativeSpacesTickets(",
        )
        fixture = (
            fixture.replace("BACKDROP", method(desktop, "struct SpaceBackdropStyle {"))
            .replace("DRAFT", method(desktop, "struct SpaceEditorDraft {"))
            .replace("NATIVE", ticket + "\n" + "\n".join(method(native, sig) for sig in methods))
            .replace("UI_METHODS", method(ui, "static bool EditorCurrent(") + "\n" + method(ui, "void ApplyTheme("))
        )
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_regular_page_fallback_is_rounded_and_scoped_to_each_pane(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/window.cc").read_text()
        start = source.index("  void RefreshSiteStyleBackdrop() {")
        end = source.index("  void ConfigureSiteStylePage(", start)
        fixture = r"""
#include <cassert>
#include <memory>
#include "platforms/desktop/prototype/appearance.h"
namespace appearance = aven::desktop::appearance;
namespace ui { constexpr int kColorWindowBackground = 17; }
namespace views {
std::unique_ptr<int> CreateRoundedRectBackground(int color, int radius, int inset) {
  assert(color == ui::kColorWindowBackground && radius == appearance::kPageCornerRadius && inset == 1);
  return std::make_unique<int>(color);
}
}
struct SiteStylePage {
  bool clear = false;
  bool transparent() const { return clear; }
  static auto FromWebContents(SiteStylePage* p) { return p; }
};
struct PaneView {
  std::unique_ptr<int> fill;
  SiteStylePage style;
  int changes = 0;
  auto web_contents() { return &style; }
  auto background() { return fill.get(); }
  void SetBackground(std::unique_ptr<int> b) { ++changes; fill = std::move(b); }
};
struct Window {
  bool board_ = false;
  struct Pane { PaneView* web; };
  PaneView first, second;
  Pane panes_[3] = {{&first}, {&second}, {nullptr}};
  ACTUAL
};
int main() {
  Window w;
  w.RefreshSiteStyleBackdrop();
  assert(!w.first.changes && !w.second.changes);
  w.board_ = true;
  w.RefreshSiteStyleBackdrop();
  assert(w.first.fill && w.second.fill);
  w.first.style.clear = true;
  w.RefreshSiteStyleBackdrop();
  w.RefreshSiteStyleBackdrop();
  assert(!w.first.fill && w.second.fill && w.first.changes == 2 && w.second.changes == 1);
  w.first.style.clear = false;
  w.second.style.clear = true;
  w.RefreshSiteStyleBackdrop();
  assert(w.first.fill && !w.second.fill);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", source[start:end]))
