"""Test actual Windows popover dismissal paths with a controllable animation clock."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1] / "WinUI"


class PopoverMotionTests(unittest.TestCase):
    def test_page_actions_dismissal(self):
        source = (ROOT / "PageActions.h").read_text()
        close = source[source.index("  void Dismiss() {") : source.index("  void OnOwnerDeactivated()")]
        finish = source[source.index("  void Resume() {") : source.index("  bool Place() const")]
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <utility>

enum class PageAction { kDismiss };
struct Panel {
  bool hit = true;
  void IsHitTestVisible(bool value) { hit = value; }
};
struct Popup {
  bool visible = true;
  explicit operator bool() const { return visible; }
  void IsOpen(bool value) { visible = value; }
  void Child(std::nullptr_t) {}
  void operator=(std::nullptr_t) { visible = false; }
};
struct Scrim {
  bool visible = true;
  void Close() { visible = false; }
};
struct Motion {
  bool hidden = false;
  std::function<void()> pending;
  void Stop() { pending = {}; }
  void HideAccessibility(Panel&) { hidden = true; }
  void RestoreAccessibility() { hidden = false; }
  void Play(Panel&, int, bool showing, std::function<void()> done) {
    assert(showing != hidden);
    pending = showing ? std::function<void()>{} : done;
  }
};
struct Owner {
  bool retiring_ = false, foreground_check_pending_ = true;
  int offset_ = 0, password_token_ = 0, permission_token_ = 0;
  bool animations = true;
  bool focused = false;
  void FocusPanel() { focused = true; }
  bool detail = false;
  void ClearTools() { detail = false; }
  bool BackFromTools() { return std::exchange(detail, false); }
  bool SidebarAnimationsEnabled() { return animations; }
  std::shared_ptr<int> open_ = std::make_shared<int>(0);
  Popup popup_;
  Scrim scrim_;
  Panel panel_;
  Motion motion_;
  Owner* context_ = this;
  void (*action_)(Owner*, PageAction) = [](Owner* owner, PageAction action) {
    assert(action == PageAction::kDismiss);
    owner->Close();
  };
  ACTUAL
  void Closed() {
    assert(!open_ && !retiring_ && !popup_ && !scrim_.visible);
    assert(!motion_.hidden && !motion_.pending && !foreground_check_pending_);
  }
};
int main() {
  Owner normal;
  normal.detail = true;
  normal.Dismiss();
  assert(!normal.detail && !normal.retiring_);
  normal.Dismiss();
  assert(normal.open_ && normal.retiring_ && normal.popup_);
  assert(!normal.panel_.hit && normal.scrim_.visible && normal.motion_.hidden);
  normal.Dismiss();
  auto done = normal.motion_.pending;
  done();
  normal.Closed();
  Owner invalidated;
  invalidated.Dismiss();
  invalidated.Close();
  invalidated.Closed();
  Owner reduced;
  reduced.animations = false;
  reduced.Dismiss();
  reduced.Closed();
  Owner again;
  again.Dismiss();
  auto stale = again.motion_.pending;
  again.Resume();
  stale();
  assert(again.open_ && !again.retiring_ && again.panel_.hit && again.focused);
  assert(!again.motion_.hidden && !again.motion_.pending);
  again.Close();
  again.Closed();
  Owner permission, password;
  permission.permission_token_ = 1;
  password.password_token_ = 1;
  for (auto* prompt : {&permission, &password}) {
    prompt->Dismiss();
    prompt->Closed();
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", close + finish))

    def test_page_sections(self):
        source = (ROOT / "PageTools.h").read_text()
        section = source[source.index("enum class Section") : source.index("PageToolBinding tools_")]
        navigate = source[source.index("void Back() {") : source.index("void BuildExtensions()")]
        dismiss = source[source.index("bool BackFromTools()") :]
        fixture = r"""
#include <cassert>
#include <string>
#include <cstddef>
namespace Windows::Foundation { template<class> struct IReference {}; }
struct Box { template<class T> T as(){ return {}; } };
Box box_value(double) { return {}; }
enum class FocusState { kNone, Programmatic };
struct Control {
  static inline Control* focused = nullptr;
  bool enabled = true;
  bool IsEnabled() const { return enabled; }
  void Focus(FocusState) { assert(enabled); focused = this; }
  void Text(const std::wstring&) {}
};
struct Scroll {
  double ActualHeight() const { return 420; }
  double ActualWidth() const { return 304; }
  double X() const { return -100; }
  void UpdateLayout() {}
  template<typename... Args> void ChangeView(Args...) {}
};
SECTION
struct Panel {
  using StackPanel = int;
  StackPanel overview_=1, subpanel_=2, options_=3, editor_=4, reset_confirm_=5;
  bool visible[6]{}, retiring_=false, open_=true, high_contrast_=false, motion=true;
  int outgoing_=0, slides=0;
  double start=0, distance=0;
  Section section_=Section::kOverview;
  Control css_, appearance_, css_edit_, reset_, back_;
  Scroll scroll_, outgoing_x_, panel_;
  struct Model { std::wstring css, status; } model_;
  void Visible(int id, bool on) { visible[id]=on; }
  void Fail(const wchar_t*) {}
  void Place() {}
  void FinishSlide() { outgoing_=0; }
  bool SidebarAnimationsEnabled() { return motion; }
  void SlideSections(int from, int to, double x, double dx, double height) {
    assert(!visible[from] && visible[to] && height==420);
    outgoing_=from; start=x; distance=dx; ++slides;
  }
  NAVIGATION
};
int main(){
  Panel p;
  p.ShowSection(Section::kOverview,false);
  assert(!p.slides && !p.BackFromTools());
  p.ShowSection(Section::kAppearance);
  assert(p.start==304 && p.outgoing_==p.overview_ && Control::focused==&p.back_);
  assert(p.BackFromTools());
  assert(p.start==-100 && p.distance==-304 && Control::focused==&p.appearance_);
  assert(!p.BackFromTools() && !p.outgoing_);
  p.ShowSection(Section::kAppearance);
  p.ShowSection(Section::kCSS);
  assert(p.visible[p.editor_] && Control::focused==&p.css_);
  p.Back();
  assert(!p.visible[p.editor_] && Control::focused==&p.css_edit_);
  p.ShowSection(Section::kReset);
  p.Back();
  assert(Control::focused==&p.reset_);
  p.ShowSection(Section::kReset);
  p.reset_.enabled=false;
  p.Back();
  assert(Control::focused==&p.back_);
  int count=p.slides;
  p.motion=false;
  p.Back();
  assert(p.visible[p.overview_] && !p.outgoing_ && Control::focused==&p.appearance_);
  p.motion=true;
  p.high_contrast_=true;
  p.ShowSection(Section::kAppearance);
  assert(p.visible[p.subpanel_] && p.slides==count && !p.outgoing_);
  p.retiring_=true;
  p.Back();
  assert(p.section_==Section::kAppearance);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("SECTION", section).replace("NAVIGATION", navigate + dismiss)
        )
