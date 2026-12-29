"""Compile actual Windows resize methods with shared sizing and controlled peers.

These host checks prove transaction/geometry branches, not WinUI capture, native
Chromium types, Windows focus/AX, device haptics or physical input delivery.
"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("split_resize_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)
RECT = r"""
#pragma once
#include <algorithm>
namespace gfx {
struct Point{int x_,y_;Point(int x,int y):x_(x),y_(y){}int x()const{return x_;}int y()const{return y_;}};
struct Rect {
 int a=0,b=0,w=0,h=0;Rect()=default;Rect(int x,int y,int width,int height):a(x),b(y),w(width),h(height){}
 int x()const{return a;}int y()const{return b;}int width()const{return w;}int height()const{return h;}
 int right()const{return a+w;}int bottom()const{return b+h;}bool IsEmpty()const{return w<=0||h<=0;}
 bool Contains(Point p)const{return p.x()>=a&&p.x()<right()&&p.y()>=b&&p.y()<bottom();}
 bool Contains(Rect r)const{return r.a>=a&&r.b>=b&&r.right()<=right()&&r.bottom()<=bottom();}
 bool Intersects(Rect r)const{return std::max(a,r.a)<std::min(right(),r.right())&&std::max(b,r.b)<std::min(bottom(),r.bottom());}
 void Union(Rect r){int x=std::min(a,r.a),y=std::min(b,r.b);w=std::max(right(),r.right())-x;h=std::max(bottom(),r.bottom())-y;a=x;b=y;}
 bool operator==(const Rect&)const=default;
};
}
"""
HEADERS = {
    "ui/gfx/geometry/rect.h": RECT,
    "aven_desktop/split_resizing.h": '#include "platforms/desktop/chromium/split_resizing.h"\n',
    "aven_desktop/split_resize_bridge.h": """
#pragma once
namespace aven {
enum class SplitResizeAdjustment:uint32_t{kIncrement,kDecrement,kSetValue};
}
""",
    "aven_desktop/split_frames.h": '#include "platforms/desktop/chromium/split_frames.h"\n',
}


class SplitResizeNativeTests(unittest.TestCase):
    def test_only_same_live_pages_use_layout_motion_and_interrupt_on_resize(self):
        source = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        methods = "\n".join(
            PEER.method(source, marker)
            for marker in (
                "  std::optional<PaneFrames> PreviousSplitFrames(",
                "  void StartSplitRearrangement(",
                "  bool HoldSplitRearrangement(",
                "  void AnimatePinnedSplitFrames(",
            )
        )
        fixture = r"""
#include <array>
#include <cassert>
#include <memory>
#include <ranges>
#include "platforms/desktop/chromium/split_resizing.h"
using namespace aven;
namespace gfx {
struct Animation {inline static bool enabled=true;static bool ShouldRenderRichAnimation(){return enabled;}};
}
namespace base{
struct TimeTicks{static int Now(){return 1;}};
int Milliseconds(int value){return value;}
template<class T>int BindRepeating(T,bool){return 1;}
}
constexpr int FROM_HERE=1;
struct Page;
struct Ref{Page*p=nullptr;Ref(Page*page=nullptr):p(page){}Page*get()const{return p;}};
struct Page{Ref GetWeakPtr(){return this;}};
struct SplitGroup {SplitLayout layout;std::vector<Ref>pages;SplitSizing sizing;};
struct View{
 gfx::Rect box;Page*page=nullptr;bool drawn=true;
 bool IsDrawn()const{return drawn;}Page*web_contents()const{return page;}
 gfx::Rect bounds()const{return box;}gfx::Rect GetLocalBounds()const{return box;}
 void SetBoundsRect(gfx::Rect next){box=next;}
};
struct WindowsWindow{
 struct Pane{View*frame;View*web;};
 using PaneFrames=std::array<gfx::Rect,kSplitLimit>;
 std::array<Pane,kSplitLimit> panes_;
 View board{{0,0,900,600}},*board_=&board,*pinned_split_slot_=nullptr;
 bool pinned_split_resize_=false,pinned_split_drop_=false;
 std::optional<SplitLayout>split_layout_=SplitLayout::kSideBySide;
 struct Preview{int size_from=0,size=0,size_to=0;size_t pane=0;};
 Preview*pinned_split_preview_=nullptr;
 struct{bool GetWeakPtr(){return true;}}weak_factory_;
 struct Timer{bool running=false;int starts=0;
  bool IsRunning()const{return running;}void Stop(){running=false;}
  void Start(int,int delay,int){assert(delay==16);running=true;++starts;}
 }pinned_split_motion_;
 std::array<Ref,kSplitLimit>pinned_split_motion_pages_;
 PaneFrames pinned_split_motion_from_{},pinned_split_motion_to_{};
 gfx::Rect pinned_split_slot_from_,pinned_split_slot_to_;int pinned_split_motion_at_=0;
 int hidden=0,published=0,applied=0;
 bool CanPresentPinnedSplit()const{return true;}
 void HidePinnedSplitControls(){++hidden;}
 void PublishPinnedSplitResize(){++published;}
 PaneFrames painted{};void ApplyPinnedSplitFrames(PaneFrames frames){painted=frames;++applied;}
 int positioned=0;
 bool PositionPinnedSplitDragPreview(int size){positioned=size;return true;}
 void CancelPinnedSplitDrop(int,bool){assert(false);}
 void AdvancePinnedSplitFrames(){}
 ACTUAL
};
int main(){
 WindowsWindow w;Page a,b,foreign;
 std::array<View,kSplitLimit> views{};
 for(size_t i=0;i<views.size();++i)w.panes_[i]={&views[i],&views[i]};
 views[0]={{0,0,447,600},&a};views[1]={{453,0,447,600},&b};
 SplitGroup group{SplitLayout::kSideBySide,{&a,&b},{}};
 assert(!w.PreviousSplitFrames(&group));
 group.pages={&b,&a};
 auto from=w.PreviousSplitFrames(&group);
 assert(from&&(*from)[0]==views[1].box&&(*from)[1]==views[0].box);
 std::swap(views[0].page,views[1].page);
 w.StartSplitRearrangement(group,*from);
 assert(w.pinned_split_motion_.starts==1&&w.hidden==1&&w.published==1);
 assert(w.pinned_split_motion_from_==*from&&w.painted==*from&&w.applied==1);
 auto target=ResizedSplitFrames(w.board.box,group.layout,{});
 assert(w.HoldSplitRearrangement(target));
 w.StartSplitRearrangement(group,*from);
 assert(w.pinned_split_motion_.starts==1);
 target[0].w-=1;assert(!w.HoldSplitRearrangement(target));target[0].w+=1;
 w.pinned_split_resize_=true;assert(!w.HoldSplitRearrangement(target));w.pinned_split_resize_=false;
 group.pages={&a,&b};std::swap(views[0].page,views[1].page);
 assert(!w.HoldSplitRearrangement(target));
 w.StartSplitRearrangement(group,*from);assert(w.pinned_split_motion_.starts==2);
 w.pinned_split_motion_.Stop();group.layout=SplitLayout::kStacked;
 assert(w.PreviousSplitFrames(&group));
 gfx::Animation::enabled=false;
 assert(!w.PreviousSplitFrames(&group));
 w.StartSplitRearrangement(group,*from);assert(w.applied==3&&!w.pinned_split_motion_.running&&w.painted!=*from);
 gfx::Animation::enabled=true;
 group.pages[1]=&foreign;assert(!w.PreviousSplitFrames(&group));
 group.pages[1]=&b;w.pinned_split_drop_=true;assert(!w.PreviousSplitFrames(&group));
 w.pinned_split_drop_=false;views[1].drawn=false;assert(!w.PreviousSplitFrames(&group));
 // An unchanged slot can still require motion when the live page is
 // lifted at 96% of the destination size. Repeated moves keep one clock.
 WindowsWindow::Preview preview{96,96,100,0};
 w.pinned_split_preview_=&preview;
 w.pinned_split_slot_=&views[0];
 WindowsWindow::PaneFrames stationary{};
 for(size_t i=0;i<views.size();++i)stationary[i]=views[i].box;
 auto starts=w.pinned_split_motion_.starts;
 w.AnimatePinnedSplitFrames(stationary,true,views[0].box);
 assert(w.pinned_split_motion_.running&&w.pinned_split_motion_.starts==starts+1);
 w.AnimatePinnedSplitFrames(stationary,true,views[0].box);
 assert(w.pinned_split_motion_.starts==starts+1);
 w.pinned_split_motion_.Stop();
 gfx::Animation::enabled=false;
 w.AnimatePinnedSplitFrames(stationary,true,views[0].box);
 assert(!w.pinned_split_motion_.running&&w.positioned==100);
}
""".replace("ACTUAL", methods)
        PEER.BASE.LinksSettingsTests.compile_run(self, fixture, HEADERS)

    def test_private_hover_during_rearrangement_and_popup_capture(self):
        native = (ROOT / "platforms/windows/chromium/pinned_private_split.h").read_text()
        observe = PEER.method(native, "inline bool PinnedPrivatePage::ObserveSplit(")
        source = r"""
#include <algorithm>
#include <cassert>
#include <optional>
#include <string>
#include <vector>
using HWND=int;
struct POINT{int x,y;};
struct MSG{int message,wParam;POINT pt;};
enum{WM_MOUSEMOVE,WM_NCMOUSEMOVE,WM_KEYDOWN,VK_ESCAPE};
struct Widget{Widget*get(){return this;}explicit operator bool()const{return true;}};
namespace views{HWND HWNDForWidget(Widget*){return 2;}}
bool ScreenToClient(HWND,POINT*){return true;}
int GetDpiForWindow(HWND){return 96;}
int MulDiv(int x,int y,int z){return x*y/z;}
namespace gfx{struct Point{int x,y;};}
struct Id{int i;bool operator==(const Id&)const=default;std::string AsLowercaseString()const{return std::to_string(i);}};
struct Group{std::vector<Id>panes{{1},{2}};};
struct Board{
 bool moving=false;
 bool rearranging()const{return moving;}
 struct Rect{int index;bool Contains(gfx::Point p)const{return index==1+(p.x>=100);}};
 Rect Frame(Id id){return {id.i};}
};
struct PinnedPrivatePage{
 struct{bool GetWeakPtr(){return true;}} weak_;
 bool split_gesture_=false,split_resize_=false,available=true;
 int cancelled=0,published=0;
 Widget widget_;Board board;Board*split_board_=&board;
 struct{HWND window=1;int generation=1;}key_;
 struct Tabs{
  std::optional<std::vector<Group>>splits(){return std::vector<Group>(1);}
  std::optional<Id>selected_id(){return Id{1};}Id Page(Id id){return id;}
 }tabs,*tabs_=&tabs;
 struct Ui{
  std::string hovered;
  void private_hover(HWND,int,void*,const char*id){hovered=id;}
 }ui,*split_ui_=&ui;
 void*split_ui_context_=nullptr;
 bool ObserveSplitResize(const MSG&){return false;}
 bool SplitAvailable(){return available;}
 void CancelSplit(int){++cancelled;}
 bool PublishSplit(){++published;return true;}
 bool ObserveSplit(const MSG&);
};
OBSERVE
int main(){
 PinnedPrivatePage page;MSG move{WM_MOUSEMOVE,0,{110,10}};
 page.board.moving=true;
 page.ObserveSplit(move);assert(!page.published&&page.ui.hovered.empty());
 page.board.moving=false;
 page.ObserveSplit(move);assert(page.published==1&&page.ui.hovered=="2");
 page.available=false;page.split_resize_=true;
 page.ObserveSplit(move);assert(!page.cancelled&&page.published==1);
 page.split_resize_=false;page.ObserveSplit(move);assert(page.cancelled==1);
}
""".replace("OBSERVE", observe)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_private_clips_rounded_divider_and_validates_popup_subject(self):
        native = (ROOT / "platforms/windows/chromium/pinned_private_split_resize.h").read_text()
        methods = "\n".join(
            PEER.method(native, "inline bool PinnedPrivatePage::" + method + "(").replace(
                "inline bool PinnedPrivatePage::", "bool "
            )
            for method in ("MatchesResizePublication", "PublishSplitResize", "AdjustSplitResize", "EndSplitResize")
        ).replace("bool sizing_refresh)", "bool sizing_refresh = false)")
        methods += PEER.method(native, "inline uint64_t PinnedPrivatePage::BeginSplitResize(").replace(
            "inline uint64_t PinnedPrivatePage::", "uint64_t "
        )
        source = r"""
#include <cassert>
#include <cstdint>
#include <limits>
#include <optional>
#include <ranges>
#include <utility>
#include <vector>
#include "platforms/windows/chromium/split_resize_native.h"
using namespace aven;
using HWND=int;using UINT=unsigned;
struct RECT {int left,top,right,bottom;};
struct POINT {int x,y;};
enum class SplitResizeKind:uint32_t{kPrimary,kSecondary,kTop,kBottom,kLeft,kRight};
struct SplitResizeDisplay{SplitResizeKind kind;RECT frame;bool horizontal;double value,minimum,maximum;};
UINT dpi=192, child_dpi=192; HWND parent=1;
UINT GetDpiForWindow(HWND w){return w==1?dpi:child_dpi;}
HWND GetParent(HWND){return parent;}
HWND GetCapture(){return 0;}
int MulDiv(int n,int a,int b){return std::lround(double(n)*a/b);}
RECT viewport{0,0,1723,1523};
bool GetClientRect(HWND w,RECT* r){assert(w==1||w==2);*r=viewport;return true;}
bool GetWindowRect(HWND w,RECT* r){assert(w==2);*r=viewport;return true;}
bool ClientToScreen(HWND w,POINT* p){assert(w==2);p->x+=452;p->y+=84;return true;}
bool ScreenToClient(HWND w,POINT* p){assert(w==1||w==2);p->x+=w==1?200:-452;p->y-=w==1?20:84;return true;}
struct Frame;
struct Document{Frame*frame=nullptr;int epoch=0;Frame*AsRenderFrameHostIfValid()const;};
struct Frame{int epoch=1;Document GetWeakDocumentPtr(){return {this,epoch};}};
Frame*Document::AsRenderFrameHostIfValid()const{return frame&&frame->epoch==epoch?frame:nullptr;}
struct Page{Frame frame;Frame*GetPrimaryMainFrame(){return &frame;}Page*GetWeakPtr(){return this;}};
struct SavedPage{Page*page;SavedPage(Page*p):page(p){}Page*get()const{return page;}};
struct ResizePane{SavedPage page;Document document;};
namespace content {using WeakDocumentPtr=Document;}
struct Widget{Widget*get()const{return const_cast<Widget*>(this);}
 bool closed=false;explicit operator bool()const{return true;}
 int GetWeakPtr()const{return 1;}
 const Widget*operator->()const{return this;}bool IsClosed()const{return closed;}};
namespace views{HWND HWNDForWidget(Widget*){return 2;}}
struct Group{int id=1;SplitLayout layout=SplitLayout::kSideBySide;std::vector<int>panes{1,2};SplitSizing sizing;};
using PinnedPrivateSplit=Group;
struct PrivateSplitRequest{int target=0;SplitSizing sizing;uint64_t revision=0;};
struct Tabs{
 int selected=1,saves=0,prepares=0,cancels=0;PrivateSplitRequest saved;
 ::Page first,second,replacement;
 bool replaced=false,reload_during_prepare=false,commit=true;
 ::Page*Page(int id){return id==1?&first:replaced?&replacement:&second;}
 std::optional<int>selected_id(){return selected;}
 uint64_t PrepareSplit(PrivateSplitRequest request){
  ++prepares;saved=request;if(reload_during_prepare)++Page(2)->frame.epoch;return 7;
 }
 bool CommitSplit(uint64_t ticket){assert(ticket==7);if(!commit)return false;++saves;return true;}
 bool ResizeSplit(uint64_t ticket,SplitSizing){assert(ticket==7);return true;}
 void CancelResizeSplit(uint64_t ticket){assert(ticket==7);++cancels;}
};
struct Lease{explicit operator bool()const{return true;}};
struct Factory{Lease GetWeakPtr(){return {};}};
struct Board{gfx::Rect bounds;gfx::Rect GetLocalBounds()const{return bounds;}void SetSizing(SplitSizing){}};
struct PrivateResize{
 uint64_t ticket,serial;Group group;SplitResize draft;gfx::Rect bounds;
 RECT client,frame;UINT dpi;POINT origin;int widget;
};
struct Api{
 std::vector<SplitResizeDisplay>records;
 bool update(HWND,void*,uint64_t,const SplitResizeDisplay*items,size_t count){
  records.clear();if(!count)return true;
  records.assign(items,items+count);
  for(const auto&item:records){
   const auto&r=item.frame;
   if(r.left<652||r.top<64||r.right>652+viewport.right||r.bottom>64+viewport.bottom||
      r.right<=r.left||r.bottom<=r.top)return false;
  }
  return true;
 }
};
struct Owner{
 Factory weak_;Widget widget_;Board board;Board*split_board_=&board;
 Api api;Api*split_resize_ui_=&api;void*split_resize_context_=nullptr;
 struct{HWND window=1;}key_;Tabs tabs;Tabs*tabs_=&tabs;
 Group group;std::optional<Group>split_resize_group_;int split_resize_selected_=0;
 std::vector<ResizePane>split_resize_panes_;bool visible=true;int reads=0,restores=0;
 uint64_t split_resize_generation_=0,split_resize_input_=0,split_resize_revision_=0;
 gfx::Rect split_resize_bounds_;UINT split_resize_dpi_=0;std::optional<PrivateResize>split_resize_;
 bool OwnsSplitResizeCapture(uint64_t serial,HWND,bool released){return serial==8&&!released;}
 bool CurrentSplitResize(){return true;}void CancelSplitResize(){split_resize_.reset();}
 uint64_t revision=3;
 std::optional<Group>ReadResizeGroup(uint64_t*r){++reads;if(!visible)return {};*r=revision;return group;}
 Page*CurrentPage(){return nullptr;}void FocusAfterRecentTabs(Page*,Document){}
 struct Result{bool accepted;};
 Result MoveSplitResize(HWND,uint64_t,uint64_t,POINT,HWND,bool released){return {released};}
 void RestoreSplitResize(const PrivateResize&){++restores;}
 HWND GetFocus(){return 1;}bool IsPrivateDialogSite(HWND){return false;}
 ACTUAL
};
int main(){
 // The first displayed pixel at 125% rounds down across a DIP boundary.
 const auto gap=PhysicalSplitGap({401,0,6,600},120,1000,750);
 assert(gap.x()==501&&gap.Contains(gfx::Point(501,0)));
 assert(int(std::floor(501*96./120))==400);
 for(const auto scale:{192u,120u,144u,168u,96u}){
  dpi=child_dpi=scale;
  for(auto layout:{SplitLayout::kSideBySide,SplitLayout::kStacked,SplitLayout::kColumns,
      SplitLayout::kTopRow,SplitLayout::kBottomRow,SplitLayout::kLeadingColumn,
      SplitLayout::kTrailingColumn,SplitLayout::kGrid}){
   Owner o;o.group.layout=layout;o.group.sizing=SplitSizing::Defaults(layout);
   o.board.bounds={0,0,int(std::ceil(1723.*96/dpi)),int(std::ceil(1523.*96/dpi))};
   assert(o.PublishSplitResize());
   const auto dividers=SplitDividers(o.board.bounds,layout,o.group.sizing);
   assert(o.api.records.size()==dividers.size());
   for(size_t i=0;i<dividers.size();++i){
    const auto r=o.api.records[i].frame;
    const auto projected=PhysicalSplitGap(dividers[i].frame,dpi,viewport.right,viewport.bottom);
    assert(projected.Contains(gfx::Point(r.left-652,r.top-64)));
    assert(projected.Contains(gfx::Point(r.right-653,r.bottom-65)));
    assert(!projected.Contains(gfx::Point(r.left-653,r.top-64)));
    assert(!projected.Contains(gfx::Point(r.right-652,r.bottom-64)));
    auto press=[&](int x,int y){
     auto ticket=o.BeginSplitResize(1,o.split_resize_generation_,o.api.records[i].kind,8,{x-200,y+20},0);
     o.split_resize_.reset();return ticket;
    };
    assert(press(r.left,r.top)&&press(r.right-1,r.bottom-1));
    assert(!press(r.left-1,r.top)&&!press(r.right,r.bottom-1));
    assert(!press(r.left,r.top-1)&&!press(r.right-1,r.bottom));
    assert(!o.tabs.saves);
   }
  }
 }
 dpi=child_dpi=192;
 {
  Owner o;o.board.bounds={0,0,862,762};assert(o.PublishSplitResize());
  const auto generation=o.split_resize_generation_;
  o.group.sizing.primary=.52;++o.revision;
  assert(o.PublishSplitResize()&&o.split_resize_generation_==generation);
  assert(o.split_resize_revision_==4&&o.api.records.front().value==.52);
  ++o.tabs.second.frame.epoch;o.group.sizing.primary=.53;++o.revision;
  assert(o.PublishSplitResize()&&o.split_resize_generation_==generation+1);
  o.group.id=3;o.group.sizing.primary=.54;++o.revision;
  assert(o.PublishSplitResize()&&o.split_resize_generation_==generation+2);
 }
 // Reload a document in place or replace the page, keeping IDs, title,
 // address, layout, selected tab and workspace revision unchanged.
 for(int change=0;change<3;++change){
  Owner o;o.board.bounds={0,0,862,762};assert(o.PublishSplitResize());
  const auto generation=o.split_resize_generation_;
  const auto gap=o.api.records.front();
  const POINT point{gap.frame.left-200,gap.frame.top+20};
  auto press=[&](uint64_t epoch){return o.BeginSplitResize(1,epoch,gap.kind,8,point,0);};
  auto adjust=[&](uint64_t epoch){
   return o.AdjustSplitResize(1,epoch,gap.kind,SplitResizeAdjustment::kSetValue,.51);
  };
  if(change==0)++o.tabs.first.frame.epoch;
  if(change==1)++o.tabs.second.frame.epoch;
  if(change==2)o.tabs.replaced=true;
  const int reads=o.reads;
  assert(!press(generation)&&!adjust(generation));
  assert(o.reads==reads&&!o.tabs.prepares&&!o.tabs.saves&&!o.split_resize_);
  assert(o.PublishSplitResize()&&o.PublishSplitResize());
  assert(o.split_resize_generation_==generation+1&&o.split_resize_revision_==3);
  assert(!press(generation)&&!adjust(generation)&&!o.tabs.prepares);
  assert(press(generation+1)==7);
  o.tabs.commit=false;
  assert(!o.EndSplitResize(1,7,8,point,0)&&o.tabs.cancels==1&&o.restores==1&&!o.split_resize_);
  assert(!adjust(generation+1)&&o.tabs.cancels==2&&!o.tabs.saves);
  o.tabs.commit=true;assert(adjust(generation+1)&&o.tabs.saves==1);
  o.tabs.reload_during_prepare=true;
  assert(!press(generation+1)&&!o.split_resize_&&o.tabs.cancels==3);
  assert(o.PublishSplitResize()&&!adjust(generation+2)&&o.tabs.cancels==4&&o.tabs.saves==1);
  o.visible=false;
  assert(o.PublishSplitResize()&&o.split_resize_panes_.empty()&&o.api.records.empty());
 }
 for(int failure=0;failure<10;++failure){
  Owner o;o.board.bounds={0,0,862,762};assert(o.PublishSplitResize());
  uint64_t generation=o.split_resize_generation_;
  if(failure==1)o.group.id=2;
  if(failure==2)o.tabs.selected=2;
  if(failure==3)o.split_resize_group_.reset();
  if(failure==4)o.group.panes={2,1};
  if(failure==5)o.group.sizing.primary=.45;
  if(failure==6)o.board.bounds={0,0,860,762};
  if(failure==7)child_dpi=168;
  if(failure==8)dpi=child_dpi=168;
  if(failure==9)o.widget_.closed=true;
  assert(o.AdjustSplitResize(1,generation,SplitResizeKind::kPrimary,
         SplitResizeAdjustment::kSetValue,.51)==(failure==0));
  assert(o.tabs.saves==(failure==0));
  if(!failure)assert(o.tabs.saved.sizing.primary==.51);
  dpi=child_dpi=192;
 }
}
""".replace("ACTUAL", methods)
        PEER.BASE.LinksSettingsTests.compile_run(self, source, HEADERS)

    def test_shared_topology_minima_and_snap_on_real_portable_source(self):
        source = (ROOT / "platforms/desktop/prototype/Tests/split_resizing_test.cc").read_text()
        source = source.replace('"aven_desktop/split_resizing.h"', '"platforms/desktop/chromium/split_resizing.h"')
        PEER.BASE.LinksSettingsTests.compile_run(self, source, HEADERS)

    def test_actual_publication_clips_enclosing_dip_bounds_to_physical_viewport(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = PEER.method(native, "  void PublishPinnedSplitResize()")
        actual += PEER.method(native, "  uint64_t BeginPinnedSplitResize(")
        source = r"""
#include <cassert>
#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
#include <vector>
#include "platforms/windows/chromium/split_resize_native.h"
using namespace aven;
using HWND=int;using UINT=unsigned;
struct RECT{int left,top,right,bottom;};
enum class SplitResizeKind:uint32_t{kPrimary,kSecondary,kTop,kBottom,kLeft,kRight};
struct SplitResizeDisplay{SplitResizeKind kind;RECT frame;bool horizontal;double value,minimum,maximum;};
UINT dpi=192;UINT GetDpiForWindow(HWND){return dpi;}HWND GetParent(HWND){return 1;}
namespace base{int ClampRound(double v){return std::lround(v);}}
struct Widget{
 Widget*get()const{return const_cast<Widget*>(this);}
 Widget*operator->(){return this;}int GetWeakPtr()const{return 1;}
};
namespace views{HWND HWNDForWidget(Widget*){return 2;}}
struct Lease{explicit operator bool()const{return true;}};
struct Factory{Lease GetWeakPtr(){return {};}};
struct Board{gfx::Rect bounds;gfx::Rect GetLocalBounds()const{return bounds;}};
struct Area{int x,y,width,height;bool visible=true;};
struct POINT{int x,y;};
struct Intent{};
struct PinnedSplitResize{
 uint64_t ticket,serial;Intent intent;SplitResize draft;int widget;HWND viewport;
 UINT dpi;gfx::Rect bounds;RECT client,frame;POINT origin;
};
struct Api{
 gfx::Rect viewport;bool accepted=false;int calls=0;std::vector<SplitResizeDisplay>records;
 bool update(HWND,void*,uint64_t,const SplitResizeDisplay*items,size_t count){
  ++calls;records.assign(items,items+count);accepted=count>0;
  for(const auto&item:records){const auto&r=item.frame;
   accepted&=r.left>=viewport.x()&&r.top>=viewport.y()&&r.right<=viewport.right()&&r.bottom<=viewport.bottom()&&r.right>r.left&&r.bottom>r.top;
  }return accepted;
 }
};
struct Owner{
 HWND host_=1;Factory weak_factory_;Widget renderer_;Board owned_board;Board*board_=&owned_board;
 Api api;Api*pinned_split_resize_api_=&api;bool pinned_split_resize_bound_=true;
 std::optional<Intent>pinned_split_resize_subject_;uint64_t pinned_split_resize_generation_=0;
 std::optional<SplitLayout>pinned_split_resize_layout_;
 gfx::Rect pinned_split_resize_area_;UINT pinned_split_resize_dpi_=0;std::optional<PinnedSplitResize>pinned_split_resize_;
 uint64_t pinned_split_resize_ticket_=0;
 struct {void Stop(){}} pinned_split_motion_;
 bool OwnsPinnedSplitResizeCapture(uint64_t serial,HWND,bool released){return serial==9&&!released;}
 bool ScreenToClient(HWND w,POINT*p){assert(w==2);p->x-=area.x;p->y-=area.y;return true;}
 bool GetClientRect(HWND w,RECT*r){assert(w==1||w==2);*r={0,0,area.width,area.height};return true;}
 bool GetWindowRect(HWND w,RECT*r){return GetClientRect(w,r);}
 void HidePinnedSplitControls(){}
 std::optional<SplitLayout>split_layout_=SplitLayout::kSideBySide;SplitSizing split_sizing_;Area area;
 Owner(int x,int y,int width,int height,SplitLayout layout):area{x,y,width,height}{
  owned_board.bounds={0,0,static_cast<int>(std::ceil(width*96./dpi)),static_cast<int>(std::ceil(height*96./dpi))};
  api.viewport={x,y,width,height};split_layout_=layout;split_sizing_=SplitSizing::Defaults(layout);
 }
 std::optional<Intent>ReadPinnedSplitResize(){return Intent{};}
 static bool SamePinnedSplitResize(const Intent&,const Intent&,bool=false){return true;}
 void CancelPinnedSplitResize(uint64_t,bool){}void*PinnedSettingsContext(){return this;}
 std::optional<Area>ReadSettingsDockLayout(HWND){return area;}
 ACTUAL
};
int main(){
 for(const auto layout:{SplitLayout::kSideBySide,SplitLayout::kStacked,SplitLayout::kGrid}){
  for(const auto scale:{192u,120u,144u}){
   dpi=scale;Owner o(652,64,scale==192?1723:1001,scale==192?1523:761,layout);
   o.PublishPinnedSplitResize();assert(o.api.calls==1);
   assert(o.api.accepted&&"published divider escaped physical viewport");
   assert(o.api.records.size()==(layout==SplitLayout::kGrid?4u:1u));
   for(const auto&item:o.api.records){const auto&r=item.frame;
    assert(item.horizontal?r.right-r.left<=std::ceil(6.*dpi/96):r.bottom-r.top<=std::ceil(6.*dpi/96));
    auto press=[&](int x,int y){
     auto ticket=o.BeginPinnedSplitResize(1,o.pinned_split_resize_generation_,item.kind,9,{x,y},0);
     o.pinned_split_resize_.reset();return ticket;
    };
    assert(press(r.left,r.top)&&press(r.right-1,r.bottom-1));
    assert(!press(r.left-1,r.top)&&!press(r.right,r.bottom-1));
    assert(!press(r.left,r.top-1)&&!press(r.right-1,r.bottom));
    const auto original_dpi=dpi;dpi+=24;assert(!press(r.left,r.top));dpi=original_dpi;
   }
   if(layout==SplitLayout::kSideBySide)assert(o.api.records[0].frame.bottom==64+o.area.height);
   if(layout==SplitLayout::kStacked)assert(o.api.records[0].frame.right==652+o.area.width);
  }
 }
 dpi=192;Owner observed(652,64,1722,1523,SplitLayout::kSideBySide);
 assert(observed.owned_board.bounds.height()==762);
 observed.PublishPinnedSplitResize();assert(observed.api.accepted&&observed.api.records[0].frame.bottom==1587);
 const auto generation=observed.pinned_split_resize_generation_;
 observed.split_layout_=SplitLayout::kStacked;observed.PublishPinnedSplitResize();
 assert(generation+1==observed.pinned_split_resize_generation_);
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source, HEADERS)

    def test_actual_pointer_commit_cancel_and_keyboard_transactions(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        methods = "\n".join(
            PEER.method(native, marker)
            for marker in (
                "  void LayoutPanes()",
                "  void CancelPinnedSplitResize(",
                "  SplitResizeResult MovePinnedSplitResize(",
                "  bool EndPinnedSplitResize(",
                "  bool AdjustPinnedSplitResize(",
            )
        )
        source = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <ranges>
#include <utility>
#include "platforms/windows/chromium/split_resize_native.h"
using namespace aven;
using HWND=int;struct POINT{int x,y;};
enum class SplitResizeKind:uint32_t{kPrimary,kSecondary,kTop,kBottom,kLeft,kRight};
struct SplitResizeResult{bool accepted=false,snapped=false;};
struct Lease{std::shared_ptr<bool>alive;explicit operator bool()const{return *alive;}};
struct Factory{std::shared_ptr<bool>alive=std::make_shared<bool>(true);
 ~Factory(){*alive=false;}Lease GetWeakPtr(){return {alive};}};
struct Intent{std::optional<SplitSizing>sizing=SplitSizing{};int revision=1,document=1,selection=1;};
struct Board{gfx::Rect bounds{0,0,900,600};gfx::Rect GetLocalBounds()const{return bounds;}};
struct Widget{
 bool closed=false;int flushes=0;std::function<void()> flush;
 bool IsClosed()const{return closed;}
 void LayoutRootViewIfNecessary(){++flushes;const auto callback=flush;callback();}
};
namespace views{HWND HWNDForWidget(Widget*){return 2;}}
struct WidgetWeak{
 Widget*ptr=nullptr;explicit operator bool()const{return ptr!=nullptr;}
 Widget*get()const{return ptr;}Widget*operator->()const{return ptr;}
};
struct View{
 gfx::Rect bounds;std::function<void(gfx::Rect)> changed;
 gfx::Rect GetLocalBounds()const{return {0,0,bounds.width(),bounds.height()};}
 void SetBoundsRect(gfx::Rect next){bounds=next;if(changed)changed(next);}
};
struct Pane{View*frame;View*web;View*selection;};
struct Drop{gfx::Rect bounds;};
struct Motion{void Stop(){}};
struct DeveloperCaptureState{uint64_t serial;};
constexpr int kCaptureClosed = 6;
struct Resize{WidgetWeak widget;gfx::Rect bounds{0,0,900,600};uint64_t ticket=7,serial=9;Intent intent;SplitResize draft;
 unsigned dpi=192;POINT origin{900,0};Resize():draft(SplitLayout::kSideBySide,SplitDividers({0,0,900,600},SplitLayout::kSideBySide,{}).front(),{}){}};
struct Api{int invalidations=0;void invalidate(HWND,void*,uint64_t){++invalidations;}};
struct Owner{
 struct {bool active()const{return false;}}website_fullscreen_;
 void LayoutWebsite(){assert(false);}
 HWND host_=1;Factory weak_factory_;Board owned_board;Board*board_=&owned_board;Api api;Api*pinned_split_resize_api_=&api;
 std::optional<Resize>pinned_split_resize_=Resize{};std::optional<Intent>pinned_split_resize_subject_=Intent{};
 uint64_t pinned_split_resize_generation_=3;std::optional<SplitLayout>split_layout_=SplitLayout::kSideBySide;SplitSizing split_sizing_;
 unsigned pinned_split_resize_dpi_=192;unsigned GetDpiForWindow(HWND)const{return 192;}
 bool captured=true,current=true,retire_capture=false,retire_layout=false,refuse_save=false,capture_active=false;
 Widget widget,replacement;WidgetWeak renderer_{&widget};
 std::optional<Drop>pinned_split_drop_;
 bool pinned_split_preview_=false,pinned_split_reconcile_=false;
 Motion pinned_split_motion_;
 View frame[4],web[4],selection[4];Pane panes_[4]{};
 gfx::Rect native[4];std::function<void()> after_flush,on_publish;
 std::vector<int> events;
 int saves=0,layouts=0;bool restore_focus=false;SplitSizing committed;std::vector<gfx::Rect>frames;
 Owner(){
  pinned_split_resize_->widget=renderer_;
  frames.resize(4);
  for(size_t i=0;i<4;++i){
   panes_[i]={&frame[i],&web[i],&selection[i]};
   frame[i].changed=[this,i](gfx::Rect r){frames[i]=r;if(i==0)++layouts;};
   web[i].changed=[this](gfx::Rect){events.push_back(1);if(retire_layout)*weak_factory_.alive=false;};
  }
  widget.flush=[this]{
   for(size_t i=0;i<4;++i)native[i]=web[i].bounds;
   events.push_back(2);
   const auto callback=after_flush;if(callback)callback();
  };
 }
 bool HoldSplitRearrangement(const std::vector<gfx::Rect>&)const{return false;}
 void LayoutPaneContents(size_t index){
  const auto life=weak_factory_.GetWeakPtr();
  const auto bounds=frame[index].GetLocalBounds();
  web[index].SetBoundsRect(bounds);
  if(life)selection[index].SetBoundsRect(bounds);
 }
 // Model the active resize check in CurrentCapture independently of pointer capture.
 std::optional<DeveloperCaptureState> capture_;
 bool retire_on_capture_close = false;
 bool CurrentCapture(uint64_t serial) const {
  assert(capture_ && capture_->serial == serial);
  return !pinned_split_resize_;
 }
 void EndDeveloperCapture() {
  assert(capture_);
  capture_.reset();
  events.push_back(kCaptureClosed);
  if (retire_on_capture_close) *weak_factory_.alive = false;
 }
 void LayoutReader() { assert(*weak_factory_.alive); }
 void CancelPinnedSplitDrop(uint64_t,bool){}
 bool pdf_shown_=false;
 struct windows{static bool ActivePdf(int){return false;}};
 int active()const{return 0;}
 void QueuePdf(){assert(false);}
 void PublishFolioTabs(bool){}
 void PublishPinnedSplitControls(){events.push_back(3);}
 void PublishPinnedSplitResize(){events.push_back(4);if(on_publish)on_publish();}
 void RefreshSplitCommandPreview(){events.push_back(5);}
 void*PinnedSettingsContext(){return this;}HWND GetCapture(){return capture_active?2:0;}
 bool OwnsPinnedSplitResizeCapture(uint64_t serial,HWND,bool){if(retire_capture)*weak_factory_.alive=false;return captured&&serial==9;}
 bool CurrentPinnedSplitResize(){return current;}
 std::optional<Intent>ReadPinnedSplitResize(){return current?std::optional(Intent{}):std::nullopt;}
 static bool SamePinnedSplitResize(const Intent&a,const Intent&b){return a.revision==b.revision&&a.document==b.document&&a.selection==b.selection;}
 bool CommitPinnedSplitResize(Intent intent,bool focus){++saves;restore_focus=focus;if(refuse_save){LayoutPanes();return false;}committed=*intent.sizing;split_sizing_=committed;LayoutPanes();return true;}
ACTUAL
};
int main(){
 Owner idle;
 idle.pinned_split_resize_.reset();
 idle.capture_ = DeveloperCaptureState{41};
 idle.LayoutPanes();
 assert(idle.capture_ && idle.capture_->serial == 41);
 for (bool retire : {false, true}) {
  Owner x;
  x.capture_ = DeveloperCaptureState{41};
  x.retire_on_capture_close = retire;
  auto move = x.MovePinnedSplitResize(1,7,9,{1080,0},0,false);
  assert(move.accepted == !retire && !x.capture_ && x.saves == 0);
  if (retire)
   assert((x.events == std::vector<int>{1,1,kCaptureClosed}));
  else
   assert((x.events == std::vector<int>{1,1,kCaptureClosed,2,4}));
 }
 Owner o;auto moved=o.MovePinnedSplitResize(1,7,9,{1080,0},0,false);assert(moved.accepted&&!moved.snapped&&o.saves==0&&o.layouts==1);
 assert((o.events==std::vector<int>{1,1,2,4}));
 assert(o.widget.flushes==1&&o.native[0]==o.web[0].bounds&&o.native[1]==o.web[1].bounds);
 assert(o.frames[0].width()>447&&o.pinned_split_resize_->draft.sizing.primary>.5);
 auto snap=o.MovePinnedSplitResize(1,7,9,{900,0},0,false);assert(snap.accepted&&snap.snapped);
 assert(!o.MovePinnedSplitResize(1,7,9,{920,0},0,false).snapped); //10DIP remains snapped.
 assert(o.pinned_split_resize_->draft.sizing.primary==.5);
 assert(o.EndPinnedSplitResize(1,7,9,{900,0},0)&&o.saves==1&&!o.pinned_split_resize_&&o.restore_focus);
 assert(!o.EndPinnedSplitResize(1,7,9,{900,0},0)&&o.saves==1);
 Owner cancel;cancel.MovePinnedSplitResize(1,7,9,{1100,0},0,false);cancel.CancelPinnedSplitResize(8);assert(cancel.pinned_split_resize_);
 cancel.CancelPinnedSplitResize(9);assert(!cancel.pinned_split_resize_&&cancel.saves==0&&cancel.api.invalidations==1&&cancel.frames[0].width()==447);
 assert(!cancel.MovePinnedSplitResize(1,7,9,{1200,0},0,false).accepted&&cancel.saves==0);
 for(int failure=0;failure<5;++failure){Owner x;if(failure==0)x.captured=false;if(failure==1)x.current=false;if(failure==2)x.retire_capture=true;if(failure==3)x.retire_layout=true;if(failure==4)x.refuse_save=true;
  assert(!x.EndPinnedSplitResize(1,7,9,{1100,0},0));assert(x.saves==(failure==4?1:0));}
 for(int reentry=0;reentry<5;++reentry){
  Owner x;
  x.after_flush=[&]{
   switch(reentry){
    case 0:x.CancelPinnedSplitResize(9,false);break;
    case 1:*x.weak_factory_.alive=false;break;
    case 2:x.renderer_={&x.replacement};break;
    case 3:++x.pinned_split_resize_->serial;break;
    case 4:++x.pinned_split_resize_->ticket;break;
   }
  };
  assert(!x.MovePinnedSplitResize(1,7,9,{1080,0},0,false).accepted);
  assert((x.events==std::vector<int>{1,1,2}));
 }
 auto deleted=std::make_unique<Owner>();
 deleted->after_flush=[&]{deleted.reset();};
 assert(!deleted->MovePinnedSplitResize(1,7,9,{1080,0},0,false).accepted);
 assert(!deleted);
 Owner boundary;boundary.current=false;
 assert(!boundary.MovePinnedSplitResize(1,7,9,{1080,0},0,false).accepted);
 assert(boundary.widget.flushes==0&&!boundary.pinned_split_resize_);
 assert((boundary.events==std::vector<int>{1,1,3,4,5}));
 Owner invalidated;
 invalidated.web[0].changed=[&](gfx::Rect){invalidated.CancelPinnedSplitResize(9,false);};
 assert(!invalidated.MovePinnedSplitResize(1,7,9,{1080,0},0,false).accepted);
 assert((invalidated.events==std::vector<int>{1})&&invalidated.widget.flushes==0);
 Owner during_publish;
 during_publish.on_publish=[&]{during_publish.CancelPinnedSplitResize(9,false);};
 assert(!during_publish.MovePinnedSplitResize(1,7,9,{1080,0},0,false).accepted);
 assert((during_publish.events==std::vector<int>{1,1,2,4}));
 Owner stale;assert(!stale.MovePinnedSplitResize(2,7,9,{1000,0},0,false).accepted);assert(!stale.MovePinnedSplitResize(1,8,9,{1000,0},0,false).accepted);assert(!stale.MovePinnedSplitResize(1,7,10,{1000,0},0,false).accepted);assert(stale.saves==0);
 Owner mismatched;mismatched.pinned_split_resize_.reset();mismatched.pinned_split_resize_dpi_=168;
 assert(!mismatched.AdjustPinnedSplitResize(1,3,SplitResizeKind::kPrimary,SplitResizeAdjustment::kIncrement,0));
 assert(mismatched.saves==0);
 Owner key;key.pinned_split_resize_.reset();assert(key.AdjustPinnedSplitResize(1,3,SplitResizeKind::kPrimary,SplitResizeAdjustment::kIncrement,0));assert(key.saves==1&&!key.restore_focus&&key.committed.primary>.5);
 key.pinned_split_resize_subject_->document=2;assert(!key.AdjustPinnedSplitResize(1,3,SplitResizeKind::kPrimary,SplitResizeAdjustment::kIncrement,0)&&key.saves==1);
 Owner range;range.pinned_split_resize_.reset();assert(!range.AdjustPinnedSplitResize(1,2,SplitResizeKind::kPrimary,SplitResizeAdjustment::kSetValue,.3));assert(!range.AdjustPinnedSplitResize(1,3,SplitResizeKind::kPrimary,SplitResizeAdjustment::kSetValue,0));assert(!range.AdjustPinnedSplitResize(1,3,SplitResizeKind::kRight,SplitResizeAdjustment::kSetValue,.3));assert(range.saves==0);
 assert(range.AdjustPinnedSplitResize(1,3,SplitResizeKind::kPrimary,SplitResizeAdjustment::kSetValue,.3)&&range.saves==1);
 Owner grid;grid.pinned_split_resize_.reset();grid.split_layout_=SplitLayout::kGrid;grid.split_sizing_={.5,.5,.5,1};
 assert(grid.AdjustPinnedSplitResize(1,3,SplitResizeKind::kPrimary,SplitResizeAdjustment::kSetValue,.5));assert(grid.committed.axis==0&&grid.restore_focus&&SplitDividers(grid.board_->GetLocalBounds(),*grid.split_layout_,grid.committed).size()==4);
 for(bool arrow:{false,true}){Owner shrink;shrink.pinned_split_resize_.reset();shrink.split_sizing_={.2};shrink.owned_board.bounds={0,0,500,600};
  const auto dividers=SplitDividers(shrink.board_->GetLocalBounds(),*shrink.split_layout_,shrink.split_sizing_);assert(dividers.size()==1&&shrink.split_sizing_.primary<dividers[0].minimum&&shrink.saves==0);
  assert(ResizedSplitFrames(shrink.board_->GetLocalBounds(),*shrink.split_layout_,shrink.split_sizing_)[0].width()<160);
  assert(shrink.AdjustPinnedSplitResize(1,3,SplitResizeKind::kPrimary,arrow?SplitResizeAdjustment::kIncrement:SplitResizeAdjustment::kSetValue,.25));
  assert(shrink.saves==1&&ResizedSplitFrames(shrink.board_->GetLocalBounds(),*shrink.split_layout_,shrink.committed)[0].width()==160);
 }
}
""".replace("ACTUAL", methods)
        PEER.BASE.LinksSettingsTests.compile_run(self, source, HEADERS)

    def test_actual_windows_pair_gate_refuses_either_missing_symbol(self):
        native = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        start = native.index("  bool ApplySplit(RegularSplitIntent& intent,")
        block = PEER.method(native[start:], "    if (intent.sizing) {")
        source = r"""
#include <cassert>
#include <cstdint>
#include <optional>
#include <string>
#define BUILDFLAG(x) x
#define IS_WIN 1
constexpr int AVEN_SPLIT_COMMIT=1,AVEN_SPLIT_VALIDATE=0,AVEN_WORKSPACE_OK=0;
int calls=0;int Write(void*,void*,int,const char*,const char*,const char*,double,double,double,int,uint64_t*,uint64_t*){++calls;return 0;}
struct SplitSizing{double primary=.5,secondary=.5,tertiary=.5;int axis=0;};
struct RegularSplitIntent{std::optional<SplitSizing>sizing=SplitSizing{};std::string space,selected,target;uint64_t workspace_revision=0,rows_revision=0;};
struct Window{struct Handle{void*get()const{return nullptr;}}handle;};
struct Owner{bool split_sizing_=true;decltype(&Write)resize_split_=Write;void*workspace_=nullptr;
 bool Apply(RegularSplitIntent&intent,bool commit,const Window*window,std::u16string*save_error=nullptr){ACTUAL return false;}};
int main(){RegularSplitIntent i;Owner both;assert(both.Apply(i,false,nullptr)&&calls==1);
 Owner reader;reader.split_sizing_=false;assert(!reader.Apply(i,false,nullptr)&&calls==1);
 Owner writer;writer.resize_split_=nullptr;assert(!writer.Apply(i,false,nullptr)&&calls==1);
 i.sizing.reset();assert(!both.Apply(i,false,nullptr)&&calls==1);}
""".replace("ACTUAL", block)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_current_rejects_geometry_widget_document_and_retirement_changes(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = PEER.method(native, "  bool CurrentPinnedSplitResize()")
        source = r"""
#include <cassert>
#include <cstdint>
#include <optional>
struct Rect{int value=1;bool operator==(const Rect&)const=default;};using RECT=Rect;using HWND=int;using UINT=unsigned;
struct Widget{bool closed=false;bool IsClosed()const{return closed;}};
struct Weak{Widget*ptr=nullptr;explicit operator bool()const{return ptr!=nullptr;}Widget*get()const{return ptr;}Widget*operator->()const{return ptr;}};
struct Board{Rect bounds;Rect GetLocalBounds()const{return bounds;}};
struct Lease{bool*alive;explicit operator bool()const{return *alive;}};
struct Factory{bool alive=true;Lease GetWeakPtr(){return {&alive};}};
struct Intent{int version=1;};
int parent=1,viewport=2;UINT dpi=192;Rect client,frame;
HWND GetParent(HWND){return parent;}UINT GetDpiForWindow(HWND){return dpi;}
bool GetClientRect(HWND,RECT*r){*r=client;return true;}bool GetWindowRect(HWND,RECT*r){*r=frame;return true;}
bool EqualRect(const RECT*a,const RECT*b){return *a==*b;}
namespace views{HWND HWNDForWidget(Widget*){return viewport;}}
struct Saved{Weak widget;Rect bounds,client,viewport_frame;HWND viewport=2;UINT dpi=192;uint64_t ticket=7;Intent intent;};
struct Owner{
 Widget widget;Weak renderer_{&widget};Board board;Board*board_=&board;HWND host_=1;Factory weak_factory_;
 std::optional<Saved>pinned_split_resize_;bool retired=false,replaced=false,stale=false;
 Owner(){Saved s;s.widget={&widget};pinned_split_resize_=s;}
 std::optional<Intent>ReadPinnedSplitResize(){if(retired)weak_factory_.alive=false;if(replaced)++pinned_split_resize_->ticket;return Intent{stale?2:1};}
 static bool SamePinnedSplitResize(const Intent&a,const Intent&b){return a.version==b.version;}
ACTUAL
};
int main(){Owner good;assert(good.CurrentPinnedSplitResize());
 for(int cause=0;cause<10;++cause){parent=1;viewport=2;dpi=192;client={};frame={};Owner o;
 switch(cause){case 0:o.widget.closed=true;break;case 1:o.renderer_={};break;case 2:o.board.bounds.value=2;break;case 3:parent=3;break;case 4:dpi=96;break;case 5:client.value=2;break;case 6:frame.value=2;break;case 7:o.stale=true;break;case 8:o.retired=true;break;case 9:o.replaced=true;break;}
 assert(!o.CurrentPinnedSplitResize());}
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_subject_comparison_rejects_revision_document_and_owner_changes(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = PEER.method(native, "  static bool SamePinnedSplitResize(")
        source = r"""
#include <cassert>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>
struct Weak{int value=1;int get()const{return value;}explicit operator bool()const{return value!=0;}};
struct Document{int frame=1;const int*AsRenderFrameHostIfValid()const{static int frames[3];return frame?&frames[frame]:nullptr;}};
struct Source{Weak owner,page;Document document;std::string id="id",profile="profile",url="url";int navigation=1;};
struct RegularSplitIntent{std::string space="space",selected="page",target="group";uint64_t workspace_revision=1,rows_revision=2;std::optional<int>sizing=3;std::vector<std::string>profiles{"profile"};std::vector<Source>sources{Source{}};};
struct Owner{ACTUAL};
int main(){RegularSplitIntent a,b;assert(Owner::SamePinnedSplitResize(a,b));
 for(int change=0;change<12;++change){b=a;switch(change){case0:++b.workspace_revision;break;case1:++b.rows_revision;break;case2:b.selected="other";break;case3:b.target="other";break;case4:b.space="other";break;case5:b.sizing=4;break;case6:b.sources[0].document.frame=2;break;case7:b.sources[0].page.value=2;break;case8:b.sources[0].owner.value=2;break;case9:b.sources[0].profile="other";break;case10:++b.sources[0].navigation;break;case11:b.sources.clear();break;}assert(!Owner::SamePinnedSplitResize(a,b));}
 b=a;++b.workspace_revision;++b.rows_revision;b.sizing=4;
 assert(Owner::SamePinnedSplitResize(a,b,true)&&!Owner::SamePinnedSplitResize(a,b));
 b.sources[0].document.frame=2;assert(!Owner::SamePinnedSplitResize(a,b,true));
 b.sources[0].document.frame=1;b.target="other";assert(!Owner::SamePinnedSplitResize(a,b,true));
 a.sources[0].document.frame=0;assert(!Owner::SamePinnedSplitResize(a,a));
}
""".replace("ACTUAL", actual).replace("case", "case ")
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
