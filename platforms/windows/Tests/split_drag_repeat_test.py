"""Actual PreviewPinnedSplitDrop body with controlled repeat-preview dependencies.

Compiler execution is separate from authoring. This peer does not model mounted
Views, real capture/focus, renderer paint, or Windows runtime acceptance.
"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("split_drag_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitDragRepeatTests(unittest.TestCase):
    def test_actual_preview_retains_only_current_owned_detached_page(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = PEER.method(native, "uint64_t PreviewPinnedSplitDrop(")
        source = (
            r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
struct Log{template<class T>Log&operator<<(const T&){return *this;}};
Log VLOG(int){return {};}
struct WindowHandle {}; using HWND=WindowHandle*;
WindowHandle owner_handle, viewport_handle;using UINT=unsigned;struct POINT{int x,y;};
HWND GetCapture(){return &owner_handle;}unsigned GetWindowThreadProcessId(HWND,void*){return 1;}unsigned GetCurrentThreadId(){return 1;}
UINT dpi=96;UINT GetDpiForWindow(HWND){return dpi;}HWND GetParent(HWND){return &owner_handle;}bool IsWindowVisible(HWND){return true;}bool ScreenToClient(HWND,POINT*){return true;}
struct RECT {int left,top,right,bottom;};
bool GetClientRect(HWND,RECT* rect){*rect={0,0,1500,1000};return true;}
bool PtInRect(const RECT* r,POINT p){return p.x>=0&&p.x<r->right&&p.y>=0&&p.y<r->bottom;}
namespace base{int ClampFloor(double value){return static_cast<int>(__builtin_floor(value));}
int ClampRound(double v){return static_cast<int>(__builtin_round(v));} }
namespace gfx{
struct Point{int x,y;Point(int a,int b):x(a),y(b){}};struct Size{int w=300,h=400;};
struct Rect{int id=0;bool operator==(const Rect&)const=default;Size size()const{return {};}};
}
namespace views{
struct Layer{void SetFillsBoundsOpaquely(bool){}};struct AX{void SetIsIgnored(bool){}};
struct Label{Layer layer_;AX ax;bool visible=false;gfx::Rect rect;explicit Label(const char16_t*){}void SetVisible(bool v){visible=v;}bool GetVisible(){return visible;}void SetPaintToLayer(){}Layer*layer(){return &layer_;}void SetCanProcessEventsWithinSubtree(bool){}AX&GetViewAccessibility(){return ax;}void SetBackground(int){}template<class T>void SetBorder(T){}void SetText(const char16_t*){}void SetBoundsRect(gfx::Rect r){rect=r;}};
int CreateRoundedRectBackground(int,int,int){return 0;}
struct Widget{Widget*GetWeakPtr(){return this;}};HWND HWNDForWidget(Widget*){return &viewport_handle;}
}
namespace ui{constexpr int kColorSysSurface=0;}namespace appearance{constexpr int kPageCornerRadius=8;}
struct SplitDropBorder{};constexpr size_t kSplitLimit=4;
enum class SplitLayout{kSideBySide,kStacked};struct SplitSizing{static int Defaults(SplitLayout){return 0;}};
struct Page{std::string id;};struct Web{Page*page=nullptr;Page*web_contents(){return page;}};
struct WidgetRef{views::Widget*p=nullptr;WidgetRef()=default;WidgetRef(views::Widget*v):p(v){}explicit operator bool()const{return p;}views::Widget*get()const{return p;}};
struct Lease{std::shared_ptr<bool>alive;explicit operator bool()const{return *alive;}};
struct Factory{std::shared_ptr<bool>alive=std::make_shared<bool>(true);Lease GetWeakPtr(){return {alive};}};
struct Intent{int workspace_revision=1,rows_revision=1;};
struct Plan{SplitLayout layout=SplitLayout::kSideBySide;std::vector<std::string>panes{"a","b"};gfx::Rect frame;std::optional<int>sizing=0;};
struct PinnedSplitDrop{uint64_t serial,ticket,row_ticket;HWND capture;WidgetRef widget;std::string ui_id;gfx::Rect bounds;Intent intent;bool released;};
struct PageRef{Page*value=nullptr;PageRef()=default;PageRef(Page*page):value(page){}Page*get()const{return value;}operator Page*()const{return value;}};
struct Preview{std::optional<size_t>pane=0;PageRef page;views::Widget*renderer=nullptr;bool current=true;};
struct Board{gfx::Rect GetLocalBounds(){return {};}std::unique_ptr<views::Label>slot;views::Label*AddChildView(std::unique_ptr<views::Label>v){slot=std::move(v);return slot.get();}};
std::vector<gfx::Rect>ResizedSplitFrames(gfx::Rect,SplitLayout,int){return {{0},{1}};}
struct Owner{
 Factory weak_factory_;HWND host_=&owner_handle;struct Shape {
  int left, right;
  bool Contains(int x, int y) const { return x >= left && x < right && y >= 0 && y < 600; }
 };
 std::optional<Shape> sidebar_page_shape_;
 UINT sidebar_page_shape_dpi_ = 96;
 bool pinned_split_drop_bound_=true;uint64_t pinned_split_ticket_=0;
 struct Api{bool captured(HWND,void*,uint64_t,HWND,bool){return true;}}api;Api*pinned_split_drop_api_=&api;
 Board board;Board*board_=&board;std::unique_ptr<views::Widget>renderer_=std::make_unique<views::Widget>();
 Page first{"a"},second{"b"};std::array<Web,2>webs{{{&first},{&second}}};struct Pane{Web*web;};std::array<Pane,2>panes_{{{&webs[0]},{&webs[1]}}};
 std::optional<PinnedSplitDrop>pinned_split_drop_;std::shared_ptr<Preview>pinned_split_preview_;views::Label*pinned_split_slot_=nullptr;
 std::optional<SplitLayout>split_layout_=SplitLayout::kSideBySide;int split_sizing_=0,cancels=0,shows=0;std::function<void()>on_current;
 bool CanPresentPinnedSplit(){return true;}bool SupportsRegularSplitDrop(){return true;}bool RecentTabsComposition(bool){return false;}void*PinnedSettingsContext(){return nullptr;}
 bool ValidateRegularSplitDrop(const Intent&){return true;}
 std::optional<std::string>PinnedSplitDropTab(const char*,uint64_t){return "a";}
 struct Group{std::vector<std::shared_ptr<Page>>pages;};std::optional<Group>GetActiveSplit(){return Group{{std::shared_ptr<Page>(&first,[](Page*){}),std::shared_ptr<Page>(&second,[](Page*){})}};}
 Page*active(){return &first;}std::string SidebarPageTabID(Page*p){return p->id;}
 gfx::Point sample{0,0};std::optional<Plan>PreviewSplitDrop(const std::string&,gfx::Point point,gfx::Rect,const std::vector<std::string>&,std::optional<SplitLayout>,int){sample=point;return Plan{};}
 std::optional<Intent>PrepareRegularSplitDrop(const std::string&,SplitLayout,const std::vector<std::string>&){return Intent{};}
 int restores=0;bool RestorePinnedSplitDragLayout(){++restores;return true;}
 bool CurrentPinnedSplitDragPreview(){auto saved=pinned_split_preview_;bool valid=saved&&saved->current&&saved->renderer==renderer_.get();if(on_current)on_current();return valid;}
 bool ShowPinnedSplitDragPreview(const std::string&,uint64_t,POINT,gfx::Size){++shows;if(!pinned_split_preview_){pinned_split_preview_=std::make_shared<Preview>();pinned_split_preview_->page=&first;pinned_split_preview_->renderer=renderer_.get();webs[0].page=nullptr;}return true;}
 void CancelPinnedSplitDrop(uint64_t,bool){++cancels;if(pinned_split_preview_)webs[0].page=pinned_split_preview_->page;pinned_split_preview_.reset();pinned_split_drop_.reset();}
 void AnimatePinnedSplitFrames(std::array<gfx::Rect,kSplitLimit>,bool,gfx::Rect){}
"""
            + actual
            + r"""
};
int main(){
 for (bool left : {false, true}) {
  dpi = 144;
  const int covered = left ? 299 : 1200, visible = left ? 300 : 1199;
  Owner o;
  o.sidebar_page_shape_dpi_ = dpi;
  o.sidebar_page_shape_ = left ? Owner::Shape{200,1000} : Owner::Shape{0,800};
  auto preview = [&](int x, bool up = false, uint64_t row = 0) {
    return o.PreviewPinnedSplitDrop(o.host_, "a", row, 7, {x, 100}, up);
  };
  assert(!preview(covered) && !o.shows);
  assert(preview(visible) && o.shows == 1);
  assert(!preview(covered) && o.restores == 1 && o.pinned_split_drop_);
  assert(!preview(covered, true) && o.restores == 2 && !o.pinned_split_drop_->released);
  o.CancelPinnedSplitDrop(7, false);
  assert(preview(visible, false, 41));
  assert(!preview(covered, true, 41) && !o.pinned_split_drop_ && !o.pinned_split_preview_);
  // During dismissal the retained shape still excludes the covered edge.
  assert(!preview(covered));
  o.sidebar_page_shape_.reset();
  assert(preview(covered));
  o.sidebar_page_shape_ = Owner::Shape{0,1000};
  o.sidebar_page_shape_dpi_ = 96;
  assert(!preview(visible, true) && !o.pinned_split_drop_);
 }
 dpi = 240;
 {Owner o;
  // At 250%, rounding the last physical pixel to nearest would miss the board.
  assert(o.PreviewPinnedSplitDrop(o.host_, "a", 0, 7, {1499,999}, false));
  assert(o.sample.x==599 && o.sample.y==399);
  o.CancelPinnedSplitDrop(7,false);
  for(auto outside:{POINT{-1,2},POINT{2,-1},POINT{1500,2},POINT{2,1000}}) {
   assert(!o.PreviewPinnedSplitDrop(o.host_, "a", 0, 7, outside, false));
   assert(o.PreviewPinnedSplitDrop(o.host_, "a", 0, 7, {0,2}, false));
   assert(!o.PreviewPinnedSplitDrop(o.host_, "a", 0, 7, outside, true));
   assert(o.pinned_split_drop_&&!o.pinned_split_drop_->released);
   o.CancelPinnedSplitDrop(7,false);
  }
 }
 dpi = 96;
 {Owner o;for(int n=0;n<4;++n)assert(o.PreviewPinnedSplitDrop(&owner_handle,"a",0,7,{10+n,20},false));assert(o.shows==4&&!o.webs[0].page&&o.pinned_split_preview_->page==&o.first&&!o.cancels);o.CancelPinnedSplitDrop(7,false);assert(o.webs[0].page==&o.first);}
 {Owner o;o.webs[0].page=nullptr;assert(!o.PreviewPinnedSplitDrop(&owner_handle,"a",0,7,{10,20},false)&&o.cancels==1&&!o.shows);}
 for(int mode=0;mode<5;++mode){Owner o;assert(o.PreviewPinnedSplitDrop(&owner_handle,"a",0,7,{10,20},false));auto saved=o.pinned_split_preview_;
  if(mode==0)saved->current=false;
  if(mode==1)saved->pane=1;
  if(mode==2)saved->renderer=nullptr;
  if(mode==3)o.on_current=[&]{o.pinned_split_preview_=std::make_shared<Preview>();};
  if(mode==4)o.on_current=[&]{*o.weak_factory_.alive=false;};
  assert(!o.PreviewPinnedSplitDrop(&owner_handle,"a",0,7,{11,21},false));assert(o.shows==1);if(mode==4)assert(!o.cancels);else assert(o.cancels==1);
 }
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
