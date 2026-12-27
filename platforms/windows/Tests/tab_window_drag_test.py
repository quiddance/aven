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

    def test_cross_monitor_pointer_anchor_and_receiver_insertion(self):
        popup = (ROOT / "platforms/windows/WinUI/window.cpp").read_text()
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        actual = "\n".join(
            (
                popup[popup.index("  static constexpr double kTitleX") : popup.index("  void PositionWindowPreview(")],
                PEER.method(view, "void BindTabWindowDrag("),
                PEER.BASE.method(view, "bool PickTabWindowDrop("),
            )
        )
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <functional>
#include <limits>
#include <optional>
#include <string>
#include <utility>
using LONG=int32_t;using UINT=unsigned;using HWND=int;
struct POINT{LONG x,y;};struct RECT{LONG left,top,right,bottom;};
namespace aven{struct TabWindowDropTarget{char before_tab[37];uint64_t row_ticket;RECT screen_cue;};}
struct TabWindowDragCallbacks{};
namespace Windows::Foundation{struct Point{float X,Y;};struct Rect{float X,Y,Width,Height;};}
using Windows::Foundation::Point;using Windows::Foundation::Rect;
struct Transform{
 float dx,dy;
 Point TransformPoint(Point p)const{return {p.X+dx,p.Y+dy};}
 Rect TransformBounds(Rect r)const{return {r.X+dx,r.Y+dy,r.Width,r.Height};}
};
struct UIElement{
 float x=0,y=0;
 int XamlRoot()const{return 1;}
 explicit operator bool()const{return true;}
 Transform TransformToVisual(UIElement other)const{return {x-other.x,y-other.y};}
 double ActualWidth()const{return 240;}double ActualHeight()const{return 350;}
};
UINT source=96,destination=144;
bool IsWindow(HWND h){return h==1||h==2;}
UINT GetDpiForWindow(HWND h){return h==1?source:destination;}
bool ClientToScreen(HWND h,POINT*p){p->x+=h==1?400:-1200;p->y+=h==1?150:-80;return true;}
bool ScreenToClient(HWND h,POINT*p){assert(h==2);p->x+=1200;p->y+=80;return true;}
bool IsRectEmpty(RECT*r){return r->left>=r->right||r->top>=r->bottom;}
struct View{
 HWND native_=2;
 double width_=800,height_=500,title_height_=32;
 static constexpr double kInset=16;
 bool HasCompetingCommandSurface()const{return false;}
 UIElement root_;
 struct Surfaces{
   bool visible=true;
   bool presented()const{return false;}bool blocks_page()const{return false;}
   bool sidebar_visible()const{return visible;}bool sidebar_revealed()const{return false;}
 }command_bar_,library_,store_;
 struct Spaces{
  float x=540;bool rescale=false;
  std::function<std::optional<POINT>(const UIElement&,Point)>screen;
  void BindTabWindowDrag(HWND,TabWindowDragCallbacks,decltype(screen)f){screen=std::move(f);}
  bool InlineTabRenameActive()const{return false;}bool DragActive()const{return false;}
  UIElement Root()const{return {x,48};}
  bool PickTabWindowDrop(Point local,std::string&before,uint64_t&ticket,Rect&cue)const{
   if(rescale)destination=192;
   bool first=local.Y<60;
   before=first?"first":"";ticket=first?4:0;cue={4,first?40.f:80.f,224,2};return true;
  }
 }spaces_;
"""
            + actual
            + r"""
};
int main(){
 View v;v.BindTabWindowDrag(1,{});
 for(UINT a:{96,120,144,192})for(UINT b:{96,120,144,192})for(float side:{12.f,540.f}){
  source=a;destination=b;v.spaces_.x=side;
  for(float row:{55.f,65.f}){
   const LONG x=-1200+std::lround((side+30)*b/96.);
   const LONG y=-80+std::lround((48+row)*b/96.);
   Point p{float((x-400)*96./a)-12,float((y-150)*96./a)-48};
   auto screen=v.spaces_.screen({12,48},p);assert(screen&&screen->x==x&&screen->y==y);
   auto popup=v.PreviewFrame({400,150},{p.X+12,p.Y+48},a,b,328,224);
   assert(popup&&popup->left+popup->right==2*x&&popup->top+popup->bottom==2*y);
   assert(popup->right-popup->left==2*std::ceil(184*b/96.)&&popup->bottom-popup->top==2*std::ceil(220*b/96.));
   aven::TabWindowDropTarget t{};
   assert(v.PickTabWindowDrop(*screen,&t));
   assert(std::string(t.before_tab)==(row<60?"first":"")&&t.row_ticket==(row<60?4:0));
   assert(t.screen_cue.left==-1200+std::lround((side+4)*b/96.));
   assert(t.screen_cue.top==-80+std::lround((row<60?88:128)*b/96.));
  }
 }
 aven::TabWindowDropTarget t{};
 assert(!v.PickTabWindowDrop({-1190,-75},&t));
 v.store_.visible=false;
 assert(v.PickTabWindowDrop({-1100,140},&t)&&!t.before_tab[0]&&!t.row_ticket&&t.screen_cue.top==-22);
 v.store_.visible=true;destination=120;v.spaces_.rescale=true;
 assert(!v.PickTabWindowDrop({-1100,140},&t));
 v.spaces_.x=std::numeric_limits<float>::quiet_NaN();assert(!v.PickTabWindowDrop({-1100,140},&t));
 assert(!v.PreviewFrame({0,0},{0,0},96,0,328,224));
 assert(!v.PreviewFrame({0,0},{0,0},0,96,328,224));
 assert(!v.PreviewFrame({0,0},{1e30f,0},96,96,328,224));
 assert(!v.PreviewFrame({INT32_MIN,0},{0,0},96,96,328,224));
 assert(!v.PreviewFrame({INT32_MAX,0},{0,0},96,96,328,224));
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_popup_remains_anchored_during_dpi_changes_at_the_monitor_seam(self):
        popup = (ROOT / "platforms/windows/WinUI/window.cpp").read_text()
        actual = popup[popup.index("  static constexpr double kTitleX") : popup.index("  static bool SourceCaptured(")]
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
using LONG=int32_t;using UINT=unsigned;
struct POINT{LONG x,y;};struct RECT{LONG left,top,right,bottom;};
namespace Windows::Foundation{struct Point{float X,Y;};}
constexpr int HWND_TOP=0,SWP_NOACTIVATE=1,SWP_NOOWNERZORDER=2,SWP_SHOWWINDOW=4;
enum Error{E_CHANGED_STATE,E_INVALIDARG};
[[noreturn]] void throw_hresult(Error error){throw error;}
struct Card{
 double x=0,y=0;
 double MaxWidth()const{return 328;}double MaxHeight()const{return 224;}
};
struct Canvas{
 double w=0,h=0;
 void Width(double v){w=v;}void Height(double v){h=v;}
 static void SetLeft(Card&c,double x){c.x=x;}static void SetTop(Card&c,double y){c.y=y;}
};
struct Site{
 struct Layout{LONG x,y,w,h;} layout{};
 void MoveAndResize(Layout r){layout=r;}
};
struct Host{
 static constexpr double kInset=16;
 Card ghost_;Canvas canvas_;Site site_;
 int window_=1,moves=0;
 UINT dpi=96,upper=192,lower=96;
 bool alternate=false,valid=true,lose_owner=false;
 LONG left=0,top=0,width=0,height=0;
 UINT GetDpiForWindow(int window)const{assert(window==1);return dpi;}
 bool SetWindowPos(int window,int z,LONG x,LONG y,LONG w,LONG h,int flags){
  assert(window==1&&z==HWND_TOP&&flags==7);
  ++moves;assert(moves<=2);
  left=x;top=y;width=w;height=h;
  // Windows assigns DPI to the monitor with the larger intersection.
  const LONG above=std::clamp(-y,0,h);
  dpi=alternate?(dpi==96?192:96):(above>h-above?upper:lower);
  if(lose_owner)valid=false;
  return true;
 }
"""
            + actual
            + r"""
 void Move(int y){
  moves=0;
  PositionWindowPreview({-900,100},{-80,float((y-100)/1.5)},144,[this]{return valid;});
  const double scale=dpi/96.;
  assert(std::abs(left+(ghost_.x+160)*scale+1020)<0.001);
  assert(std::abs(top+(ghost_.y+20)*scale-y)<0.001);
  assert(ghost_.x>=16&&ghost_.y>=16);
  assert(ghost_.x+328+16<=canvas_.w&&ghost_.y+224+16<=canvas_.h);
  assert(site_.layout.w==width&&site_.layout.h==height);
 }
};
int main(){
 // At -130px the uncentered card would move its center between -38px
 // and +54px as the host switched between 100% and 200%.
 for(UINT upper:{96,120,144,192})for(UINT lower:{96,120,144,192}){
  Host h;h.upper=upper;h.lower=lower;h.dpi=lower;
  for(int y:{-130,-130,-1,1,130,1,-1,-130}){
   h.Move(y);assert(h.dpi==(y<0?upper:lower));
  }
 }
 // Even if the OS assigns a lower DPI after the first resize, the
 // larger host has enough room and layout uses the final scale.
 Host alternating;alternating.alternate=true;alternating.Move(-130);
 assert(alternating.moves==2&&alternating.dpi==96);
 Host lost;lost.lose_owner=true;
 try {lost.Move(-130);assert(false);}catch(Error e){assert(e==E_CHANGED_STATE);}
 assert(!lost.site_.layout.w);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_escape_keeps_an_inactive_button_blocked_through_delayed_release(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        actual = "\n".join(
            PEER.method(sidebar, name)
            for name in (
                "bool CancelDrag(",
                "bool DragActive(",
                "bool TabClickBlocked(",
                "bool InvalidateTabWindowDrag(",
                "void ReleaseDrag(",
                "void EndDrag(",
            )
        )
        source = (
            r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
struct Viewport{
 std::vector<std::function<void()>> pending;
 Viewport& DispatcherQueue(){return *this;}
 bool TryEnqueue(std::function<void()> task){pending.push_back(std::move(task));return true;}
 void Drain(){for(auto&task:std::exchange(pending,{}))task();}
};
namespace Input{
struct PointerRoutedEventArgs{
 uint32_t id=9;bool down=false;mutable bool handled=false;
 const auto& Pointer()const{return *this;}uint32_t PointerId()const{return id;}
 const auto& GetCurrentPoint(const Viewport&)const{return *this;}
 const auto& Properties()const{return *this;}
 bool IsLeftButtonPressed()const{return down;}
 int Position()const{return 1;}
 void Handled(bool v)const{handled=v;}
};}
struct Sidebar{
 struct Button{
  explicit operator bool()const{return true;}
  Button get(){return {};}
  void ReleasePointerCaptures()const{assert(false);}
 };
 struct Drag{
  uint64_t serial=7;uint32_t pointer=9;std::string id="inactive",split_tab;
  bool finishing=false,released=false,committing=false,canceled=false;
  bool started=true,threshold_crossed=true,geometry_refreshing=false;
  std::optional<bool>preview_tile,split_source;
  Button source_control;
 };
 std::optional<Drag>drag_{std::in_place};
 struct {bool preview=true;}window_drag_callbacks_;
 struct {void (*finished)(uint64_t,bool)=nullptr;}split_drop_;
 std::function<bool(std::string_view)>manager_blocked_;
 std::shared_ptr<int> lifetime_=std::make_shared<int>(0);
 Viewport viewport_;
 bool private_mode_=false,committed_preview_=false,captured=true,visible=true;
 std::string suppressed_click_,active="original";
 bool CurrentDragSourceControl()const{return drag_&&!drag_->canceled;}
 bool HasDragPointerCapture(bool source,uint32_t pointer)const{return source&&captured&&pointer==9;}
 bool Renaming(std::string_view)const{return false;}
 bool CancelBranchPress(){return false;}
 void HideGhost(){visible=false;}
 void HideDrag(bool=true,bool=false){HideGhost();}
 void TraceSidebarPublish(int,unsigned,double){}
 void StopReturningMotion(){}void RefreshClear(bool){}void QueueScrollRefresh(){}
 struct DragInput{int point;bool release;};
 void ProcessDragInput(DragInput input){
  assert(input.release&&drag_->released&&drag_->canceled);EndDrag();
 }
 void Click(){if(!TabClickBlocked("inactive"))active="inactive";}
"""
            + actual
            + r"""
};
int main(){
 for(bool click_first:{false,true}){
  Sidebar s;
  assert(!s.InvalidateTabWindowDrag(6)&&s.visible);
  assert(s.InvalidateTabWindowDrag(7)&&!s.visible&&!s.DragActive());
  // Move back to the inactive source and wait several dispatcher turns.
  for(int i=0;i<3;++i)s.viewport_.Drain();
  s.ReleaseDrag({8});s.ReleaseDrag({9,true});
  assert(s.drag_&&s.drag_->canceled&&s.TabClickBlocked("inactive"));
  assert(!s.TabClickBlocked("different"));
  s.captured=false;
  if(click_first)s.Click();
  Input::PointerRoutedEventArgs up;s.ReleaseDrag(up);
  if(!click_first)s.Click();
  assert(up.handled&&!s.drag_&&s.active=="original");
  s.viewport_.Drain();s.Click();assert(s.active=="inactive");
 }
 Sidebar uncaptured;uncaptured.captured=false;
 assert(uncaptured.InvalidateTabWindowDrag(7)&&!uncaptured.drag_&&!uncaptured.visible);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_held_capture_loss_disarms_drop_before_late_release(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        actual = "\n".join(
            PEER.method(sidebar, name)
            for name in (
                "void OnDragCaptureLost(",
                "bool InvalidateTabWindowDrag(",
                "void QueueUnreleasedDragCancellation(",
            )
        )
        source = (
            r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
struct Viewport{
 std::function<void()> pending;
 Viewport& DispatcherQueue(){return *this;}
 bool TryEnqueue(std::function<void()> task){pending=std::move(task);return true;}
};
namespace Input{
struct PointerRoutedEventArgs{
 bool down;
 PointerRoutedEventArgs GetCurrentPoint(const Viewport&)const{return *this;}
 PointerRoutedEventArgs Properties()const{return *this;}
 bool IsLeftButtonPressed()const{return down;}
};}
enum class SidebarRowKind{kRegular,kPin,kFolderTab,kEssential};
struct Sidebar{
 struct Drag{uint64_t serial=7;bool finishing=false,released=false,committing=false;
  bool started=true,split_source=false;uint64_t batch_epoch=0;uint32_t pointer=9;
  SidebarRowKind source_kind=SidebarRowKind::kRegular;};
 std::optional<Drag>drag_{std::in_place};
 struct {bool preview=true;}window_drag_callbacks_;
 Viewport viewport_;
 std::shared_ptr<int> lifetime_=std::make_shared<int>(0);
 int canceled=0,ended=0;
 bool private_mode_=false,captured=true;
 bool DragActive()const{return drag_ && drag_->started && !drag_->finishing && !canceled;}
 bool CurrentDragSourceControl()const{return captured;}
 bool HasDragPointerCapture(bool source,uint32_t pointer)const{return source && pointer==9;}
 bool CancelDrag(){++canceled;return true;}
 void EndDrag(){++ended;drag_.reset();}
"""
            + actual
            + r"""
};
int main(){
 for (auto kind:{SidebarRowKind::kRegular, SidebarRowKind::kPin, SidebarRowKind::kFolderTab,
                  SidebarRowKind::kEssential}) {
  Sidebar held;held.drag_->source_kind=kind;held.OnDragCaptureLost({true});
  assert(!held.drag_&&held.canceled==1&&held.ended==1&&!held.viewport_.pending);
  Sidebar normal;normal.drag_->source_kind=kind;normal.OnDragCaptureLost({false});
  normal.drag_->released=true;normal.viewport_.pending();assert(normal.drag_&&!normal.canceled);
 }
 Sidebar release;release.OnDragCaptureLost({false});release.drag_->released=true;
 release.viewport_.pending();assert(release.drag_&&!release.canceled);
 Sidebar early;early.OnDragCaptureLost({false});early.viewport_.pending();
 assert(!early.drag_&&early.canceled==1&&early.ended==1);
 Sidebar replaced;replaced.OnDragCaptureLost({false});replaced.drag_->serial=8;
 replaced.viewport_.pending();assert(replaced.drag_&&!replaced.canceled);
 replaced.drag_->committing=true;assert(!replaced.InvalidateTabWindowDrag(8));
 // A genuine release may still be invalidated by owner retirement before commit.
 assert(release.InvalidateTabWindowDrag(7)&&!release.drag_&&release.ended==1);
 for(int scenario=0;scenario<8;++scenario){
  Sidebar s;s.drag_->source_kind=SidebarRowKind::kPin;
  if(scenario==0)s.captured=false;
  if(scenario==1)s.drag_->pointer=10;
  if(scenario==2)s.drag_->started=false;
  if(scenario==3)s.drag_->released=true;
  if(scenario==4)s.drag_->committing=true;
  if(scenario==5)s.private_mode_=true;
  if(scenario==6)s.drag_.reset();
  if(scenario==7)s.drag_->finishing=true;
  assert(!s.InvalidateTabWindowDrag(0)&&!s.canceled&&!s.ended);
 }
 Sidebar pin;pin.drag_->source_kind=SidebarRowKind::kPin;
 assert(pin.InvalidateTabWindowDrag(0)&&pin.canceled==1&&!pin.ended);
 assert(!pin.InvalidateTabWindowDrag(0)&&pin.canceled==1);
 Sidebar batch;batch.drag_->batch_epoch=2;
 assert(batch.InvalidateTabWindowDrag(0)&&batch.canceled==1&&!batch.ended);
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
 size_t scroll_=4;
 Windows::Foundation::Rect clip{0,0,250,100};
 bool pinned()const{return available;}bool DragActive()const{return busy;}bool InlineTabRenameActive()const{return rename;}
 Windows::Foundation::Rect DragListBounds(size_t i)const{if(i==scroll_)return clip;return i==3?Windows::Foundation::Rect{12,24,226,0}:Windows::Foundation::Rect{12,float(i*37),226,37};}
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
 // A remote selection-only row never anchors or shifts the insertion line.
 s.last_[2].profile_id.clear();
 assert(pick(70)&&before.empty()&&!ticket&&cue.Y==74);
 s.last_[2].profile_id="local";
 s.last_[0].profile_id.clear();
 assert(pick(0)&&before==s.last_[1].id&&!ticket&&cue.Y==37);
 s.last_[0].profile_id="local";
 s.last_[0].split_id="group";
 assert(pick(0)&&before==s.last_[1].id&&!ticket&&cue.Y==37);
 s.last_[0].split_id.clear();
 s.clip={0,8,250,79};
 assert(pick(9)&&before==s.last_[0].id&&cue.Y==8);
 assert(pick(80)&&before==s.last_[2].id&&cue.Y==74);
 assert(pick(200)&&before.empty()&&cue.Y==85);
 s.clip.Height=1;assert(!pick(80));
 s.clip={0,0,250,100};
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
