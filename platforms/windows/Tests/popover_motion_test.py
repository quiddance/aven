"""Test actual Windows popover dismissal paths with a controllable animation clock."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1] / "WinUI"


class PopoverMotionTests(unittest.TestCase):
    def test_web_prompt_decoration_preserves_native_choices(self):
        source = (ROOT / "WebPrompt.h").read_text()
        kinds = (ROOT.parents[1] / "desktop/chromium/web_prompt_kind.h").read_text()
        roles = source[source.index("    const bool login") : source.index("    const auto title")]
        choices = source[source.index("    dialog.PrimaryButtonText") : source.index("\n  }\n};")]
        fixture = r"""
#include <cassert>
#include <string>
KINDS
using aven::WebPromptKind;
enum class PromptKind { kNormal, kPermission };
enum class ContentDialogButton { None, Close, Primary };
struct Dialog {
  std::wstring primary, close;
  ContentDialogButton initial = ContentDialogButton::None;
  PromptKind kind = PromptKind::kNormal;
  bool editor = false, decorated = false;
  void PrimaryButtonText(const wchar_t* label) { primary = label; }
  void CloseButtonText(const wchar_t* label) { close = label; }
  void DefaultButton(ContentDialogButton value) { initial = value; }
};
struct AvenPrompt {
  static void Decorate(Dialog& dialog, PromptKind kind, bool editor) {
    dialog.decorated = true;
    dialog.kind = kind;
    dialog.editor = editor;
  }
};
struct Request { WebPromptKind kind; };
Dialog Present(Request request) {
  Dialog dialog;
  ROLES
  CHOICES
  return dialog;
}
int main() {
  using enum WebPromptKind;
  for (auto kind : {kAlert, kConfirm, kText, kServer, kProxy, kExternal}) {
    const auto dialog = Present({kind});
    assert(dialog.decorated);
    assert(dialog.editor == (kind == kText || kind == kServer || kind == kProxy));
    assert((dialog.kind == PromptKind::kPermission) == (kind == kExternal));
    assert(dialog.initial == (kind == kExternal ? ContentDialogButton::Close : ContentDialogButton::Primary));
    assert(dialog.close == (kind == kAlert ? L"" : L"Cancel"));
    assert(dialog.primary == (kind == kExternal ? L"Open App" :
        kind == kServer || kind == kProxy ? L"Sign In" : L"OK"));
  }
}
"""
        fixture = fixture.replace("KINDS", kinds).replace("ROLES", roles).replace("CHOICES", choices)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_matched_outside_release_and_capture_loss(self):
        source = (ROOT / "CommandScrim.h").read_text()
        body = source[source.index("  static int MouseButton") : source.index("  int top_inset_")]
        close = source[source.index("  void CloseAfterInput") : source.index("  void SetTopInset")]
        close += links_settings_test.method(source, "  void SetOpacity(")
        close += links_settings_test.method(source, "  BYTE DimAlpha(")
        close += source[source.index("  bool Open(bool dim") : source.index("    const auto instance")]
        close += "    (void)dim; (void)opacity; assert(false);\n  }"
        fields = source[source.index("  HWND window_") : source.index("\n};")]
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <utility>
#include <algorithm>
#include <cmath>
using HWND = void*;
using BYTE = uint8_t;
constexpr int LWA_ALPHA = 2;
BYTE Byte(double fraction) { return static_cast<BYTE>(std::lround(fraction * 255)); }
using UINT = unsigned int;
using UINT32 = uint32_t;
using LRESULT = intptr_t;
using LPARAM = intptr_t;
using WPARAM = uintptr_t;
using LONG_PTR = intptr_t;
#define CALLBACK
#define GET_XBUTTON_WPARAM(w) (w)
#define GET_POINTERID_WPARAM(w) (w)
struct CREATESTRUCTW { void* lpCreateParams; };
enum { WM_NCCREATE, WM_MOUSEACTIVATE, WM_POINTERACTIVATE, WM_MOUSEMOVE,
       WM_LBUTTONDOWN, WM_LBUTTONUP, WM_RBUTTONDOWN, WM_RBUTTONUP, WM_MBUTTONDOWN,
       WM_MBUTTONUP, WM_XBUTTONDOWN, WM_XBUTTONUP, WM_CAPTURECHANGED,
       WM_POINTERDOWN, WM_POINTERUP, WM_POINTERCAPTURECHANGED, WM_NCDESTROY, WM_TIMER,
       GWLP_USERDATA, MA_NOACTIVATE, PA_NOACTIVATE, XBUTTON1, XBUTTON2,
       VK_LBUTTON, VK_MBUTTON, VK_RBUTTON, VK_XBUTTON1, VK_XBUTTON2 };
LONG_PTR userdata;
HWND captured;
int held = -1;
int timers = 0;
int SetTimer(HWND, int id, int, void*) { ++timers; return id; }
void SetWindowLongPtrW(HWND, int, LONG_PTR value) { userdata = value; }
LONG_PTR GetWindowLongPtrW(HWND, int) { return userdata; }
int DefWindowProcW(HWND, UINT, WPARAM, LPARAM) { return -1; }
void DestroyWindow(HWND) { userdata = 0; }
int GetAsyncKeyState(int key) { return held == key ? 0x8000 : 0; }
void SetCapture(HWND window) { captured = window; }
HWND GetCapture() { return captured; }
void ReleaseCapture() { captured = nullptr; }
struct CommandScrim {
  double opacity_ = 0.12;
  mutable BYTE alpha = 31;
  void SetLayeredWindowAttributes(HWND, int, BYTE value, int) const { alpha = value; }
  FIELDS
  CLOSE
  ACTUAL
  int calls = 0, completions = 0, cancellations = 0;
  bool immediate = false;
  void* context_ = this;
  void dismiss_(void*) {
    ++calls;
    if (immediate || !finish_input_)
      CloseAfterInput();
  }
  CommandScrim() {
    window_ = this;
    userdata = reinterpret_cast<LONG_PTR>(this);
    finish_input_ = [](void* context, bool released) {
      auto self = static_cast<CommandScrim*>(context);
      if (released) {
        assert(!captured && !self->input_pending());
        ++self->completions;
      } else {
        ++self->cancellations;
      }
      self->CloseAfterInput();
    };
  }
  void send(int message, int value = 0) {
    assert(window_);
    assert(Procedure(window_, message, value, 0) == 0 || message == WM_MOUSEMOVE);
  }
};
int main() {
  CommandScrim pop;
  pop.send(WM_RBUTTONDOWN);
  assert(pop.calls == 1 && pop.input_pending() && captured == &pop);
  pop.send(WM_LBUTTONUP);
  pop.send(WM_RBUTTONUP);
  assert(!pop.window_ && !captured && pop.calls == 1 && pop.completions == 1);
  CommandScrim touch;
  touch.send(WM_POINTERDOWN, 10);
  assert(touch.calls == 1 && touch.input_pending());
  touch.send(WM_POINTERUP, 11);
  touch.send(WM_POINTERUP, 10);
  assert(!touch.window_ && touch.calls == 1 && touch.completions == 1);
  CommandScrim cancelled;
  cancelled.send(WM_POINTERDOWN, 8);
  cancelled.send(WM_POINTERCAPTURECHANGED, 9);
  cancelled.send(WM_POINTERCAPTURECHANGED, 8);
  assert(!cancelled.window_ && cancelled.cancellations == 1 && !cancelled.completions);
  CommandScrim retired;
  retired.send(WM_LBUTTONDOWN);
  retired.CloseAfterInput();
  retired.send(WM_LBUTTONUP);
  assert(!retired.window_ && !retired.completions && !retired.cancellations);
  CommandScrim immediate;
  immediate.immediate = true;
  immediate.send(WM_MBUTTONDOWN);
  assert(immediate.close_pending_);
  immediate.send(WM_MBUTTONUP);
  assert(!immediate.window_ && immediate.calls == 1 && !immediate.completions);
  CommandScrim lost;
  lost.send(WM_XBUTTONDOWN, XBUTTON2);
  held = VK_XBUTTON2;
  ReleaseCapture();
  lost.send(WM_CAPTURECHANGED);
  lost.send(WM_MOUSEMOVE);
  assert(timers == 1 && lost.window_);
  held = -1;
  lost.send(WM_TIMER, 1);
  assert(!lost.window_ && lost.calls == 1 && lost.cancellations == 1 && !lost.completions);
  for (bool pointer : {false, true}) {
    CommandScrim held_press;
    held_press.finish_input_ = nullptr;
    held_press.send(pointer ? WM_POINTERDOWN : WM_LBUTTONDOWN, 8);
    held_press.CloseAfterInput();  // Escape before release.
    assert(held_press.window_ && !held_press.visible() && held_press.alpha == 1);
    assert(!held_press.Open());  // New popup must draw its own dimmer.
    held_press.SetOpacity(0.5);
    held_press.SetOpacity(1);
    assert(held_press.alpha == 1);
    held_press.send(pointer ? WM_POINTERUP : WM_LBUTTONUP, 8);
    assert(!held_press.window_ && !captured && !held_press.calls);
  }
  CommandScrim delayed;
  delayed.finish_input_ = nullptr;
  delayed.send(WM_LBUTTONDOWN);
  assert(!delayed.calls);
  delayed.send(WM_LBUTTONUP);
  assert(!delayed.window_ && delayed.calls == 1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("FIELDS", fields).replace("CLOSE", close).replace("ACTUAL", body)
        )

    def test_reduced_motion_starts_with_fade_only(self):
        source = (ROOT / "PopoverMotion.h").read_text()
        prepare = source[source.index("  void Prepare(") : source.index("  void Stop(")]
        fixture = r"""
#include <cassert>
struct UIElement {
  mutable double alpha = 0;
  mutable bool hit = false;
  void IsHitTestVisible(bool value) const { hit = value; }
  void Opacity(double value) const { alpha = value; }
};
struct TranslateTransform {
  mutable double offset = 10;
  void Y(double value) const { offset = value; }
};
struct Motion {
  bool animate = true;
  bool SidebarAnimationsEnabled() { return animate; }
  void Stop() {}
  void RestoreAccessibility() {}
  static constexpr double kOffset = 5;
  ACTUAL
};
int main() {
  UIElement panel;
  TranslateTransform transform;
  Motion motion;
  motion.Prepare(panel, transform);
  assert(panel.hit && panel.alpha == 0.4 && transform.offset == 5);
  motion.animate = false;
  motion.Prepare(panel, transform);
  assert(panel.hit && panel.alpha == 0.4 && transform.offset == 0);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", prepare))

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
  double opacity = 1;
  void Opacity(double value) { opacity = value; }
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
  bool visible = true, held = false;
  bool input_pending() const { return held; }
  void CloseAfterInput() { visible = false; }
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
  bool retiring_ = false, faded_ = false, foreground_check_pending_ = false;
  bool notify_closed_ = true;
  int owner_ = 10, foreground = 30, retired = 0, dismissed = 0;
  Anchor anchor_;
  int GetForegroundWindow() const { return foreground; }
  int GetWindow(int window, int) { return window == 20 ? owner_ : 0; }
  int offset_ = 0, password_token_ = 0, permission_token_ = 0;
  bool editing = false;
  bool composing() const { return editing; }
  bool focused = false;
  void FocusPanel() { focused = true; }
  bool detail = false;
  void FinishSlide() {}
  void ClearTools() { detail = false; }
  bool BackFromTools() { return std::exchange(detail, false); }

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
    assert(!owner->scrim_.held);
    ++owner->dismissed;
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
  for (bool held : {false, true}) {
    Owner press;
    press.scrim_.held = true;
    press.Dismiss();
    auto fade = press.motion_.pending;
    if (held)
      fade();
    assert(!press.dismissed && press.retiring_ && !press.panel_.hit);
    press.scrim_.held = false;
    press.FinishOutsideInput(true);
    if (!held) {
      assert(!press.dismissed && press.retiring_);
      fade();
    }
    press.Closed();
    assert(press.dismissed == 1 && !press.retired);
  }
  for (bool capture_lost : {false, true}) {
    Owner stale;
    stale.scrim_.held = true;
    stale.Dismiss();
    auto fade = stale.motion_.pending;
    fade();
    if (capture_lost)
      stale.FinishOutsideInput(false);
    else
      stale.Retire();
    stale.scrim_.held = false;
    stale.FinishOutsideInput(true);
    stale.Closed();
    assert(stale.retired == 1 && !stale.dismissed);
  }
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
  Owner composing;
  composing.detail = composing.editing = true;
  composing.Escape();
  assert(composing.detail && !composing.retiring_);
  composing.editing = false;
  composing.Escape();
  assert(!composing.detail && !composing.retiring_);
  composing.Escape();
  assert(composing.retiring_);
  auto fade = composing.motion_.pending;
  fade();
  composing.Closed();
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
    prompt->scrim_.held = true;
    prompt->Dismiss();
    assert(prompt->retiring_ && prompt->dismissed == 0);
    assert(!prompt->panel_.hit && !prompt->panel_.opacity && prompt->motion_.hidden);
    prompt->scrim_.held = false;
    prompt->FinishOutsideInput(true);
    prompt->Closed();
    assert(prompt->dismissed == 1);
    Owner cancelled;
    cancelled.permission_token_ = prompt->permission_token_;
    cancelled.password_token_ = prompt->password_token_;
    cancelled.scrim_.held = true;
    cancelled.Dismiss();
    cancelled.FinishOutsideInput(false);
    cancelled.Closed();
    assert(!cancelled.dismissed);
    Owner escape;
    escape.permission_token_ = prompt->permission_token_;
    escape.password_token_ = prompt->password_token_;
    escape.Escape();
    escape.Closed();
    assert(escape.dismissed == 1);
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
  bool Place() { return true; }
  void Retire() { assert(false); }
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
        refresh = tools[tools.index("void RefreshPins()") : tools.index('#include "ExtensionToolbar.h"')]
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
    visit(output, token == 2 ? L"Work / A" : token == 7 ? L"Work / B" : token == 3 ? L"Private" : L"Personal", token == 3);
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
  assert(panel.visible == L"Private");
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
            native.index("  void RunPinnedPageAction(") : native.index(
                "    if (action == PageAction::kExitReader)", native.index("  void RunPinnedPageAction(")
            )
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
  std::shared_ptr<Reader> private_reader_ = std::make_shared<Reader>(Reader{2});
  auto& ReaderSlot(bool priv) { return priv ? private_reader_ : reader_; }
  struct Key { int window = 20; bool operator==(const Key&) const = default; } private_key_;
  bool private_page_actions_bound_ = true;
  std::shared_ptr<int> private_tab_context_ = std::make_shared<int>(1);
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
  bool can_act(int host, int* context) {
    assert(host == private_key_.window && context == private_tab_context_.get());
    return interrupt != 9;
  }
  int PresentationContext() { return 1; }
  std::optional<int> ReaderTarget(bool priv) const { return priv ? 2 : current; }
  bool MatchesReader(int target, bool priv) {
    return ReaderSlot(priv) && ReaderSlot(priv)->source == target;
  }
  bool SamePinnedPageActionTarget(int left, int right) const { return left == right; }
  void ExitReader(bool restore_focus, bool priv) {
    if (priv) {
      assert(!restore_focus && private_reader_->showing);
      private_reader_->showing = false;
      if (interrupt == 1) private_key_.window++;
      if (interrupt == 2) private_tab_context_.reset();
      if (interrupt == 3) private_page_action_target_.reset();
      if (interrupt == 4) private_tools_.token++;
      return;
    }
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
  for (int i : {0, 1, 2, 3, 4, 9}) {
    Owner owner;
    owner.interrupt = i;
    assert(owner.PrepareReaderForPageAction(PageAction::kPrint, 2, true) == (i == 0));
    assert(owner.reader_->showing && !owner.private_reader_->showing);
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
