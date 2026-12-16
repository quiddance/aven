"""Snapshot byte/capture boundaries through the actual owning UI method.

Disposable bitmap peers cover copying, not Windows image decoding or input.
"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("tab_window_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class TabWindowDragTests(unittest.TestCase):
    def test_actual_menu_lease_dispatch_cancel_stale_and_rebind(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        bridge = (ROOT / "platforms/windows/chromium/tab_window_drag_bridge.h").read_text()
        actual = "\n".join(
            PEER.method(sidebar, name)
            for name in (
                "const Row* CurrentPinnedPlacementRow(",
                "uint64_t CurrentTabWindowMenuTicket(",
                "void AddPinnedWindowItem(",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND=void*;struct POINT{int x,y;};struct TabWindowDragDecision{};
"""
            + PEER.method(bridge, "struct TabWindowDragCallbacks {")
            + r""";
static_assert(sizeof(TabWindowDragCallbacks)==7*sizeof(void*));
enum class Visibility{Visible,Collapsed};
struct ItemState{std::wstring text;bool enabled=true;std::function<void()>click;};
struct MenuFlyoutItem{
 using State=ItemState;std::shared_ptr<State>p=std::make_shared<State>();
 MenuFlyoutItem()=default;explicit MenuFlyoutItem(std::shared_ptr<State>s):p(std::move(s)){}
 explicit operator bool()const{return bool(p);}void Text(const wchar_t*s){p->text=s;}void IsEnabled(bool v)const{p->enabled=v;}
 template<class F>void Click(F f){p->click=[f]{f(0,0);};}
};
struct MenuState{std::vector<MenuFlyoutItem>items;std::function<void()>opening,closed;};
struct MenuFlyout{
 using State=MenuState;std::shared_ptr<State>p=std::make_shared<State>();
 MenuFlyout()=default;explicit MenuFlyout(std::shared_ptr<State>s):p(std::move(s)){}
 explicit operator bool()const{return bool(p);}bool operator==(const MenuFlyout&)const=default;
 struct ItemsView{std::shared_ptr<State>p;void Append(MenuFlyoutItem i){p->items.push_back(std::move(i));}};
 ItemsView Items()const{return {p};}
 template<class F>void Opening(F f)const{p->opening=[f]{f(0,0);};}
 template<class F>void Closed(F f)const{p->closed=[f]{f(0,0);};}
};
struct ButtonState{bool enabled=true;MenuFlyout menu;};
struct Button{
 using State=ButtonState;std::shared_ptr<State>p=std::make_shared<State>();
 Button()=default;explicit Button(std::shared_ptr<State>s):p(std::move(s)){}
 explicit operator bool()const{return bool(p);}bool operator==(const Button&)const=default;
 bool IsEnabled()const{return p->enabled;}::Visibility Visibility()const{return ::Visibility::Visible;}
 MenuFlyout ContextFlyout()const{return p->menu;}
};
template<class T>struct Weak{std::weak_ptr<typename T::State>p;T get()const{return T{p.lock()};}};
template<class T>Weak<T>make_weak(const T&t){return {t.p};}
struct Queue{bool accepts=true;std::vector<std::function<void()>>pending;
 bool TryEnqueue(std::function<void()>f){if(!accepts)return false;pending.push_back(std::move(f));return true;}
 void Drain(){for(auto&f:std::exchange(pending,{}))f();}
}queue;
struct Viewport{Queue&DispatcherQueue(){return queue;}};
enum class SidebarRowKind{kRegular,kPin,kEssential};
struct Sidebar{
 struct Row{SidebarRowKind kind=SidebarRowKind::kRegular;std::string id="tab";uint64_t ticket=11;bool pinned=false;std::string split_id;};
 struct Control{Button button;};
 bool private_mode_=false,inline_rename_=false;std::optional<int>drag_;
 std::vector<Row>last_{{}};std::vector<Control>controls_{{}};
 std::shared_ptr<int>lifetime_=std::make_shared<int>(0);Viewport viewport_;
 TabWindowDragCallbacks window_drag_callbacks_{};HWND window_drag_owner_=nullptr;std::function<void()>cancel_window_menu_;
 bool pinned()const{return true;}static bool IsPinnedPinRow(const Row&r){return r.kind==SidebarRowKind::kRegular||r.kind==SidebarRowKind::kPin;}
"""
            + actual
            + r"""
};
struct Native{uint64_t next=90,active=0;bool available=true,refuse=false,accepted=false;unsigned queries=0,actions=0;std::vector<uint64_t>canceled;};
int main(){
 Sidebar s;Native n;auto&c=s.window_drag_callbacks_;c.context=&n;
 c.query_detach=[](void*p,HWND,const char*id,uint64_t row){auto&n=*static_cast<Native*>(p);assert(std::string(id)=="tab"&&row);++n.queries;n.accepted=false;return n.active=n.available?++n.next:0;};
 c.detach=[](void*p,HWND,const char*id,uint64_t row,uint64_t t){auto&n=*static_cast<Native*>(p);assert(std::string(id)=="tab"&&row==11&&t==n.active);++n.actions;return n.accepted=!n.refuse;};
 c.cancel_detach=[](void*p,HWND,uint64_t t){auto&n=*static_cast<Native*>(p);n.canceled.push_back(t);if(n.active==t&&!n.accepted)n.active=0;};
 const auto button=s.controls_[0].button;const auto menu=button.ContextFlyout();MenuFlyoutItem keep;keep.Text(L"Duplicate");menu.Items().Append(keep);s.AddPinnedWindowItem(menu,"tab",button);MenuFlyoutItem close;close.Text(L"Close Tab");menu.Items().Append(close);
 auto item=menu.p->items[1];auto open=[&]{menu.p->opening();};auto dismiss=[&]{menu.p->closed();};auto invoke=[&]{item.p->click();dismiss();};
 assert(menu.p->items.size()==3&&menu.p->items[0].p==keep.p&&menu.p->items[2].p==close.p&&item.p->text==L"Show in New Window");
 open();assert(item.p->enabled&&n.active);invoke();assert(n.actions==0);queue.Drain();assert(n.actions==1&&n.accepted);auto cancels=n.canceled.size();s.cancel_window_menu_();assert(n.canceled.size()==cancels);
 open();auto old=n.active;dismiss();assert(!n.active&&n.canceled.back()==old);
 open();old=n.active;invoke();s.last_[0].ticket=12;queue.Drain();assert(n.actions==1&&!n.active&&n.canceled.back()==old);s.last_[0].ticket=11;
 open();old=n.active;invoke();s.controls_[0].button=Button{};queue.Drain();assert(n.actions==1&&n.canceled.back()==old);s.controls_[0].button=button;
 open();old=n.active;invoke();s.window_drag_callbacks_.context=nullptr;queue.Drain();assert(n.actions==1&&n.canceled.back()==old);s.window_drag_callbacks_.context=&n;
 n.available=false;open();assert(!item.p->enabled&&!n.active);invoke();queue.Drain();assert(n.actions==1);n.available=true;
 n.refuse=true;open();old=n.active;invoke();queue.Drain();assert(n.actions==2&&!n.active&&n.canceled.back()==old);n.refuse=false;
 queue.accepts=false;open();old=n.active;invoke();assert(n.actions==2&&!n.active&&n.canceled.back()==old);queue.accepts=true;
 for(auto kind:{SidebarRowKind::kPin,SidebarRowKind::kEssential}){s.last_[0].kind=kind;assert(!s.CurrentTabWindowMenuTicket("tab",button));}s.last_[0].kind=SidebarRowKind::kRegular;
 s.last_[0].pinned=true;assert(!s.CurrentTabWindowMenuTicket("tab",button));s.last_[0].pinned=false;
 s.last_[0].split_id="split";assert(!s.CurrentTabWindowMenuTicket("tab",button));s.last_[0].split_id.clear();
 s.private_mode_=true;assert(!s.CurrentTabWindowMenuTicket("tab",button));s.private_mode_=false;
 s.drag_=1;assert(!s.CurrentTabWindowMenuTicket("tab",button));s.drag_.reset();
 open();old=n.active;invoke();s.lifetime_.reset();std::exchange(s.cancel_window_menu_,{})();queue.Drain();assert(n.actions==2&&!n.active&&n.canceled.back()==old);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_screen_conversion_refuses_nonfinite_and_long_overflow(self):
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        actual = PEER.method(view, "void BindTabWindowDrag(")
        source = (
            r"""
#include <cassert>
#include <cmath>
#include <cstdint>
#include <functional>
#include <limits>
#include <optional>
#include <utility>
using HWND=void*;using LONG=int32_t;using UINT=unsigned;
struct POINT{LONG x,y;};unsigned dpi=192,calls=0;bool valid=true;
bool IsWindow(HWND){return valid;}UINT GetDpiForWindow(HWND){return dpi;}
bool ClientToScreen(HWND,POINT*p){++calls;p->x+=100;p->y+=200;return true;}
namespace Windows::Foundation{struct Point{float X,Y;};}
struct Transform{Windows::Foundation::Point TransformPoint(Windows::Foundation::Point p)const{return p;}};
struct UIElement{bool exists=true;int root=1;explicit operator bool()const{return exists;}int XamlRoot()const{return root;}Transform TransformToVisual(const UIElement&)const{return {};}};
struct TabWindowDragCallbacks{};
struct AvenView{
 UIElement root_;
 struct Spaces{
  std::function<std::optional<POINT>(const UIElement&,Windows::Foundation::Point)>screen;
  void BindTabWindowDrag(HWND,TabWindowDragCallbacks,decltype(screen)f){screen=std::move(f);}
 }spaces_;
"""
            + actual
            + r"""
};
int main(){
 AvenView v;v.BindTabWindowDrag(nullptr,{});UIElement origin;
 auto read=[&](float x,float y){return v.spaces_.screen(origin,{x,y});};
 auto p=read(10.25f,-10.25f);assert(p&&p->x==121&&p->y==179&&calls==1);
 for(float n:{1e30f,-1e30f,std::numeric_limits<float>::infinity(),std::numeric_limits<float>::quiet_NaN()}){
  assert(!read(n,0)&&!read(0,n)&&calls==1);
 }
 assert(!read(float(std::numeric_limits<LONG>::max()),0)&&calls==1);
 dpi=0;assert(!read(0,0));dpi=192;
 origin.root=2;assert(!read(0,0));origin.root=1;
 valid=false;assert(!read(0,0));assert(calls==1);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_plain_target_ordinary_split_root_zero_and_pin_refusal(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        actual = "\n".join(PEER.method(sidebar, name) for name in ("static bool Ordinary(", "bool PickTabWindowDrop("))
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <string>
#include <vector>
namespace Windows::Foundation{struct Point{float X,Y;};struct Rect{float X,Y,Width,Height;};}
enum class SidebarRowKind{kRegular,kSplit,kPin,kEssential,kNewTab};
struct Sidebar{
 struct Row{SidebarRowKind kind;std::string id;uint64_t ticket;bool pinned=false;std::string profile_id="local",split_id="";};
 struct Control{size_t root;size_t drop_target=0;};
 struct Viewport{double ActualWidth()const{return 250;}double ActualHeight()const{return 100;}}viewport_;
 bool private_mode_=false,busy=false,rename=false,available=true;
 std::vector<Row>last_;std::vector<Control>controls_{{0},{1},{2}};size_t rows_=3;
 bool pinned()const{return available;}bool DragActive()const{return busy;}bool InlineTabRenameActive()const{return rename;}
 Windows::Foundation::Rect DragListBounds(size_t i)const{return i==3?Windows::Foundation::Rect{12,24,226,0}:Windows::Foundation::Rect{12,float(i*37),226,37};}
"""
            + actual
            + r"""
};
int main(){
 Sidebar s;s.last_={{SidebarRowKind::kRegular,"11111111-1111-4111-8111-111111111111",11},
 {SidebarRowKind::kSplit,"22222222-2222-4222-8222-222222222222",0},
 {SidebarRowKind::kRegular,"33333333-3333-4333-8333-333333333333",13}};
 std::string before;uint64_t ticket=0;Windows::Foundation::Rect cue;
 auto pick=[&](float y){return s.PickTabWindowDrop({30,y},before,ticket,cue);};
 assert(pick(0)&&before==s.last_[0].id&&ticket==11);
 assert(pick(37)&&before==s.last_[1].id&&ticket==0);
 assert(pick(70)&&before==s.last_[2].id&&ticket==13);
 assert(pick(200)&&before.empty()&&ticket==0&&cue.Y==98);
 // A remote row has a live selection ticket but cannot receive a drop.
 s.last_[2].profile_id.clear();
 assert(pick(70)&&before.empty()&&!ticket&&cue.Y==74);
 s.last_[2].profile_id="local";
 s.last_[0].profile_id.clear();
 assert(pick(0)&&before==s.last_[1].id&&!ticket&&cue.Y==37);
 s.last_[0].profile_id="local";
 s.last_[0].ticket=0;assert(pick(0)&&before==s.last_[1].id&&ticket==0);
 s.last_[1].pinned=true;assert(pick(37)&&before==s.last_[2].id&&ticket==13);
 s.last_[0].kind=SidebarRowKind::kEssential;s.last_[1].kind=SidebarRowKind::kPin;
 assert(pick(0)&&before==s.last_[2].id);
 s.last_={{SidebarRowKind::kPin,"pin",14,true},{SidebarRowKind::kEssential,"essential",15,true},{SidebarRowKind::kNewTab,"",0}};
 s.controls_[2].drop_target=1;assert(pick(0)&&before.empty()&&!ticket&&cue.Y==74);
 s.last_.clear();assert(pick(0)&&before.empty()&&!ticket&&cue.Y==24);
 s.private_mode_=true;assert(!pick(0));s.private_mode_=false;
 s.busy=true;assert(!pick(0));s.busy=false;
 s.rename=true;assert(!pick(0));s.rename=false;
 s.available=false;assert(!pick(0));
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_snapshot_exact_scanlines_and_capture_refusals(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        actual = PEER.method(sidebar, "bool SetTabWindowSnapshot(")
        source = (
            r"""
#include <cassert>
#include <cstdint>
#include <cstring>
#include <memory>
#include <optional>
#include <vector>
enum class Visibility {Visible,Collapsed};
void* GetCapture(){return nullptr;}
struct Buffer{std::shared_ptr<std::vector<uint8_t>>p;uint8_t*data(){return p->data();}};
namespace Microsoft::UI::Xaml::Media::Imaging {
struct WriteableBitmap{
 std::shared_ptr<std::vector<uint8_t>>p;
 WriteableBitmap(uint32_t w,uint32_t h):p(std::make_shared<std::vector<uint8_t>>(w*h*4)){}
 Buffer PixelBuffer(){return {p};}void Invalidate(){}
};
}
struct Image{
 std::shared_ptr<std::vector<uint8_t>>p;
 void ImageSource(std::nullptr_t){p.reset();}
 void ImageSource(const Microsoft::UI::Xaml::Media::Imaging::WriteableBitmap&v){p=v.p;}
};
struct Fallback{::Visibility value=::Visibility::Visible;void Visibility(::Visibility v){value=v;}};
struct TabWindowDragSnapshot{const uint8_t*bgra;uint32_t width,height,stride;size_t bytes;};
struct Sidebar{
 struct Drag{uint64_t serial=7;bool released=false,canceled=false;};
 struct Visual{Image image;Fallback fallback;};
 std::optional<Drag>drag_{std::in_place};std::optional<Visual>window_preview_;
 bool captured=true;
 bool OwnsTabWindowDrag(uint64_t,void*,bool)const{return captured;}
 void EnsureWindowPreview(){if(!window_preview_)window_preview_.emplace();}
"""
            + actual
            + r"""
};
int main(){
 Sidebar s;std::vector<uint8_t>pixels(20);for(size_t i=0;i<pixels.size();++i)pixels[i]=uint8_t(i);
 TabWindowDragSnapshot image{pixels.data(),2,2,12,20};
 assert(s.SetTabWindowSnapshot(7,&image));
 const auto saved=s.window_preview_->image.p;
 assert(saved->size()==16&&s.window_preview_->fallback.value==Visibility::Collapsed);
 for(size_t i=0;i<8;++i){assert((*saved)[i]==i);assert((*saved)[8+i]==12+i);}
 --image.bytes;assert(!s.SetTabWindowSnapshot(7,&image));assert(s.window_preview_->image.p==saved);++image.bytes;
 for(auto invalid:{TabWindowDragSnapshot{pixels.data(),0,2,12,20},
                  TabWindowDragSnapshot{pixels.data(),2049,2,8192,20},
                  TabWindowDragSnapshot{pixels.data(),2,2,7,20},
                  TabWindowDragSnapshot{pixels.data(),2,2,8193,20},
                  TabWindowDragSnapshot{pixels.data(),2,2,12,16*1024*1024+1}})
   assert(!s.SetTabWindowSnapshot(7,&invalid));
 assert(!s.SetTabWindowSnapshot(8,&image));
 s.drag_->released=true;assert(!s.SetTabWindowSnapshot(7,&image));s.drag_->released=false;
 s.drag_->canceled=true;assert(!s.SetTabWindowSnapshot(7,&image));s.drag_->canceled=false;
 s.captured=false;assert(!s.SetTabWindowSnapshot(7,&image));s.captured=true;
 assert(s.SetTabWindowSnapshot(7,nullptr)&&!s.window_preview_->image.p&&s.window_preview_->fallback.value==Visibility::Visible);
 s.drag_.reset();assert(!s.SetTabWindowSnapshot(7,&image));
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
