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
    "aven_desktop/split_frames.h": '#include "platforms/desktop/chromium/split_frames.h"\n',
}


class SplitResizeNativeTests(unittest.TestCase):
    def test_shared_topology_minima_and_snap_on_real_portable_source(self):
        source = (ROOT / "platforms/desktop/prototype/Tests/split_resizing_test.cc").read_text()
        source = source.replace('"aven_desktop/split_resizing.h"', '"platforms/desktop/chromium/split_resizing.h"')
        PEER.BASE.LinksSettingsTests.compile_run(self, source, HEADERS)

    def test_actual_publication_clips_enclosing_dip_bounds_to_physical_viewport(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = PEER.method(native, "  void PublishPinnedSplitResize()")
        source = r"""
#include <cassert>
#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
#include <vector>
#include "platforms/desktop/chromium/split_resizing.h"
using namespace aven;
using HWND=int;using UINT=unsigned;
struct RECT{int left,top,right,bottom;};
enum class SplitResizeKind:uint32_t{kPrimary,kSecondary,kTop,kBottom,kLeft,kRight};
struct SplitResizeDisplay{SplitResizeKind kind;RECT frame;bool horizontal;double value,minimum,maximum;};
UINT dpi=192;UINT GetDpiForWindow(HWND){return dpi;}HWND GetParent(HWND){return 1;}
namespace base{int ClampRound(double v){return std::lround(v);}}
struct Widget{Widget*get(){return this;}};namespace views{HWND HWNDForWidget(Widget*){return 2;}}
struct Lease{explicit operator bool()const{return true;}};
struct Factory{Lease GetWeakPtr(){return {};}};
struct Board{gfx::Rect bounds;gfx::Rect GetLocalBounds()const{return bounds;}};
struct Area{int x,y,width,height;bool visible=true;};
struct Intent{};struct Draft{SplitSizing sizing;};struct Resize{Draft draft;};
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
 gfx::Rect pinned_split_resize_area_;UINT pinned_split_resize_dpi_=0;std::optional<Resize>pinned_split_resize_;
 std::optional<SplitLayout>split_layout_=SplitLayout::kSideBySide;SplitSizing split_sizing_;Area area;
 Owner(int x,int y,int width,int height,SplitLayout layout):area{x,y,width,height}{
  owned_board.bounds={0,0,static_cast<int>(std::ceil(width*96./dpi)),static_cast<int>(std::ceil(height*96./dpi))};
  api.viewport={x,y,width,height};split_layout_=layout;split_sizing_=SplitSizing::Defaults(layout);
 }
 std::optional<Intent>ReadPinnedSplitResize(){return Intent{};}
 static bool SamePinnedSplitResize(const Intent&,const Intent&){return true;}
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
   }
   if(layout==SplitLayout::kSideBySide)assert(o.api.records[0].frame.bottom==64+o.area.height);
   if(layout==SplitLayout::kStacked)assert(o.api.records[0].frame.right==652+o.area.width);
  }
 }
 dpi=192;Owner observed(652,64,1722,1523,SplitLayout::kSideBySide);
 assert(observed.owned_board.bounds.height()==762);
 observed.PublishPinnedSplitResize();assert(observed.api.accepted&&observed.api.records[0].frame.bottom==1587);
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
#include "platforms/desktop/chromium/split_resizing.h"
using namespace aven;
using HWND=int;struct POINT{int x,y;};
enum class SplitResizeKind:uint32_t{kPrimary,kSecondary,kTop,kBottom,kLeft,kRight};
enum class SplitResizeAdjustment:uint32_t{kIncrement,kDecrement,kSetValue};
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
struct Resize{WidgetWeak widget;gfx::Rect bounds{0,0,900,600};uint64_t ticket=7,serial=9;Intent intent;SplitResize draft;
 unsigned dpi=192;POINT origin{900,0};Resize():draft(SplitLayout::kSideBySide,SplitDividers({0,0,900,600},SplitLayout::kSideBySide,{}).front(),{}){}};
struct Api{int invalidations=0;void invalidate(HWND,void*,uint64_t){++invalidations;}};
struct Owner{
 HWND host_=1;Factory weak_factory_;Board owned_board;Board*board_=&owned_board;Api api;Api*pinned_split_resize_api_=&api;
 std::optional<Resize>pinned_split_resize_=Resize{};std::optional<Intent>pinned_split_resize_subject_=Intent{};
 uint64_t pinned_split_resize_generation_=3;std::optional<SplitLayout>split_layout_=SplitLayout::kSideBySide;SplitSizing split_sizing_;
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
 void CancelPinnedSplitDrop(uint64_t,bool){}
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
 a.sources[0].document.frame=0;assert(!Owner::SamePinnedSplitResize(a,a));
}
""".replace("ACTUAL", actual).replace("case", "case ")
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
