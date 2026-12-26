"""Run Aven's actual capture presentation methods with local WinUI stand-ins."""

import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("capture_peers", Path(__file__).with_name("links_settings_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)
WINDOWS = Path(__file__).resolve().parents[1]
UI = (WINDOWS / "WinUI/DeveloperCapture.h").read_text()
BRIDGE = (WINDOWS / "chromium/settings_shortcut_icon_bridge.h").read_text()
TYPES = BRIDGE[BRIDGE.index("enum class CaptureAction") : BRIDGE.index("using PublishDeveloperCapture")]


def methods(*signatures):
    return "\n".join(PEER.method(UI, signature) for signature in signatures)


class DeveloperCaptureUITests(unittest.TestCase):
    def test_find_and_capture_cannot_park_over_one_another(self):
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        fixture = r"""
#include <cassert>
struct View {
  bool developer_capture_=false,find_open_=false,eligible=true;
  struct {
    bool composition=false;
    bool composing() const {return composition;}
    bool Show(int,bool){return true;}
  } find_bar_;
  struct {
    int XamlRoot(){return 1;}
    bool presented(){return false;}
    void Close(){}
    void Dismiss(bool){}
  } quick_view_,space_editor_,downloads_,command_bar_,root_;
  bool PageFocusAvailable(bool)const{return eligible;}
  void ResetReveal(){}
  START
  FIND
};
int main() {
  View view;
  assert(view.CanStartDeveloperCapture());
  assert(view.ShowFind(true));
  assert(!view.CanStartDeveloperCapture());
  view.find_open_=false;
  view.find_bar_.composition=true;
  assert(!view.CanStartDeveloperCapture());
  view.find_bar_.composition=false;
  view.developer_capture_=true;
  assert(!view.ShowFind(false)&&!view.find_open_);
  assert(!view.CanStartDeveloperCapture());
  view.developer_capture_=false;
  assert(view.CanStartDeveloperCapture());
}
"""
        fixture = fixture.replace("START", PEER.method(view, "bool CanStartDeveloperCapture("))
        fixture = fixture.replace("FIND", PEER.method(view, "bool ShowFind("))
        PEER.LinksSettingsTests.compile_run(self, fixture)

    def test_navigation_during_save_replays_only_live_owner_layout(self):
        source = (WINDOWS / "WinUI/window.cpp").read_text()
        start = source.index("case WM_ENABLE:")
        enable = source[start : source.index("case WM_WINDOWPOSCHANGED:", start)]
        fixture = r"""
#include <cassert>
constexpr int WM_ENABLE=10;
struct Owner {
  int hwnd_=2, page=1, shown=1;
  bool primary_lifetime_=true,primary_ready_=true,primary_close_queued_=false;
  bool regular_close_queued_=false,view_=true,island_=true,site_=true;
  bool full_regular_window_=true, secondary=true, enabled=true, registered=true;
  struct { int context=3; } callbacks_;
  bool IsRegularSecondary(){return secondary;}
  bool OwnsPinnedRegularChildFooter(int context){return context==3 && registered;}
  bool IsWindowEnabled(int){return enabled;}
  bool IsWindowVisible(int){return true;}
  bool IsIconic(int){return false;}
  void Resize(){shown=enabled?page:0;}
  void Enable(bool wparam,int hwnd=2){
    enabled=wparam;
    auto* self=this;
    switch(WM_ENABLE){ ENABLE_CASE }
  }
};
int main() {
  for(int i=0;i<7;++i) {
    Owner w;
    w.Enable(false);
    w.page=2;
    w.Resize();
    assert(!w.shown);
    if(i==1)w.secondary=false;
    if(i==2)w.registered=false;
    if(i==3)w.full_regular_window_=false;
    if(i==4)w.regular_close_queued_=true;
    if(i==5)w.primary_lifetime_=false;
    w.Enable(true,i==6?9:2);
    assert(w.shown==(i<2?2:0));
  }
}
"""
        PEER.LinksSettingsTests.compile_run(self, fixture.replace("ENABLE_CASE", enable))

    def test_hold_title_updates_until_close_even_during_save(self):
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        fixture = r"""
#include <cassert>
#include <memory>
using UINT = unsigned;
struct Capture {
  bool invalid = false;
  void Invalidate() { invalid = true; }
};
struct Host {
  LAYOUT
  CaptureLayout capture_layout_{};
  std::shared_ptr<Capture> developer_capture_;
  HOLD
};
int main() {
  Host host;
  Host::CaptureLayout initial{1000,700,300,0,38,0,0,192};
  assert(!host.HoldCaptureLayout(initial,true,true));
  auto token = host.developer_capture_ = std::make_shared<Capture>();
  // Presentation depends on capture ownership even with the preview parked.
  assert(host.HoldCaptureLayout(initial,true,true));
  assert(host.HoldCaptureLayout(initial,true,true));
  assert(!token->invalid);
  for (int change=0;change<5;++change) {
    auto next=initial;
    if(change==0)next.dpi=144;
    if(change==1)next.right_clip=25;
    if(change==2)next.height=695;
    assert(host.HoldCaptureLayout(next,change!=3,change!=4));
    assert(token->invalid);
    token->invalid=false;
  }
  host.developer_capture_.reset();
  assert(!host.HoldCaptureLayout(initial,true,true));
}
"""
        fixture = fixture.replace("LAYOUT", PEER.method(view, "struct CaptureLayout") + ";")
        fixture = fixture.replace("HOLD", PEER.method(view, "bool HoldCaptureLayout("))
        PEER.LinksSettingsTests.compile_run(self, fixture)

    def test_hover_reversal_and_reduced_motion(self):
        fixture = r"""
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <functional>
#include <memory>
using ShortcutRouteKey = int;
TYPES
bool motion = true;
bool SidebarAnimationsEnabled() { return motion; }
constexpr int auto_revoke = 0;
struct Render {
  std::function<void(int, int)> tick;
  void revoke() { tick = nullptr; }
};
struct CompositionTarget {
  static Render Rendering(int, std::function<void(int,int)> tick) { return {tick}; }
};
struct Clock {
  static inline int ms = 0;
  static auto now() { return std::chrono::milliseconds(ms); }
};
struct Surface : std::enable_shared_from_this<Surface> {
  CaptureRect target_{}, displayed_{};
  Render hover_motion_;
  bool valid_(double, double, double w, double h) { return w > 0 && h > 0; }
  void Paint(CaptureRect rect) { displayed_ = rect; }
  METHODS
};
int main() {
  auto s = std::make_shared<Surface>();
  CaptureRect a{.1, .1, .2, .3}, b{.6, .5, .3, .2};
  s->Highlight(a);
  assert(!s->hover_motion_.tick && s->displayed_.x == a.x);
  s->Highlight(b);
  assert(s->hover_motion_.tick && s->displayed_.x == a.x);
  Clock::ms = 70;
  s->hover_motion_.tick(0,0);
  const auto mid = s->displayed_;
  assert(mid.x > .5 && mid.x < b.x && mid.height < a.height);
  s->Highlight(a);
  assert(s->displayed_.x == mid.x);
  Clock::ms = 209;
  s->hover_motion_.tick(0,0);
  assert(s->hover_motion_.tick);
  Clock::ms = 210;
  auto finish = s->hover_motion_.tick;
  finish(0,0);
  assert(!s->hover_motion_.tick && s->displayed_.x == a.x);
  s->Highlight(b);
  motion = false;
  auto settle = s->hover_motion_.tick;
  settle(0,0);
  assert(!s->hover_motion_.tick && s->displayed_.x == b.x);
  s->Highlight(a);
  assert(!s->hover_motion_.tick && s->displayed_.x == a.x);
  s->Highlight({});
  assert(!s->displayed_.width);
}
"""
        fixture = fixture.replace("TYPES", TYPES).replace(
            "METHODS", methods("static CaptureRect Interpolate(", "void Highlight(")
        )
        PEER.LinksSettingsTests.compile_run(self, fixture)

    def test_style_export_save_retry_and_retirement(self):
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using ShortcutRouteKey = int;
TYPES
const wchar_t* box_value(const wchar_t* value) { return value; }
struct Control {
  std::wstring label;
  void Content(const wchar_t* value) { label=value; }
  bool enabled = true;
  void IsEnabled(bool value) { enabled = value; }
};
struct Root { double Width = 1000, Height = 800; Root Size() { return {}; } Root XamlRoot() { return {}; } };
namespace Imaging {
struct WriteableBitmap {
  WriteableBitmap(int w, int h) { assert(w == 1 && h == 1); }
  WriteableBitmap PixelBuffer() { return *this; }
  unsigned Length() { return 4; }
  uint8_t bytes[4];
  auto data() { return bytes; }
  void Invalidate() {}
};
}
struct Image { void Source(Imaging::WriteableBitmap) {} };
std::vector<CaptureAction> sent;
double last_hue = 0;
void send(int owner, uint64_t serial, CaptureAction action, CaptureRect value) {
  assert(owner == 1 && serial == 9);
  sent.push_back(action);
  if (action == CaptureAction::kHue) last_hue = value.x;
}
struct Surface {
  int key_ = 1;
  uint64_t serial_ = 9;
  decltype(&send) send_ = send;
  bool popup_ = false, retiring_ = false, busy_ = false, saving_ = false, region_ = false;
  bool preview_shell_ = false, surface_ = false, hovering_ = false, pointer_ = false;
  bool probing_ = false, full_page_ = false;
  std::optional<CaptureRect> next_hover_;
  std::optional<double> next_hue_;
  Control exports_, wallpaper_, hue_;
  Root host_;
  CaptureRect target_{}, viewport_{}, anchor_{};
  Image preview_;
  std::wstring message;
  void Name(Control& c, const wchar_t* label) { assert(c.label==label); }
  void Status(const wchar_t* text, bool = true) { message = text; }
  void Dismiss() { Cancel(); }
  void Detach() { popup_ = false; }
  void Preview(Imaging::WriteableBitmap, bool) { preview_shell_ = true; }
  bool PlacePreview() { return true; }
  bool OpenPreview() { return popup_ = true; }
  bool ReceivePicker(const CaptureDisplay&) { return false; }
  bool Select(Imaging::WriteableBitmap) { return false; }
  bool LoadSelectionRules() { return false; }
  void Highlight(CaptureRect) {}
  void Paint(CaptureRect) {}
  METHODS
};
int main() {
  using enum CaptureAction;
  Surface s;
  s.popup_=s.surface_=s.hovering_=true;
  s.Request(kHover, {.1,0,0,0});
  s.Request(kHover, {.2,0,0,0});
  s.Request(kHover, {.3,0,0,0});
  assert(sent.size()==1 && s.next_hover_->x == .3);
  CaptureDisplay match{CaptureEvent::kHighlight, 9, {}, nullptr, 0, 0, false, L"", send, {}, true};
  assert(s.Receive(match) && sent.size()==2 && !s.next_hover_);
  s.Request(kHover, {.4,0,0,0});
  s.Request(kElement);
  assert(sent.back()==kElement && !s.next_hover_ && s.busy_);
  assert(s.Receive(match) && sent.size()==3 && s.busy_);
  sent.clear();
  s.popup_=s.surface_=s.hovering_=false;
  uint8_t pixels[4]{};
  CaptureDisplay preview{CaptureEvent::kPreview, 9, {}, pixels, 1, 1, false, L"", send, {528,80,28,28}, true};
  CaptureDisplay error{CaptureEvent::kError, 9, {}, nullptr, 0, 0, false, L"", send, {}, true};
  assert(!s.Matches(2,9) && !s.Matches(1,8) && s.Matches(1,9));
  assert(s.Receive(preview) && s.popup_ && s.anchor_.x == 528);
  s.Request(kHue, {60,0,0,0});
  s.Request(kHue, {80,0,0,0});
  s.Request(kHue, {100,0,0,0});
  s.Request(kCopy);
  assert(!s.exports_.enabled && sent.size() == 1 && last_hue == 60);
  assert(s.Receive(preview) && last_hue == 100 && !s.exports_.enabled);
  assert(s.Receive(preview) && s.exports_.enabled);
  s.Request(kWallpaper);
  assert(!s.hue_.enabled && !s.wallpaper_.enabled);
  preview.uses_wallpaper = true;
  assert(s.Receive(preview) && s.wallpaper_.label == L"Use Gradient");
  s.Request(kWallpaper);
  preview.uses_wallpaper = false;
  assert(s.Receive(preview) && s.wallpaper_.label == L"Wallpaper");
  s.Request(kWallpaper);
  preview.message = L"Wallpaper unavailable";
  assert(s.Receive(preview) && s.hue_.enabled && s.exports_.enabled && s.message == preview.message);
  s.Request(kSave);
  assert(!s.popup_ && s.saving_);
  s.Request(kLibrary);
  assert(sent.back() == kSave);
  assert(s.Receive(error) && s.popup_ && !s.saving_ && s.exports_.enabled);
  s.Request(kCopy);
  error.message = L"Clipboard unavailable";
  assert(s.Receive(error) && s.popup_ && s.message == error.message);
  error.event = CaptureEvent::kDismiss;
  assert(s.Receive(error));
  s.Request(kCancel);
  s.Request(kRetake);
  assert(!s.Receive(preview));
  assert((sent == std::vector<CaptureAction>{kHue, kHue, kWallpaper, kWallpaper, kWallpaper, kSave, kCopy, kCancel}));
  sent.clear();
  Surface document;
  document.full_page_ = true;
  assert(!document.Receive(preview));
  preview.event = CaptureEvent::kFullPagePreview;
  assert(document.Receive(preview) && document.popup_ && document.anchor_.x == 528);
  document.Request(kHue, {90,0,0,0});
  document.Request(kWallpaper);
  assert(sent.empty());
  document.Request(kSave);
  assert(document.saving_ && !document.popup_);
  error.event = CaptureEvent::kError;
  assert(document.Receive(error) && document.popup_ && !document.saving_);
  document.Request(kRetake);
  assert((sent == std::vector<CaptureAction>{kSave, kRetake}));
}
"""
        actual = methods("bool Matches(", "void Cancel(", "bool Receive(", "bool FinishUpdate()", "void Request(")
        PEER.LinksSettingsTests.compile_run(self, fixture.replace("TYPES", TYPES).replace("METHODS", actual))


if __name__ == "__main__":
    unittest.main()
