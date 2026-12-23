"""Test actual Windows popover dismissal paths with a controllable animation clock."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1] / "WinUI"


class PopoverMotionTests(unittest.TestCase):
    def test_page_actions_dismissal(self):
        source = (ROOT / "PageActions.h").read_text()
        close = source[source.index("  void Escape() {") : source.index("  void Reposition()")]
        finish = source[source.index("  void Resume() {") : source.index("  bool Place() const")]
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <utility>

enum class PageAction { kDismiss, kPanelClosed };
enum { GW_OWNER };
struct Anchor {
  std::function<void()> pending;
  Anchor& DispatcherQueue() { return *this; }
  bool TryEnqueue(std::function<void()> callback) {
    pending = std::move(callback);
    return true;
  }
};
struct Panel {
  bool hit = true;
  void IsHitTestVisible(bool value) { hit = value; }
};
struct Popup {
  bool visible = true;
  explicit operator bool() const { return visible; }
  void IsOpen(bool value) { visible = value; }
  bool IsOpen() { return visible; }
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
  bool retiring_ = false, foreground_check_pending_ = false;
  bool notify_closed_ = true;
  int owner_ = 10, foreground = 30, retired = 0;
  Anchor anchor_;
  int GetForegroundWindow() const { return foreground; }
  int GetWindow(int window, int) { return window == 20 ? owner_ : 0; }
  int offset_ = 0, password_token_ = 0, permission_token_ = 0;
  bool animations = true;
  bool focused = false;
  void FocusPanel() { focused = true; }
  bool detail = false;
  void FinishSlide() {}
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
    if (action == PageAction::kPanelClosed) {
      ++owner->retired;
      assert(owner->open_);
      return;
    }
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
  normal.Escape();
  assert(!normal.detail && !normal.retiring_);
  normal.Dismiss();
  assert(normal.open_ && normal.retiring_ && normal.popup_);
  assert(!normal.panel_.hit && normal.scrim_.visible && normal.motion_.hidden);
  normal.Dismiss();
  auto done = normal.motion_.pending;
  done();
  normal.Closed();
  Owner outside;
  outside.detail = true;
  outside.Dismiss();
  assert(outside.retiring_ && outside.detail);
  auto dismiss = outside.motion_.pending;
  dismiss();
  outside.Closed();
  assert(!outside.detail);
  Owner invalidated;
  invalidated.Dismiss();
  invalidated.Close();
  invalidated.Closed();
  assert(!invalidated.retired);
  Owner blurred;
  blurred.OnOwnerDeactivated();
  blurred.foreground = 20;  // Own popup took focus.
  blurred.anchor_.pending();
  assert(blurred.open_ && !blurred.retired);
  blurred.foreground = 30;
  blurred.OnOwnerDeactivated();
  blurred.anchor_.pending();
  blurred.Closed();
  assert(blurred.retired == 1);
  blurred.Retire();
  assert(blurred.retired == 1);
  Owner old;
  old.notify_closed_ = false;
  old.Retire();
  old.Closed();
  assert(!old.retired);
  Owner replaced;
  replaced.OnOwnerDeactivated();
  replaced.Close();
  replaced.open_ = std::make_shared<int>(0);
  replaced.anchor_.pending();
  assert(replaced.open_ && !replaced.retired);
  Owner pending;
  pending.permission_token_ = 5;
  pending.Retire();
  assert(pending.retired == 1 && pending.permission_token_ == 5);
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
enum class FlowDirection { LeftToRight, RightToLeft };
struct Scroll {
  ::FlowDirection direction = FlowDirection::LeftToRight;
  ::FlowDirection FlowDirection() const { return direction; }
  double ActualHeight() const { return 420; }
  double ActualWidth() const { return 304; }
  double X() const { return -100; }
  void UpdateLayout() {}
  template<typename... Args> void ChangeView(Args...) {}
};
SECTION
struct Panel {
  struct StackPanel {
    int id;
    StackPanel(int value):id(value) {}
    operator int() const { return id; }
    double Opacity() const {return 0.4;}
  };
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
  assert(p.visible[p.overview_] && p.distance==0 && Control::focused==&p.appearance_);
  p.ShowSection(Section::kAppearance);
  assert(p.distance==0 && p.start==0.4);
  p.Back();
  assert(p.distance==0 && p.slides==count+3);
  count=p.slides;
  p.motion=true;
  p.high_contrast_=true;
  p.ShowSection(Section::kAppearance);
  assert(p.visible[p.subpanel_] && p.slides==count && !p.outgoing_);
  p.high_contrast_=false;
  p.panel_.direction = FlowDirection::RightToLeft;
  p.Back();
  assert(p.distance == 304 && p.section_ == Section::kOverview);
  p.ShowSection(Section::kAppearance);
  assert(p.distance == -304 && p.start == -100);
  p.retiring_=true;
  p.Back();
  assert(p.section_==Section::kAppearance);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("SECTION", section).replace("NAVIGATION", navigate + dismiss)
        )

    def test_profile_and_space_bound_toolbar(self):
        source = (ROOT / "PageActions.h").read_text()
        tools = (ROOT / "PageTools.h").read_text()
        binding = source[
            source.index("  void SetTools(") : source.index("  const std::array<Button, 3>& ExtensionPins")
        ]
        refresh = tools[tools.index("void RefreshPins()") : tools.index("void SetupPins()")]
        label = tools[tools.index("static std::wstring PinLabel") : tools.index("void RenderPins(")]
        fixture = r"""
#include <cassert>
#include <memory>
#include <string>
#include <cstdint>
enum class PageTool { kReadPins };
struct ToolModel {
  std::wstring profile;
  bool priv = false;
  static void Read(void* output, const wchar_t* profile, bool priv) {
    *static_cast<ToolModel*>(output) = {profile, priv};
  }
};
struct ToolChoice {
  std::wstring title;
  bool selected;
};
struct PageToolBinding {
  void* owner = nullptr;
  uint64_t generation = 0;
  bool (*perform)(void*,uint64_t,PageTool,const wchar_t*,bool,void*,decltype(&ToolModel::Read)) = nullptr;
  bool toolbar = true;
};
struct Panel {
  PageToolBinding tools_, toolbar_tools_;
  bool notify_closed_ = false;
  std::shared_ptr<int> tool_life_ = std::make_shared<int>();
  std::wstring visible;
  void RenderPins(const ToolModel& snapshot) { visible=snapshot.profile; }
  BINDING
  REFRESH
  LABEL
  static bool Read(void* owner, uint64_t token, PageTool command, const wchar_t*, bool,
                   void* output, decltype(&ToolModel::Read) visit) {
    assert(command == PageTool::kReadPins);
    auto panel = static_cast<Panel*>(owner);
    // Profile and Space changes both replace the binding generation.
    visit(output, token == 2 ? L"Work / A" : token == 7 ? L"Work / B" : L"Personal", token == 3);
    if(token == 5) {
      PageToolBinding work{owner, 2, Read};
      panel->SetTools(&work);
    }
    if(token == 6)
      panel->SetTools(nullptr);
    return token != 4;
  }
};
int main() {
  Panel panel;
  auto bind = [&](uint64_t token, bool toolbar = true) {
    PageToolBinding binding{&panel, token, Panel::Read, toolbar};
    panel.SetTools(&binding);
  };
  bind(1);
  assert(panel.visible == L"Personal");
  bind(2);
  assert(panel.visible == L"Work / A");
  bind(7);
  assert(panel.visible == L"Work / B");
  bind(2);
  assert(panel.visible == L"Work / A");
  bind(1, false);
  assert(panel.visible == L"Work / A");
  bind(3);
  assert(panel.visible.empty());
  bind(2);
  bind(4);
  assert(panel.visible.empty());
  bind(5);
  assert(panel.visible == L"Work / A");
  bind(6);
  assert(panel.visible.empty());
  assert(Panel::PinLabel({L"Example",false},L"Work")==L"Pin Example to this Space (“Work” profile)");
  assert(Panel::PinLabel({L"Example",true},L"Work")==L"Unpin Example from this Space (“Work” profile)");
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("BINDING", binding).replace("REFRESH", refresh).replace("LABEL", label)
        )

    def test_extension_consent_requires_a_current_owner_and_explicit_choice(self):
        source = (ROOT / "AvenPromptUi.h").read_text()
        finish = source[source.index("void FinishPrompt(") : source.index("bool ShowPrompt(")]
        cancel = source[source.index("void EndPrompt(") : source.index("// A renderer")]
        fixture = r"""
#include <cassert>
#include <map>
#include <memory>
struct Overlay {
  struct Dialog {
    bool enabled = true;
    bool IsPrimaryButtonEnabled() const { return enabled; }
    void Hide() {}
  } dialog;
  int root = 1;
  bool closes = true;
  bool Close() { return closes; }
};
struct Key { int context = 1; };
int live_root = 1;
int ApplicationQuitRoot(Key) { return live_root; }
struct Session {
  std::shared_ptr<Overlay> overlay = std::make_shared<Overlay>();
  Key source;
  struct Grant {
    bool checked = true;
    explicit operator bool() const { return true; }
    Grant IsChecked() const { return *this; }
    bool Value() const { return checked; }
  } grant;
  bool cancelled = false;
  struct Timer { void Stop() {} } consent_delay;
  int* result = nullptr;
  void reply(void*, bool accept, const wchar_t*, size_t, bool access) {
    assert(*result == -1);
    *result = accept * 2 + access;
  }
};
std::map<void*, Session> active_prompts;
std::map<int,int> application_quit_dialogs;
ACTUAL
int main() {
  for (int i=0; i<7; ++i) {
    int result = -1;
    auto& session = active_prompts[&result];
    session.result = &result;
    application_quit_dialogs[1] = 1;
    live_root = i == 1 ? 0 : 1;
    session.overlay->dialog.enabled = i != 2;
    session.overlay->closes = i != 3;
    session.grant.checked = i != 5;
    if (i == 4)
      EndPrompt(&result, true);
    FinishPrompt(&result, i != 0);
    FinishPrompt(&result, true);
    assert(result == (i == 5 ? 2 : i == 6 ? 3 : 0));
    assert(active_prompts.empty() && application_quit_dialogs.empty());
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", finish + cancel))

    def test_native_retirement_and_reader_handoff(self):
        native = (ROOT.parent / "chromium/window.cc").read_text()
        bridge = (ROOT.parent / "chromium/page_actions_bridge.h").read_text()
        enums = bridge[bridge.index("enum class PageAction") : bridge.index("};") + 2]
        prepare = native[
            native.index("  bool PrepareReaderForPageAction(") : native.index("  void RunPinnedPageAction(")
        ]
        regular = native[
            native.index("  void RunPinnedPageAction(") : native.index("    if (action == PageAction::kExitReader)")
        ]
        private = native[native.index("  void RunPrivatePageAction(") :]
        private = private[: private.index("    const auto weak")]
        fixture = r"""
#include <cassert>
#include <memory>
#include <optional>
#include <string_view>
ENUMS
using PinnedPageActionTarget = int;
struct Owner {
  struct Session { int token; } regular_tools_{7}, toolbar_tools_{3}, private_tools_{9};
  std::optional<int> pinned_page_action_target_ = 1, private_page_action_target_ = 2;
  std::optional<int> pinned_page_action_focus_ = 10;
  bool pinned_password_ = false, pinned_permission_ = false;
  bool pinned_page_actions_bound_ = true;
  int host_ = 10, current = 1, interrupt = 0;
  struct Route { int scope; };
  std::optional<Route> route = Route{0};
  bool detached = false;
  int files = 0;
  auto CurrentShortcutRoute() const { return route; }
  bool IsDetachedWindow() const { return detached; }
  void RunBrowserShortcut(Route key, std::string_view command) {
    assert(key.scope == 0 && command == "openFile");
    ++files;
  }
  struct Reader { int source = 1; bool showing = true; };
  std::shared_ptr<Reader> reader_ = std::make_shared<Reader>();
  struct Live {
    bool alive = true;
    struct Weak {
      Live* owner;
      explicit operator bool() const { return owner->alive; }
    };
    Weak GetWeakPtr() { return {this}; }
  } weak_factory_;
  Owner* pinned_page_actions_ = this;
  bool can_act(int host, int) {
    assert(host == host_ && weak_factory_.alive);
    if (interrupt == 8)
      weak_factory_.alive = false;
    return interrupt != 9;
  }
  int PresentationContext() { return 1; }
  std::optional<int> CurrentPinnedPanelTarget() const { return current; }
  bool MatchesReader(int target) const { return reader_ && reader_->source == target; }
  bool SamePinnedPageActionTarget(int left, int right) const { return left == right; }
  void ExitReader(bool restore_focus) {
    assert(!restore_focus && reader_->showing);
    reader_->showing = false;
    if (interrupt == 1) weak_factory_.alive = false;
    if (interrupt == 2) reader_.reset();
    if (interrupt == 3) pinned_page_action_target_.reset();
    if (interrupt == 4) pinned_page_action_target_ = 2;
    if (interrupt == 5) current = 2;
    if (interrupt == 6) pinned_password_ = true;
    if (interrupt == 7) pinned_permission_ = true;
    if (interrupt == 10) reader_->showing = true;
    if (interrupt == 11) ++regular_tools_.token;
    if (interrupt == 12) pinned_page_actions_bound_ = false;
  }
  PREPARE
  REGULAR }
  PRIVATE }
};
int main() {
  Owner chooser;
  chooser.RunPinnedPageAction(PageAction::kOpenFile);
  chooser.detached = true;
  chooser.RunPinnedPageAction(PageAction::kOpenFile);
  chooser.detached = false;
  chooser.route->scope = 1;
  chooser.RunPinnedPageAction(PageAction::kOpenFile);
  chooser.route.reset();
  chooser.RunPinnedPageAction(PageAction::kOpenFile);
  assert(chooser.files == 1);
  Owner panel;
  panel.pinned_permission_ = true;
  panel.RunPinnedPageAction(PageAction::kPanelClosed);
  assert(!panel.pinned_page_action_target_ && !panel.pinned_page_action_focus_);
  assert(!panel.regular_tools_.token && panel.toolbar_tools_.token == 3);
  assert(panel.pinned_permission_ && panel.private_page_action_target_ == 2);
  panel.RunPrivatePageAction(PageAction::kPanelClosed);
  assert(!panel.private_page_action_target_ && !panel.private_tools_.token);
  for (auto action : {PageAction::kShare, PageAction::kSave, PageAction::kPrint,
                      PageAction::kReload, PageAction::kSiteSettings,
                      PageAction::kCertificate, PageAction::kDevTools}) {
    for (int i = 0; i <= 12; ++i) {
      Owner owner;
      owner.interrupt = i;
      assert(owner.PrepareReaderForPageAction(action, 1) == (i == 0));
      if (!i)
        assert(!owner.reader_->showing);
    }
  }
  Owner other;
  assert(!other.PrepareReaderForPageAction(PageAction::kPrint, 2));
  assert(other.PrepareReaderForPageAction(PageAction::kMute, 1));
  assert(other.PrepareReaderForPageAction(PageAction::kZoomIn, 1));
  assert(other.reader_->showing);
  other.reader_.reset();
  assert(other.PrepareReaderForPageAction(PageAction::kShare, 1));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            fixture.replace("ENUMS", enums)
            .replace("PREPARE", prepare)
            .replace("REGULAR", regular)
            .replace("PRIVATE", private),
        )
