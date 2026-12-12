"""Actual resize-popup admission and adjustment bodies with explicit host peers."""

import importlib.util
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("resize_popup_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitResizePopupTests(unittest.TestCase):
    def test_actual_focused_popup_identity_and_range_adjustment_admission(self):
        controls = (ROOT / "platforms/windows/WinUI/SplitResizeControls.h").read_text()
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        packet = json.loads(
            (ROOT / ".local/windows-split-resize/focused-resize-popup-source-operations.json").read_bytes()
        )
        owned = PEER.method(controls, "bool OwnsPopup(")
        focused = PEER.method(controls, "bool OwnsFocusedPopup(")
        adjust = PEER.method(controls, "void Adjust(")
        active = PEER.method(controls, "bool Active(")
        canonical = PEER.method(view, "bool CanUsePinnedSplitResize(")
        qualified = packet["AvenView_qualified_BE6"]["operations"][0]["after"]
        original = packet["AvenView_qualified_BE6"]["operations"][0]["before"]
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
struct Handle{Slider input;Popup popup;struct{int kind=0;}display;};
struct Controls{
 HWND owner_=1;Root root_;std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
 std::vector<std::shared_ptr<Handle>>handles_;std::optional<int>gesture_;
 std::function<bool()>available_;uint64_t generation_=1;unsigned syncs=0;
 struct{void*context=nullptr;std::function<bool(void*,HWND,uint64_t,int,SplitResizeAdjustment,double)>adjust;}callbacks_;
 void Sync(const std::shared_ptr<Handle>&){++syncs;}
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
struct Qualified:View{using View::View;
"""
            + qualified
            + r"""
};
struct Original:View{using View::View;
"""
            + original
            + r"""
};
void Reset(){
 windows.clear();windows[1]={1,0};windows[11]={11,1};windows[12]={11,0};
 windows[21]={21,1};foreground=11;native_focus=12;capture=0;foreground_reads=0;focus_query_error=false;
}
int main(){
 Reset();Controls c;auto h=std::make_shared<Handle>();h->input.s=std::make_shared<ElementState>();
 c.handles_={h};focused_element=h->input;View v(c);Qualified q(c);Original old(c);
 assert(c.OwnsFocusedPopup(11)&&v.CanUsePinnedSplitResize()&&q.CanUsePinnedSplitResize());
 assert(!old.CanUsePinnedSplitResize());
 foreground_reads=0;assert(v.CanUsePinnedSplitResize()&&foreground_reads==1);
 v.owner_ok=false;foreground_reads=0;assert(!v.CanUsePinnedSplitResize()&&foreground_reads==0);v.owner_ok=true;
 foreground=1;assert(v.CanUsePinnedSplitResize()&&old.CanUsePinnedSplitResize());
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
  assert(!c.OwnsFocusedPopup(11)&&!v.CanUsePinnedSplitResize());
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
 c.available_=[&]{return q.CanUsePinnedSplitResize();};
 c.Adjust(h,SplitResizeAdjustment::kSetValue,.5);assert(commits==1&&saved==.5&&c.syncs==1);
 c.available_=[&]{return old.CanUsePinnedSplitResize();};
 c.Adjust(h,SplitResizeAdjustment::kSetValue,.6);assert(commits==1&&saved==.5);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
