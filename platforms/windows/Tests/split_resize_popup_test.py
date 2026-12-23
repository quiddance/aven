"""Actual resize-popup admission and adjustment bodies with explicit host peers."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("resize_popup_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitResizePopupTests(unittest.TestCase):
    def test_old_range_events_cannot_retarget_a_replacement_slider(self):
        controls = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        methods = "\n".join(
            PEER.method(controls, signature)
            for signature in ("bool Update(", "std::shared_ptr<Handle> KeyboardHandle(", "void Adjust(", "void Close()")
        )
        start = controls.index("    h->input.ValueChanged(")
        handler = controls[start : controls.index("    return h;", start)]
        source = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cwchar>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string_view>
#include <utility>
#include <vector>
using HWND=int;using UINT=unsigned;using XamlRoot=int;
struct RECT{int left,top,right,bottom;};
constexpr int GA_ROOT=2;
HWND focus=7,foreground=1,capture=0;
HWND GetFocus(){return focus;}HWND GetForegroundWindow(){return foreground;}HWND GetCapture(){return capture;}
HWND GetAncestor(HWND h,int){return h==7?1:2;}
int GetClassNameW(HWND h,wchar_t*out,int size){
 if(h!=7)return 0;std::wcsncpy(out,L"InputSiteWindowClass",size);return 20;
}
bool GetClientRect(HWND,RECT*r){*r={0,0,700,500};return true;}
UINT GetDpiForWindow(HWND){return 96;}
enum class SplitResizeKind{kPrimary,kTop,kRight};
enum class SplitResizeAdjustment{kSetValue};
struct SplitResizeDisplay{SplitResizeKind kind;RECT frame;bool horizontal;double value,minimum,maximum;};
enum class FocusState{Unfocused,Keyboard};
struct ValueEvent{double value;double NewValue()const{return value;}};
struct State{std::function<void(double)>changed;bool enabled=true;FocusState focus=FocusState::Unfocused;};
struct Slider{
 std::shared_ptr<State>state=std::make_shared<State>();
 bool operator==(const Slider&)const=default;
 ::FocusState FocusState()const{return state->focus;}
 void Focus(::FocusState);
 bool IsEnabled()const{return state->enabled;}
 template<class F>void ValueChanged(F handler){
  state->changed=[handler](double value){handler(0,ValueEvent{value});};
 }
 void Value(double value){state->changed(value);}
};
Slider focused;unsigned transfers=0;
void Slider::Focus(::FocusState f){++transfers;focused.state->focus=::FocusState::Unfocused;state->focus=f;focused=*this;}
namespace Input{struct FocusManager{static Slider GetFocusedElement(XamlRoot){return focused;}};}
struct Popup{
 bool open=false;std::function<void()>on_close;
 void XamlRoot(int root){assert(root);}
 bool IsOpen()const{return open;}
 void IsOpen(bool show){open=show;if(!show&&on_close)std::exchange(on_close,{})(); }
};
struct Handle{
 Slider input;Popup popup;SplitResizeDisplay display;uint64_t generation=0;bool setting=false;
};
struct Controls{
 struct Gesture{bool committing;std::shared_ptr<Handle>handle;};
 std::optional<Gesture>gesture_;std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
 HWND owner_=1;XamlRoot root_=1;UINT dpi_=96;uint64_t generation_=0,publication_=0;
 std::vector<std::shared_ptr<Handle>>handles_;
 std::function<bool()>available_=[] {return true;};
 struct Callbacks{
  void*context=nullptr;
  std::function<bool(void*,HWND,uint64_t,SplitResizeKind,SplitResizeAdjustment,double)>adjust;
 }callbacks_;
 bool OwnsFocusedPopup(HWND)const{return false;}
 void Cancel(){gesture_.reset();}
 void Refresh(){for(const auto&h:handles_)h->popup.IsOpen(available_());}
 void Sync(const std::shared_ptr<Handle>&h){
  h->setting=true;h->input.Value(h->display.value*100);h->setting=false;
 }
 std::shared_ptr<Handle>Make(const SplitResizeDisplay&display){
  auto h=std::make_shared<Handle>();h->display=display;h->generation=generation_;
  const auto life=std::weak_ptr<int>(lifetime_);const auto weak=std::weak_ptr<Handle>(h);
  HANDLER
  return h;
 }
 ACTUAL
};
int main(){
 Controls c;unsigned commits=0;uint64_t last=0;
 c.callbacks_.adjust=[&](void*,HWND owner,uint64_t generation,SplitResizeKind,SplitResizeAdjustment,double value){
  assert(owner==1&&value==.61);++commits;last=generation;return true;
 };
 SplitResizeDisplay display{SplitResizeKind::kPrimary,{301,0,307,500},true,.5,.25,.75};
 auto publish=[&](uint64_t generation){
  assert(c.Update(1,generation,std::span(&display,1)));assert(c.handles_.size()==1);return c.handles_.front();
 };
 auto a=publish(1);auto old=a->input;old.Focus(FocusState::Keyboard);
 old.Value(61);assert(commits==1&&last==1);
 display.value=.61;display.frame={350,0,356,500};
 assert(publish(1)==a&&commits==1&&transfers==1);
 // Simulate a stale automation client still holding the old control even
 // during reentrant popup close. The new group has identical geometry.
 a->popup.on_close=[&]{old.Value(61);};
 auto b=publish(2);assert(b!=a&&!a->popup.open&&b->popup.open&&commits==1);
 assert(focused==b->input&&transfers==2);
 old.Value(61);assert(commits==1);
 b->input.Value(61);assert(commits==2&&last==2);
 // The inactive sibling reloaded. No transfer when another control owns focus.
 focused=Slider{};auto reloaded=publish(3);
 b->input.Value(61);old.Value(61);assert(commits==2&&transfers==2&&reloaded!=b);
 reloaded->input.Value(61);assert(commits==3&&last==3);
 // No keyboard handoff across orientation changes, foreign foreground or capture.
 reloaded->input.Focus(FocusState::Keyboard);foreground=2;
 auto d=publish(4);assert(transfers==3);foreground=1;
 d->input.Focus(FocusState::Keyboard);capture=8;
 auto e=publish(5);assert(transfers==4);capture=0;
 e->input.Focus(FocusState::Keyboard);display.horizontal=false;display.frame={0,200,700,206};
 auto f=publish(6);assert(transfers==5);
 c.Close();f->input.Value(61);assert(commits==3&&c.handles_.empty());
}
""".replace("HANDLER", handler).replace("ACTUAL", methods)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_grip_tracks_hover_focus_and_capture_with_reduced_motion(self):
        controls = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        style = (ROOT / "platforms/windows/WinUI/SidebarStyle.h").read_text()
        source = r"""
#include <cassert>
#include <chrono>
#include <memory>
#include <optional>
enum class FocusState { Unfocused, Keyboard };
bool animate = true;
bool SidebarAnimationsEnabled() { return animate; }
struct ScalarTransition {
 int duration = 0;
 ScalarTransition()=default;
 ScalarTransition(std::nullptr_t) {}
 void Duration(std::chrono::milliseconds value) {duration=value.count();}
};
struct UIElement {
 bool loaded=false;
 ::FocusState focus=::FocusState::Unfocused;
 mutable int duration=0, changes=0;
 mutable double opacity=0;
 void Foreground(int color) {assert(color==1);}
 bool IsLoaded()const{return loaded;}
 ::FocusState FocusState()const{return focus;}
 double Opacity()const{return opacity;}
 void Opacity(double value)const{opacity=value;++changes;}
 void OpacityTransition(ScalarTransition transition)const{duration=transition.duration;}
};
OPACITY
struct Handle{UIElement input;bool hovered=false;};
struct Controls{
 struct Gesture{std::shared_ptr<Handle>handle;};
 std::optional<Gesture> gesture_;
 struct{int primary(){return 1;}}style_;
 PAINT
};
int main(){
 Controls c;auto h=std::make_shared<Handle>();
 auto& input=h->input;
 c.Paint(h);assert(input.opacity==.5&&input.duration==0);
 input.loaded=true;h->hovered=true;c.Paint(h);assert(input.opacity==.8&&input.duration==120);
 h->hovered=false;input.focus=FocusState::Keyboard;c.Paint(h);assert(input.changes==2);
 input.focus=FocusState::Unfocused;c.gesture_.emplace(h);c.Paint(h);assert(input.opacity==.8);
 c.gesture_.reset();c.Paint(h);assert(input.opacity==.5&&input.duration==120);
 animate=false;input.focus=FocusState::Keyboard;c.Paint(h);assert(input.opacity==.8&&input.duration==0);
 input.focus=FocusState::Unfocused;c.Paint(h);assert(input.opacity==.5&&input.duration==0);
}
""".replace("PAINT", PEER.method(controls, "void Paint(")).replace(
            "OPACITY", PEER.method(style, "inline void SidebarOpacity(")
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_focused_popup_identity_and_range_adjustment_admission(self):
        controls = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        private = (ROOT / "platforms/windows/WinUI/PrivateSplitSurface.h").read_text()
        private_foreground = PEER.method(private, "bool ResizeForeground(")
        private_capture = PEER.method(private, "bool CaptureResize(")
        owned = PEER.method(controls, "bool OwnsPopup(")
        focused = PEER.method(controls, "bool OwnsFocusedPopup(")
        adjust = PEER.method(controls, "void Adjust(")
        active = PEER.method(controls, "bool Active(")
        canonical = PEER.method(view, "bool CanUsePinnedSplitResize(")
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <cwchar>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
using HWND=int;using DWORD=unsigned;constexpr int GA_ROOT=2,GW_OWNER=4;
struct Native{int root=0,owner=0,thread=7,process=9;bool visible=true,enabled=true,iconic=false;
 std::wstring name=L"Microsoft.UI.Content.PopupWindowSiteBridge";};
std::map<HWND,Native>windows;HWND foreground=11,native_focus=12,capture=0;unsigned foreground_reads=0;
HWND GetForegroundWindow(){++foreground_reads;return foreground;}HWND GetFocus(){return native_focus;}
HWND GetCapture(){return capture;}HWND GetAncestor(HWND w,int flag){assert(flag==GA_ROOT);return windows[w].root;}
HWND GetWindow(HWND w,int flag){assert(flag==GW_OWNER);return windows[w].owner;}
bool IsWindowVisible(HWND w){return windows[w].visible;}bool IsWindowEnabled(HWND w){return windows[w].enabled;}
bool IsIconic(HWND w){return windows[w].iconic;}
unsigned GetCurrentThreadId(){return 7;}DWORD GetCurrentProcessId(){return 9;}
unsigned GetWindowThreadProcessId(HWND w,DWORD*p){*p=windows[w].process;return windows[w].thread;}
int GetClassNameW(HWND w,wchar_t*name,int n){auto s=windows[w].name;if(s.empty())return 0;
 std::wcsncpy(name,s.c_str(),n);name[n-1]=0;return s.size();}
namespace winrt{struct hresult_error{};}
enum class FocusState{Unfocused,Programmatic};
struct Root{unsigned id=1;explicit operator bool()const{return id;}bool operator==(const Root&)const=default;};
struct ElementState{unsigned id=1,root=1;bool loaded=true,enabled=true,hit=true,error=false;
 FocusState focus=FocusState::Programmatic;};
struct Slider{
 std::shared_ptr<ElementState>s;explicit operator bool()const{return bool(s);}
 bool operator==(const Slider&o)const{return s==o.s;}void Check()const{if(s->error)throw winrt::hresult_error{};}
 bool IsLoaded()const{Check();return s->loaded;}bool IsEnabled()const{Check();return s->enabled;}
 bool IsHitTestVisible()const{Check();return s->hit;}Root XamlRoot()const{Check();return {s->root};}
 ::FocusState FocusState()const{Check();return s->focus;}
};
using UIElement=Slider;
Slider focused_element;bool focus_query_error=false;
namespace Input{struct FocusManager{
 struct Value{template<class T>T try_as()const{return T{focused_element};}};
 static Value GetFocusedElement(Root){if(focus_query_error)throw winrt::hresult_error{};return {};}
};}
struct Popup{bool open=true;bool IsOpen()const{return open;}};
enum class SplitResizeAdjustment{kSetValue};
struct Handle{Slider input;Popup popup;struct{int kind=0;}display;uint64_t generation=1;};
struct Controls{
 unsigned dpi_=192;unsigned GetDpiForWindow(HWND)const{return 192;}
 HWND owner_=1;Root root_;std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
 std::vector<std::shared_ptr<Handle>>handles_;std::optional<int>gesture_;
 std::function<bool()>available_;uint64_t generation_=1;unsigned syncs=0;
 struct{void*context=nullptr;std::function<bool(void*,HWND,uint64_t,int,SplitResizeAdjustment,double)>adjust;}callbacks_;
 void Sync(const std::shared_ptr<Handle>&){++syncs;}
 bool Captured(uint64_t serial,HWND held,bool released)const{return serial==7&&!held&&released;}
"""
            + owned
            + focused
            + active
            + adjust
            + r"""
};
struct View{
 Controls&split_resize_;HWND native_=1;bool application_quit_key_=false,owner_ok=true,drop=true,browsing=true;
 std::function<bool()>resize_owner_=[this]{return owner_ok;};
 struct{bool drag=false;bool DragActive()const{return drag;}}spaces_;
 struct{bool gesture=false,menu=false;bool GestureActive()const{return gesture;}bool MenuOpen()const{return menu;}}split_board_;
 explicit View(Controls&c):split_resize_(c){}
 bool SplitDropSurfaceAvailable()const{return drop;}
 bool BrowsingSurfaceAvailable(bool tooltips,bool quick)const{assert(tooltips&&!quick);return browsing;}
"""
            + canonical
            + r"""
};
struct PrivateView {
 Controls&resize_;HWND owner_=1;
"""
            + private_foreground
            + private_capture
            + r"""
};
void Reset(){
 windows.clear();windows[1]={1,0};windows[11]={11,1};windows[12]={11,0};
 windows[21]={21,1};foreground=11;native_focus=12;capture=0;foreground_reads=0;focus_query_error=false;
}
int main(){
 Reset();Controls c;auto h=std::make_shared<Handle>();h->input.s=std::make_shared<ElementState>();
 c.handles_={h};focused_element=h->input;View v(c);PrivateView q{c};
 assert(c.OwnsFocusedPopup(11)&&v.CanUsePinnedSplitResize()&&q.ResizeForeground());
 assert(q.CaptureResize(7,0,true)&&!q.CaptureResize(8,0,true));
 foreground=21;assert(!q.CaptureResize(7,0,true));foreground=11;
 focused_element={std::make_shared<ElementState>()};assert(!q.CaptureResize(7,0,true));focused_element=h->input;

 foreground_reads=0;assert(v.CanUsePinnedSplitResize()&&foreground_reads==1);
 v.owner_ok=false;foreground_reads=0;assert(!v.CanUsePinnedSplitResize()&&foreground_reads==0);v.owner_ok=true;
 foreground=1;assert(v.CanUsePinnedSplitResize()&&q.ResizeForeground());
 foreground=11;assert(!c.OwnsFocusedPopup(1));
 for(unsigned invalid=0;invalid<21;++invalid){
  Reset();c.owner_=1;c.root_={1};h->popup.open=true;h->input.s->loaded=h->input.s->enabled=h->input.s->hit=true;
  h->input.s->error=false;h->input.s->root=1;h->input.s->focus=FocusState::Programmatic;focused_element=h->input;
  if(invalid==0)c.owner_=0;
  if(invalid==1)c.root_={0};
  if(invalid==2)windows[1].root=2;
  if(invalid==3)windows[11].root=21;
  if(invalid==4)windows[11].owner=21;
  if(invalid==5)windows[11].visible=false;
  if(invalid==6)windows[11].enabled=false;
  if(invalid==7)windows[11].thread=8;
  if(invalid==8)windows[11].process=10;
  if(invalid==9)windows[11].name=L"OtherOwnedPopup";
  if(invalid==10)native_focus=0;
  if(invalid==11)windows[12].root=21;
  if(invalid==12)h->popup.open=false;
  if(invalid==13)focused_element={std::make_shared<ElementState>()};
  if(invalid==14)h->input.s->loaded=false;
  if(invalid==15)h->input.s->enabled=false;
  if(invalid==16)h->input.s->hit=false;
  if(invalid==17)h->input.s->root=2;
  if(invalid==18)h->input.s->focus=FocusState::Unfocused;
  if(invalid==19)focus_query_error=true;
  if(invalid==20)h->input.s->error=true;
  assert(!c.OwnsFocusedPopup(11)&&!v.CanUsePinnedSplitResize()&&!q.ResizeForeground());
 }
 Reset();c.owner_=1;c.root_={1};h->popup.open=true;h->input.s=std::make_shared<ElementState>();focused_element=h->input;
 for(unsigned block=0;block<7;++block){
  v.application_quit_key_=v.spaces_.drag=v.split_board_.gesture=v.split_board_.menu=false;v.drop=v.browsing=true;capture=0;
  if(block==0)v.application_quit_key_=true;
  if(block==1)v.drop=false;
  if(block==2)v.browsing=false;
  if(block==3)v.spaces_.drag=true;
  if(block==4)v.split_board_.gesture=true;
  if(block==5)v.split_board_.menu=true;
  if(block==6)capture=21;
  assert(!v.CanUsePinnedSplitResize());
 }
 capture=0;v.application_quit_key_=v.spaces_.drag=v.split_board_.gesture=v.split_board_.menu=false;
 v.drop=v.browsing=true;unsigned commits=0;double saved=0;
 c.callbacks_.adjust=[&](void*,HWND owner,uint64_t generation,int,SplitResizeAdjustment,double value){
  assert(owner==1&&generation==1);++commits;saved=value;return true;};
 c.available_=[&]{return q.ResizeForeground();};
 c.Adjust(h,SplitResizeAdjustment::kSetValue,.5);assert(commits==1&&saved==.5&&c.syncs==1);
 foreground=21;
 c.Adjust(h,SplitResizeAdjustment::kSetValue,.6);assert(commits==1);
 foreground=11;c.dpi_=168;
 c.Adjust(h,SplitResizeAdjustment::kSetValue,.6);assert(commits==1);
 c.dpi_=192;auto stale=std::make_shared<Handle>();stale->input.s=std::make_shared<ElementState>();
 c.Adjust(stale,SplitResizeAdjustment::kSetValue,.6);assert(commits==1);
 c.available_=[&]{return v.CanUsePinnedSplitResize();};
 c.Adjust(h,SplitResizeAdjustment::kSetValue,.6);assert(commits==2&&saved==.6);
 h->popup.open=false;
 c.Adjust(h,SplitResizeAdjustment::kSetValue,.5);assert(commits==2&&saved==.6);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
