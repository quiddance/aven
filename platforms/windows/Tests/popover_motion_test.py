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
