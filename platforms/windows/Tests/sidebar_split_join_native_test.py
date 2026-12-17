"""Compile actual Sidebar join source admission against the existing controlled peers.

This checks captured-source refusal, not real Windows pointer or document lifetime.
"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("owning_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SidebarSplitJoinNativeTests(unittest.TestCase):
    def test_drag_scroll_uses_only_the_visible_list_edges(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        source = r"""
#include <algorithm>
#include <cassert>
namespace Windows::Foundation {
struct Point { float X, Y; };
struct Rect { float X, Y, Width, Height; };
}
STEP
int main() {
  for (float h : {36.f, 128.f, 800.f}) {
    Windows::Foundation::Rect clip{15, 90, 240, h};
    auto step = [&](float y) { return DragScrollStep({30, 90+y}, clip); };
    assert(step(-1)==0 && step(h)==0);
    assert(step(0)<step(7) && step(7)<0);
    assert(step(h-1)>step(h-7) && step(h-7)>0);
    assert(step(h/2)==0 && step(3)==-step(h-3));
    assert(DragScrollStep({14, 91}, clip)==0);
    assert(DragScrollStep({255, 91}, clip)==0);
    Windows::Foundation::Rect strip{90, 15, h, 240};
    for (float x : {-1.f, 0.f, 7.f, h/2, h-1, h})
      assert(DragScrollStep({90+x, 30}, strip, true)==step(x));
    assert(DragScrollStep({91, 14}, strip, true)==0);
    assert(DragScrollStep({91, 255}, strip, true)==0);
  }
  assert(DragScrollStep({10, 0}, {0, 0, 20, 0})==0);
}
"""
        source = source.replace("STEP", PEER.method(sidebar, "static double DragScrollStep("))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_folder_preview_respects_disclosure_and_escape_ownership(self):
        preview = (ROOT / "platforms/windows/WinUI/FolderPreview.h").read_text()
        source = r"""
#include <cassert>
#include <string>
struct TestPreview {
  enum class Phase { kIdle, kPreview, kRename, kMenu, kIcon };
  struct Source { std::string id; bool collapsed; int button=1, ticket=2; };
  struct Anchor { int get() const {return 1;} } anchor_;
  int header_ticket_=2;
  Source current{"projects",true};
  const Source* source_(const std::string&) const {return &current;}
  bool active() const {return phase_!=Phase::kIdle;}
  void Abort(bool restore){Close(restore);}
  CHANGED
  Phase phase_=Phase::kIdle;
  std::string folder_="projects";
  bool intent_=false, closing_=false, composing_=false, in_panel_=false;
  bool closed=false, scheduled=false, opening=false;
  bool bound() const {return true;}
  void StopHover(){scheduled=false;}
  void Schedule(const Source&, int, bool open){scheduled=true;opening=open;}
  void Close(bool restore){assert(!restore);closed=true;}
  EDITING
  HOVER
  DISMISS
};
int main(){
  using Phase=TestPreview::Phase;
  TestPreview preview;
  assert(!preview.DismissHover());
  preview.Hover({"projects",true},true);
  assert(preview.scheduled && preview.opening);
  preview.Hover({"projects",false},true);
  assert(!preview.scheduled);
  preview.phase_=Phase::kPreview;
  preview.Hover({"projects",true},false);
  assert(preview.scheduled && !preview.opening);
  preview.in_panel_=true;
  preview.Hover({"projects",true},false);
  assert(!preview.scheduled);
  assert(preview.DismissHover() && preview.closed);
  TestPreview disclosure;
  disclosure.phase_=Phase::kPreview;
  disclosure.SourceChanged();
  assert(!disclosure.closed);
  disclosure.current.collapsed=false;
  disclosure.SourceChanged();
  assert(disclosure.closed);
  disclosure.closed=false;
  disclosure.phase_=Phase::kRename;
  disclosure.SourceChanged();
  assert(!disclosure.closed);
  disclosure.current.ticket++;
  disclosure.SourceChanged();
  assert(disclosure.closed);
  auto refuse=[](auto setup){
    TestPreview other;
    other.phase_=Phase::kPreview;
    setup(other);
    assert(!other.DismissHover() && !other.closed);
  };
  refuse([](auto& p){p.composing_=true;});
  refuse([](auto& p){p.intent_=true;});
  refuse([](auto& p){p.closing_=true;});
  refuse([](auto& p){p.phase_=Phase::kRename;});
  refuse([](auto& p){p.phase_=Phase::kMenu;});
}
"""
        source = source.replace("EDITING", PEER.method(preview, "bool editing() const"))
        source = source.replace("CHANGED", PEER.method(preview, "void SourceChanged()"))
        source = source.replace("HOVER", PEER.method(preview, "void Hover(const Source&"))
        source = source.replace("DISMISS", PEER.method(preview, "bool DismissHover()"))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_escape_cancels_only_the_foreground_captured_sidebar_drag(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        source = r"""
#include <cassert>
#include <cstdint>
#include <memory>
struct Drag {
  uint64_t serial=42;
  bool released=false,committing=false,accepted=false,from_menu=false;
  int owner=1;
};
struct Sidebar {
  Drag state;
  Drag* drag_=&state;
  std::shared_ptr<int> lifetime_=std::make_shared<int>();
  struct {bool preview=true;} window_drag_callbacks_;
  bool active=true, captured=true, canceled=false, ended=false;
  bool DragActive(){return drag_ && active;}
  int GetCapture(){return 9;}
  bool OwnsSplitDropCapture(uint64_t id,int capture,bool released){
    return captured && id==42 && capture==9 && !released;
  }
  bool CancelDrag(){return canceled=true;}
  void EndDrag(){ended=true;}
  bool invalidate(int host,int context,uint64_t serial){
    assert(host==1 && context==5 && serial==0);
    return InvalidateTabWindowDrag(serial);
  }
  INVALIDATE
};
struct Owner {
  Sidebar sidebar;
  Drag* tab_window_drag_=nullptr;
  Sidebar* tab_window_drag_api_=&sidebar;
  bool tab_window_drag_bound_=true;
  int host_=1,foreground=1;
  int GetForegroundWindow(){return foreground;}
  int PinnedSettingsContext(){return 5;}
  uint64_t retired=0;
  void RetireTabWindowDrag(uint64_t id,bool cancel){assert(cancel);retired=id;}
  ESCAPE
};
int main(){
  Owner ready;
  assert(ready.EscapeTabWindowDrag() && ready.sidebar.canceled && !ready.sidebar.ended);
  auto refuse=[](auto setup){
    Owner o;setup(o);
    assert(!o.EscapeTabWindowDrag() && !o.sidebar.canceled && !o.retired);
  };
  refuse([](Owner& o){o.foreground=2;});
  refuse([](Owner& o){o.tab_window_drag_bound_=false;});
  refuse([](Owner& o){o.sidebar.drag_=nullptr;});
  refuse([](Owner& o){o.sidebar.active=false;});
  refuse([](Owner& o){o.sidebar.captured=false;});
  refuse([](Owner& o){o.sidebar.state.released=true;});
  refuse([](Owner& o){o.sidebar.state.committing=true;});
  Owner transfer;
  transfer.tab_window_drag_=&transfer.sidebar.state;
  assert(transfer.EscapeTabWindowDrag() && transfer.retired==42 && !transfer.sidebar.canceled);
  Sidebar delayed;
  assert(!delayed.InvalidateTabWindowDrag(43) && !delayed.canceled);
  assert(delayed.InvalidateTabWindowDrag(42) && delayed.canceled && delayed.ended);
}
"""
        source = source.replace("INVALIDATE", PEER.method(sidebar, "bool InvalidateTabWindowDrag("))
        source = source.replace("ESCAPE", PEER.method(native, "bool EscapeTabWindowDrag()"))
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_captured_standalone_source_refuses_stale_authority(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = PEER.method(native, "std::optional<PinnedDragTarget> CurrentPinnedSplitSidebarSource(")
        source = r"""
#include <cassert>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <vector>
enum class PinnedSidebarAction { kSelect, kToggle };
struct Target {
  PinnedSidebarAction action=PinnedSidebarAction::kSelect;
  uint64_t ticket=41;int version=1;std::vector<int>group;
  bool Matches(const Target&other)const{return ticket==other.ticket&&version==other.version;}
};
struct PinnedDragTarget {Target target;std::string profile="profile";bool document=true,unloaded=false;};
struct Sidebar {std::string space="space";std::map<std::string,Target>targets;};
struct Owner {
  uint64_t pinned_drag_generation_=1,pinned_drag_revision_=7,pinned_reorder_generation_=7;
  Sidebar pinned_sidebar_;std::map<std::string,PinnedDragTarget>pinned_drag_targets_;
  bool can_present=true,fresh=true;std::optional<std::string>profile="profile";
  Owner(){pinned_drag_targets_.emplace("source",PinnedDragTarget{});pinned_sidebar_.targets.emplace("source",Target{});}
  bool CanPresentPinnedDrag(const Target&)const{return can_present;}
  bool CurrentPinnedDragTarget(const PinnedDragTarget&source)const{return source.document||source.unloaded;}
  std::optional<std::string>PinnedSplitDropTab(const char*,uint64_t ticket){return fresh&&ticket==41?std::optional<std::string>("tab"):std::nullopt;}
  std::optional<std::string>TabPlacementProfile(const std::string&,const char*){return profile;}
ACTUAL
};
int main(){
  Owner owner;auto source=owner.CurrentPinnedSplitSidebarSource("source");assert(source&&source->target.ticket==41);
  auto refuse=[](auto change){Owner owner;change(owner);assert(!owner.CurrentPinnedSplitSidebarSource("source"));};
  refuse([](Owner&o){o.pinned_drag_generation_=0;});
  refuse([](Owner&o){++o.pinned_reorder_generation_;});
  refuse([](Owner&o){o.pinned_drag_targets_.clear();});
  refuse([](Owner&o){o.pinned_sidebar_.targets.clear();});
  refuse([](Owner&o){++o.pinned_sidebar_.targets.at("source").ticket;});
  refuse([](Owner&o){++o.pinned_sidebar_.targets.at("source").version;});
  refuse([](Owner&o){o.pinned_drag_targets_.at("source").target.action=PinnedSidebarAction::kToggle;});
  refuse([](Owner&o){o.pinned_drag_targets_.at("source").target.group={1,2};});
  refuse([](Owner&o){o.can_present=false;});
  refuse([](Owner&o){o.pinned_drag_targets_.at("source").document=false;});
  refuse([](Owner&o){o.fresh=false;});
  refuse([](Owner&o){o.profile.reset();});
  refuse([](Owner&o){o.profile="";});
  refuse([](Owner&o){o.profile="other";});
  Owner restored;restored.pinned_drag_targets_.at("source").document=false;
  restored.pinned_drag_targets_.at("source").unloaded=true;
  assert(restored.CurrentPinnedSplitSidebarSource("source"));
  assert(!owner.CurrentPinnedSplitSidebarSource(nullptr));assert(!owner.CurrentPinnedSplitSidebarSource(""));
}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_generic_prepare_accepts_only_real_split_root_edges(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = "\n".join(
            PEER.method(native, signature)
            for signature in (
                "static std::optional<SidebarTabPlacement> SidebarPlacement(",
                "const PinnedTarget* PinnedSplitPlacementAnchor(",
                "static SidebarDropMode DropMode(",
                "uint64_t PreparePinnedPlacement(",
                "bool CommitPinnedPlacement(",
                "std::optional<PinnedDragTarget> CapturePinnedDragTarget(",
                "bool CurrentPinnedDragTarget(",
            )
        )
        matches = PEER.method(native, "bool Matches(const PinnedTarget& other) const")
        state = PEER.method(native, "struct PinnedDragTarget {") + ";\n"
        state += PEER.method(native, "struct PinnedPlacementTarget {") + ";\n"
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <ranges>
#include <string>
#include <utility>
#include <vector>
#include <limits>
using HWND=int;constexpr size_t kSplitLimit=4;
namespace base {template<class T>struct WeakPtr {T*p=nullptr;WeakPtr()=default;WeakPtr(T*v):p(v){}T*get()const{return p;}T*operator->()const{return p;}explicit operator bool()const{return p;}};}
struct Frame;namespace content {struct WeakDocumentPtr {Frame*frame=nullptr;int epoch=0;Frame*AsRenderFrameHostIfValid()const;};}
struct Frame {int epoch=1;bool IsRenderFrameLive(){return true;}content::WeakDocumentPtr GetWeakDocumentPtr(){return {this,epoch};}};
Frame*content::WeakDocumentPtr::AsRenderFrameHostIfValid()const{return frame&&frame->epoch==epoch?frame:nullptr;}
struct Entry {int id=1;int GetUniqueID()const{return id;}};
struct Controller {Entry entry;const Entry*GetLastCommittedEntry()const{return &entry;}};
struct Page {explicit Page(std::string value):id(std::move(value)){}std::string id;Frame frame;Controller controller;int state=2;Frame*GetPrimaryMainFrame(){return &frame;}Controller&GetController(){return controller;}};
namespace content {using WebContents=Page;}
enum class SidebarRowKind{kRegular,kPin,kFolderTab,kEssential,kFolder,kSplit};
enum class PinnedSidebarAction{kSelect,kToggleFolder};
enum class PinnedTabPlacement{kPins,kEssentials,kFolder,kTabs,kBefore,kAfter,kFolderFirst,kGroupWithPin,kBeforeFolder,kAfterFolder};
enum class SidebarDropMode{kPlace,kGroupWithPin,kFolderEdge};
enum class SidebarTabPlacement{kPins,kEssentials,kFolder,kTabs};
enum class SidebarDragPageState{kUnavailable,kPlaceholder,kLive};
struct PinnedTarget {
 PinnedSidebarAction action=PinnedSidebarAction::kSelect;SidebarRowKind kind=SidebarRowKind::kRegular;
 std::string placement;base::WeakPtr<Page>page;std::vector<base::WeakPtr<Page>>group;
 bool collapsed=false;uint64_t ticket=0;bool local=true,pin_away=false,muted=false;
 std::optional<int>pin_action,saved_pin_removal;base::WeakPtr<Page>pin_page;
MATCHES
};
STATE
struct PinnedRow {SidebarRowKind kind;std::string id;std::vector<PinnedRow>panes;};
struct PinnedProjection {std::string space="space";std::vector<PinnedRow>rows;std::map<std::string,PinnedTarget>targets;};
struct Owner;struct OwnerWeak {Owner*p;explicit operator bool()const{return p;}};struct Factory{Owner*p;OwnerWeak GetWeakPtr(){return {p};}};
struct Call {std::string source,anchor,profile,anchor_profile;bool after,folder,commit,group,edge;};
struct Owner {
 bool pinned_placement_bound_=true,eligible=true;HWND host_=1;uint64_t pinned_placement_revision_=9,pinned_sidebar_ticket_=9,pinned_drag_revision_=7,pinned_reorder_generation_=7,pinned_drag_generation_=3,pinned_placement_ticket_=0;
 PinnedProjection pinned_sidebar_,fresh;std::map<std::string,PinnedDragTarget>pinned_drag_targets_;
 std::map<std::pair<PinnedTabPlacement,std::string>,PinnedPlacementTarget>pinned_placement_targets_;
 Page a{"A"},b{"B"},c{"C"},moving{"source"};Factory weak_factory_{this};std::vector<Call>calls;std::string selected="unrelated";
 Owner(){
  PinnedTarget source;source.page=&moving;source.ticket=11;pinned_sidebar_.targets.emplace("source",source);
  PinnedTarget first;first.kind=SidebarRowKind::kSplit;first.placement="A";first.page=&b;first.ticket=21;first.group={&b,&a};
  PinnedTarget second=first;second.page=&a;second.ticket=22;
  pinned_sidebar_.targets.emplace("A:0",first);pinned_sidebar_.targets.emplace("A:1",second);
  pinned_sidebar_.rows.push_back({SidebarRowKind::kRegular,"source",{}});
  pinned_sidebar_.rows.push_back({SidebarRowKind::kSplit,"A",{{SidebarRowKind::kSplit,"A:0",{}},{SidebarRowKind::kSplit,"A:1",{}}}});
  fresh=pinned_sidebar_;for(auto&[key,target]:fresh.targets)target.ticket=0;pinned_drag_targets_.emplace("source",*CapturePinnedDragTarget(source,"source-profile"));
 }
 void ReorderFresh(){fresh.targets.at("A:0").page=&a;fresh.targets.at("A:1").page=&b;for(auto key:{"A:0","A:1"})fresh.targets.at(key).group={&a,&b};}
 void AddFresh(){auto third=fresh.targets.at("A:0");third.page=&c;fresh.targets.emplace("A:2",third);fresh.rows[1].panes.push_back({SidebarRowKind::kSplit,"A:2",{}});for(auto key:{"A:0","A:1","A:2"})fresh.targets.at(key).group={&b,&a,&c};}
 bool CanRunPinnedSidebarAction(){return eligible;}
 std::optional<std::string>TabPlacementProfile(const std::string&,const std::string&id){if(id=="source")return "source-profile";if(id=="A")return "anchor-profile";return std::nullopt;}
 std::vector<int>GetSplitGroups(bool*complete){*complete=true;return {1};}
 std::optional<PinnedProjection>ProjectPinnedSidebar(const std::vector<int>&,bool complete){return complete?std::optional(fresh):std::nullopt;}
 std::string SidebarPageTabID(Page*page)const{return page?page->id:"";}
 SidebarDragPageState GetSidebarDragPageState(Page*page)const{return !page||page->state==0?SidebarDragPageState::kUnavailable:page->state==1?SidebarDragPageState::kPlaceholder:SidebarDragPageState::kLive;}
 bool PlaceSidebarTabBeside(const std::string&,const std::string&id,const std::string&profile,const std::string&anchor,const std::string&anchor_profile,bool after,bool folder,bool commit,std::u16string* =nullptr,SidebarDropMode mode=SidebarDropMode::kPlace){calls.push_back({id,anchor,profile,anchor_profile,after,folder,commit,mode==SidebarDropMode::kGroupWithPin,mode==SidebarDropMode::kFolderEdge});return true;}
 bool PlaceSidebarTab(const std::string&,const std::string&,const std::string&,SidebarTabPlacement,const std::string&,bool,std::u16string* =nullptr){return false;}
 void ShowRegularWindowWarning(const char16_t*,std::u16string){}
ACTUAL
};
int main(){
 for(auto edge:{PinnedTabPlacement::kBefore,PinnedTabPlacement::kAfter}){
  Owner owner;assert(!owner.pinned_sidebar_.targets.contains("A"));assert(!owner.pinned_drag_targets_.contains("A"));
  auto ticket=owner.PreparePinnedPlacement(1,"source",11,edge,"A");assert(ticket&&owner.calls.size()==1);
  const auto&call=owner.calls[0];assert(call.source=="source"&&call.anchor=="A"&&call.profile=="source-profile"&&call.anchor_profile=="anchor-profile"&&!call.folder&&!call.commit&&call.after==(edge==PinnedTabPlacement::kAfter));
  const auto&intent=owner.pinned_placement_targets_.begin()->second;assert(intent.anchor&&intent.anchor->target.page.get()==&owner.a&&intent.anchor->target.ticket==22&&intent.anchor->target.group[0].get()==&owner.b&&intent.anchor->target.group[1].get()==&owner.a);
  assert(owner.CommitPinnedPlacement(1,ticket));assert(owner.calls.size()==3&&owner.calls.back().commit&&owner.selected=="unrelated");
 }
 auto refuse=[](auto mutate){Owner owner;mutate(owner);assert(!owner.PreparePinnedPlacement(1,"source",11,PinnedTabPlacement::kBefore,"A"));assert(owner.calls.empty());};
 refuse([](Owner&o){++o.pinned_reorder_generation_;});
 refuse([](Owner&o){++o.moving.frame.epoch;});
 refuse([](Owner&o){o.ReorderFresh();});
 refuse([](Owner&o){o.AddFresh();});
 refuse([](Owner&o){o.fresh.targets.at("A:1").page=&o.b;});
 refuse([](Owner&o){o.pinned_sidebar_.rows[1].id="B";});
 auto stale=[](auto mutate){Owner owner;auto ticket=owner.PreparePinnedPlacement(1,"source",11,PinnedTabPlacement::kAfter,"A");assert(ticket);mutate(owner);assert(!owner.CommitPinnedPlacement(1,ticket));assert(owner.calls.size()==1);};
 stale([](Owner&o){++o.a.frame.epoch;});stale([](Owner&o){++o.moving.frame.epoch;});
 stale([](Owner&o){++o.pinned_reorder_generation_;});
 stale([](Owner&o){o.ReorderFresh();});
 PinnedTarget original; auto changed=original;
 assert(original.Matches(changed));changed.muted=true;assert(!original.Matches(changed));
 Owner no_source;assert(!no_source.PreparePinnedPlacement(1,"A",0,PinnedTabPlacement::kBefore,"source"));
 Owner split;assert(!split.PreparePinnedPlacement(1,"source",11,PinnedTabPlacement::kGroupWithPin,"A"));
 assert(split.calls.empty());
 for(bool stale:{false,true}){
  Owner pins;
  PinnedTarget pin;pin.kind=SidebarRowKind::kPin;pin.page=&pins.a;pin.ticket=24;
  pins.pinned_sidebar_.targets.emplace("A",pin);
  pins.pinned_drag_targets_.emplace("A",*pins.CapturePinnedDragTarget(pin,"anchor-profile"));
  pin.ticket=0;pins.fresh.targets.emplace("A",pin);
  auto ticket=pins.PreparePinnedPlacement(1,"source",11,PinnedTabPlacement::kGroupWithPin,"A");
  assert(ticket&&pins.calls.size()==1&&pins.calls[0].group&&!pins.calls[0].commit);
  if(stale)++pins.a.frame.epoch;
  assert(pins.CommitPinnedPlacement(1,ticket)==!stale);
  if(stale)assert(pins.calls.size()==1);
  else assert(pins.calls.size()==3&&pins.calls.back().group&&pins.calls.back().commit);
 }
 Owner folder;assert(!folder.PreparePinnedPlacement(1,"source",11,PinnedTabPlacement::kFolderFirst,"A"));
 for(auto edge:{PinnedTabPlacement::kBeforeFolder,PinnedTabPlacement::kAfterFolder,PinnedTabPlacement::kFolderFirst}){
  for(bool stale:{false,true}){
   Owner rows;
   assert(!rows.PreparePinnedPlacement(1,"source",11,edge,"A"));
   PinnedTarget header;header.kind=SidebarRowKind::kFolder;header.action=PinnedSidebarAction::kToggleFolder;
   header.ticket=25;rows.pinned_sidebar_.targets.emplace("F",header);
   rows.pinned_drag_targets_.emplace("F",*rows.CapturePinnedDragTarget(header,""));
   header.ticket=0;rows.fresh.targets.emplace("F",header);
   auto ticket=rows.PreparePinnedPlacement(1,"source",11,edge,"F");
   assert(ticket&&rows.calls.size()==1);
   if(stale)rows.fresh.targets.at("F").collapsed=true;
   assert(rows.CommitPinnedPlacement(1,ticket)==!stale);
   assert(rows.calls.size()==(stale?1:3));
   for(const auto& call:rows.calls){
    assert(call.folder&&call.anchor=="F"&&call.anchor_profile.empty()&&!call.group);
    assert(call.edge==(edge!=PinnedTabPlacement::kFolderFirst));
    assert(call.after==(edge==PinnedTabPlacement::kAfterFolder));
   }
  }
 }
}
""".replace("MATCHES", matches)
            .replace("STATE", state)
            .replace("ACTUAL", actual)
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_sidebar_join_keeps_authenticated_logical_capture_zero(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        actual = "\n".join(
            PEER.method(native, signature)
            for signature in (
                "bool ReadPinnedSplitDragSource(",
                "uint64_t PreparePinnedSplitSidebarDrop(",
                "bool CommitPinnedSplitDrop(",
            )
        )
        preview = PEER.method(native, "uint64_t PreviewPinnedSplitDrop(")
        # Exercise the actual admission, plan and state assignment before host-specific rendering.
        actual += (
            "\n"
            + preview[: preview.index("    const auto frames = ResizedSplitFrames(")]
            + "    (void)cursor;\n    return ticket;\n}\n"
        )
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        actual += "\n" + PEER.method(desktop, "void Desktop::PublishCommittedSplit(").replace(
            "void Desktop::", "void ", 1
        )
        select_start = native.index(
            "if (action == PinnedSidebarAction::kSelect && row.page) {", native.index("void RunPinnedSidebarAction(")
        )
        _, select_end = PEER.braces(native, select_start)
        actual += (
            "\nvoid SelectFromSidebar(PinnedSidebarAction action, const PinnedTarget& row) {\n"
            + native[select_start:select_end]
            + "\n}\n"
        )
        source = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <ranges>
#include <string>
#include <utility>
#include <vector>
using HWND=const void*;using UINT=unsigned;
struct POINT {long x,y;};
namespace gfx {struct Point {int x,y;};}
UINT GetDpiForWindow(HWND){return 96;}
HWND parent_window=nullptr;
HWND GetParent(HWND){return parent_window;}
bool IsWindowVisible(HWND){return true;}
bool ScreenToClient(HWND,POINT*){return true;}
int same_thread_capture,foreign_thread_capture;
HWND os_capture=nullptr;int thread_queries=0;
HWND GetCapture(){return os_capture;}
unsigned GetCurrentThreadId(){return 7;}
unsigned GetWindowThreadProcessId(HWND capture,void*){++thread_queries;return capture==&foreign_thread_capture?8:7;}
namespace base {
int ClampRound(double value){return static_cast<int>(value);}
template<class T>struct WeakPtr {
 T*p=nullptr;std::weak_ptr<int>life;bool checked=false;
 WeakPtr()=default;WeakPtr(T*value):p(value){}WeakPtr(T*value,const std::shared_ptr<int>&token):p(value),life(token),checked(true){}
 T*get()const{return !checked||!life.expired()?p:nullptr;}T*operator->()const{return get();}explicit operator bool()const{return get();}
};
template<class>class RepeatingCallback;
template<>class RepeatingCallback<bool()> {
 std::function<bool()>call;
 public:RepeatingCallback()=default;template<class F>RepeatingCallback(F fn):call(std::move(fn)){}bool Run()const{return call();}explicit operator bool()const{return bool(call);}
};
template<class F,class...Args>RepeatingCallback<bool()>BindRepeating(F fn,Args...args){return [fn,args...](){return fn(args...);};}
}
struct Renderer {bool closed=false;bool IsClosed(){return closed;}base::WeakPtr<Renderer>GetWeakPtr(){return {this};}};
namespace views {using Widget=Renderer;HWND HWNDForWidget(Widget*widget){return widget;}}
struct Board {int GetLocalBounds(){return 42;}};
struct Page {std::string id="target";};
enum class SidebarRowKind{kRegular,kSplit};
enum class PinnedSplitSidebarPlacement{kJoinBeforeFirst=7};
enum class PinnedSidebarAction{kSelect};
struct PinnedTarget {uint64_t ticket=71;base::WeakPtr<Page>page;SidebarRowKind kind=SidebarRowKind::kRegular;PinnedSidebarAction action=PinnedSidebarAction::kSelect;bool Matches(const PinnedTarget&other)const{return ticket==other.ticket&&page.get()==other.page.get();}};
struct PinnedDragTarget {PinnedTarget target;std::string profile="source-profile";};
struct PinnedSplitDragSourceDisplay {const char*key;const char*profile;uint64_t ticket;};
using VisitPinnedSplitDragSource=void(*)(void*,const PinnedSplitDragSourceDisplay*);
struct PinnedRow {std::string id;SidebarRowKind kind=SidebarRowKind::kRegular;};
struct Projection {std::string space="space";std::vector<PinnedRow>rows;std::map<std::string,PinnedTarget>targets;};
struct Group {base::WeakPtr<Page>anchor;int layout=0;std::vector<base::WeakPtr<Page>>pages;Page*selected=nullptr;};
struct PreviewPlan {int layout=0;std::vector<std::string>panes;};
struct RegularSplitIntent {uint64_t workspace_revision=3,rows_revision=4;std::optional<int32_t>sidebar_drop;std::string target;};
struct PinnedSplitDrop {uint64_t serial,ticket,row_ticket;HWND capture;base::WeakPtr<Renderer>widget;std::string ui_id;int bounds;RegularSplitIntent intent;bool released;};
struct InertLog{template<class T>const InertLog&operator<<(const T&)const{return *this;}};
#define VLOG(level) InertLog{}
struct Motion {void Stop(){}};struct Slot {void SetVisible(bool){}};
struct Api {std::function<bool(HWND,void*,uint64_t,HWND,bool)>captured;std::function<bool(HWND,void*)>available;};
struct Owner;using WindowsWindow=Owner;
struct Factory{Owner*p;std::shared_ptr<int>life=std::make_shared<int>(0);base::WeakPtr<Owner>GetWeakPtr(){return {p,life};}};
struct Workspace{int Space(const std::string&,int*){return 1;}};
struct Owner {
 HWND host_=this;bool pinned_split_drop_bound_=true,logical_capture=true,source_current=true,intent_current=true,released_state=false;
 std::unique_ptr<Board>board_=std::make_unique<Board>();std::unique_ptr<Renderer>renderer_=std::make_unique<Renderer>();
 Api api_;Api*pinned_split_drop_api_=&api_,*pinned_split_api_=&api_;Factory weak_factory_{this},weak_{this};
 std::optional<PinnedSplitDrop>pinned_split_drop_;uint64_t pinned_split_ticket_=0;
 int authenticated=0,prepares=0,commits=0,cancels=0,split_layout_=0,split_sizing_=0;std::string committed_target;std::vector<bool>auth_releases;
 Page destination,incoming{"moving-tab"},other{"other-tab"};Page*active_page=&incoming,*group_selected=&incoming;
 Projection pinned_sidebar_;bool pinned_split_preview_=false;Motion pinned_split_motion_;Slot*pinned_split_slot_=nullptr;
 uint64_t pinned_split_input_=1;bool apply_allowed=true,focus_allowed=true,guard_admits=true,split_present=true,defer_profiles=false,save_ok=true;
 int queued_focus=0,legacy_focus=0,publishes=0,selections=0,guards_created=0;
 std::function<void()>publication_effect,selection_effect,guard_effect;
 bool selection_succeeds=true;std::shared_ptr<int>page_life=std::make_shared<int>(0);
 Workspace workspace;Workspace*swift_workspace_=&workspace;std::unique_ptr<int>regular_window_=std::make_unique<int>(1);
 std::optional<std::pair<RegularSplitIntent,base::RepeatingCallback<bool()>>>pending;
 Page*active(){return active_page;}bool CanApplyRegularSplit(){return apply_allowed;}bool CanFocusAfterSpaceSwitch(){return focus_allowed;}
 void SelectSidebarPage(base::WeakPtr<Page>page){++selections;if(selection_succeeds){active_page=page.get();group_selected=page.get();}if(selection_effect)selection_effect();}
 void ReconcileRegularPageHosts(){}void DismissFind(bool){}void RestoreSpace(int,bool focus){assert(!focus);++publishes;}
 void NotifyOtherWindowOfWorkspaceChange(){if(publication_effect)publication_effect();}
 void FocusRegularTabWhenActive(Page*){++legacy_focus;}void FocusPinnedSplitAfterCommand(){++queued_focus;}
 void Retire(){weak_factory_.life.reset();weak_.life.reset();}
 Owner(){
  pinned_sidebar_.targets.emplace("target",PinnedTarget{71,{&destination}});
  api_.captured=[this](HWND owner,void*,uint64_t serial,HWND capture,bool released){++authenticated;auth_releases.push_back(released);return owner==host_&&serial==9&&capture==GetCapture()&&logical_capture&&released==released_state;};
  api_.available=[](HWND,void*){return true;};
 }
 void*PinnedSettingsContext(){return this;}
 bool SupportsRegularSplitDrop(){return true;}bool SupportsRegularSplitSidebarDrop(){return true;}bool CanPresentPinnedSplit(){return true;}bool CanRunPinnedSplit(){return !GetCapture();}
 bool RecentTabsComposition(bool){return false;}
 void CancelPinnedSplitDrop(uint64_t,bool){++cancels;pinned_split_drop_.reset();}
 std::optional<PinnedDragTarget>CurrentPinnedSplitSidebarSource(const char*id){return source_current&&id&&std::string(id)=="moving"?std::optional(PinnedDragTarget{PinnedTarget{41,{}},"source-profile"}):std::nullopt;}
 std::optional<std::string>PinnedSplitDropTab(const char*id,uint64_t ticket){return id&&std::string(id)=="moving"&&(ticket==0||ticket==41)?std::optional<std::string>("moving-tab"):std::nullopt;}
 std::optional<Group>GetActiveSplit(){return split_present?std::optional(Group{{&incoming},0,{{&incoming},{&destination}},group_selected}):std::nullopt;}
 const std::string*ProfileID(Page*){static const std::string profile="source-profile";return &profile;}
 std::optional<PreviewPlan>PreviewSplitDrop(const std::string&tab,gfx::Point,int,const std::vector<std::string>&,int,int){
  return PreviewPlan{0,{tab,"target"}};
 }
 std::optional<RegularSplitIntent>PrepareRegularSplitDrop(const std::string&tab,int,const std::vector<std::string>&){
  if(!source_current)return std::nullopt;
  return RegularSplitIntent{3,4,std::nullopt,tab};
 }
 std::vector<Group>GetSplitGroups(bool*complete){*complete=true;return {};}
 std::optional<Projection>ProjectPinnedSidebar(const std::vector<Group>&,bool complete){return complete?std::optional(pinned_sidebar_):std::nullopt;}
 struct SidebarState{std::string space_id="space";};SidebarState Sidebar(){return {};}
 std::string SidebarPageTabID(Page*page){return page?page->id:"";}
 std::optional<RegularSplitIntent>PrepareRegularSplitSidebarDrop(const std::string&moving,int32_t placement,const std::string&anchor){assert(moving=="moving-tab"&&anchor=="target");++prepares;if(placement>8)return std::nullopt;return RegularSplitIntent{3,4,placement,moving};}
 bool ValidateRegularSplitDrop(const RegularSplitIntent&){return intent_current;}
 bool RestorePinnedSplitDragLayout(){return true;}
 bool CurrentPinnedSplitDragPreview(){return true;}bool RestorePinnedSplitDragPreview(){return true;}
 base::RepeatingCallback<bool()>SplitFocusGuard(){++guards_created;return base::BindRepeating([](base::WeakPtr<Owner>owner,uint64_t input){const bool admitted=owner&&owner->guard_admits&&owner->pinned_split_input_==input;if(admitted&&owner->guard_effect)owner->guard_effect();return admitted;},weak_factory_.GetWeakPtr(),pinned_split_input_);}
 void SaveAndPublish(const RegularSplitIntent&intent,base::RepeatingCallback<bool()>focus){++commits;committed_target=intent.target;active_page=&incoming;group_selected=&incoming;PublishCommittedSplit(std::move(focus));}
 bool CommitRegularSplit(const RegularSplitIntent&intent,base::RepeatingCallback<bool()>focus,std::u16string*){if(!save_ok)return false;if(defer_profiles){pending.emplace(intent,std::move(focus));return true;}SaveAndPublish(intent,std::move(focus));return true;}
 bool CompleteProfiles(){if(!pending)return false;auto saved=std::exchange(pending,std::nullopt);SaveAndPublish(saved->first,std::move(saved->second));return true;}
 void ReconcilePinnedSplitDragPage(){}void LayoutPanes(){}void ShowRegularWindowWarning(const char16_t*,std::u16string){}
ACTUAL
};
int main(){
 auto read=[](Owner&owner){
  struct Result{int count=0;std::string key,profile;uint64_t ticket=0;}result;
  const bool accepted=owner.ReadPinnedSplitDragSource(owner.host_,"moving",9,&result,[](void*context,const PinnedSplitDragSourceDisplay*value){auto&out=*static_cast<Result*>(context);++out.count;out.key=value->key;out.profile=value->profile;out.ticket=value->ticket;});
  assert(result.count==(accepted?1:0));if(accepted)assert(result.key=="moving"&&result.profile=="source-profile"&&result.ticket==41);return accepted;
 };
 for(int32_t placement=7;placement<=8;++placement){
  Owner owner;os_capture=nullptr;thread_queries=0;
  assert(read(owner));
  auto held=owner.PreparePinnedSplitSidebarDrop(owner.host_,"moving",9,placement,"target",71,false);
  assert(held&&owner.pinned_split_drop_&&owner.pinned_split_drop_->capture==nullptr&&owner.pinned_split_drop_->row_ticket==41&&!owner.pinned_split_drop_->released&&thread_queries==0);
  assert(!owner.CommitPinnedSplitDrop(owner.host_,9,held)&&owner.commits==0);
  owner.released_state=true;assert(read(owner));
  auto released=owner.PreparePinnedSplitSidebarDrop(owner.host_,"moving",9,placement,"target",71,true);
  assert(released>held&&owner.pinned_split_drop_->capture==nullptr&&owner.pinned_split_drop_->released);
  assert(owner.CommitPinnedSplitDrop(owner.host_,9,released)&&owner.commits==1&&owner.committed_target=="moving-tab"&&owner.queued_focus==1&&owner.legacy_focus==0&&owner.publishes==1);
  assert(!owner.CommitPinnedSplitDrop(owner.host_,9,released)&&owner.commits==1);
 }
 // Slot membership/size stays authoritative in Core even after zero capture admission.
 for(int32_t placement=9;placement<=11;++placement){Owner owner;assert(!owner.PreparePinnedSplitSidebarDrop(owner.host_,"moving",9,placement,"target",71,false)&&owner.prepares==1&&!owner.pinned_split_drop_);}
 for(int32_t placement=0;placement<=6;++placement){
  Owner owner;auto held=owner.PreparePinnedSplitSidebarDrop(owner.host_,"moving",9,placement,"target",71,false);
  assert(held&&owner.pinned_split_drop_&&owner.pinned_split_drop_->capture==nullptr&&owner.prepares==1);
  Owner release_only;release_only.released_state=true;
  assert(!release_only.PreparePinnedSplitSidebarDrop(release_only.host_,"moving",9,placement,"target",71,true)&&
      !release_only.pinned_split_drop_&&release_only.prepares==0);
 }
 {
  Owner owner;parent_window=owner.host_;os_capture=nullptr;thread_queries=0;
  auto preview=[&](HWND host,uint64_t serial,bool released=false){
    return owner.PreviewPinnedSplitDrop(host,"moving",0,serial,POINT{10,11},released);
  };
  assert(!preview(owner.host_,9,true)&&!owner.pinned_split_drop_);
  auto first=preview(owner.host_,9);
  assert(first&&owner.pinned_split_drop_&&owner.pinned_split_drop_->capture==nullptr&&thread_queries==0);
  assert(!preview(owner.host_,8)&&!owner.pinned_split_drop_);
  assert(!preview(&foreign_thread_capture,9)&&!owner.pinned_split_drop_);
  owner.logical_capture=false;
  assert(!preview(owner.host_,9)&&!owner.pinned_split_drop_);
  owner.logical_capture=true;
  owner.source_current=false;
  assert(!preview(owner.host_,9)&&!owner.pinned_split_drop_);
  owner.source_current=true;os_capture=&foreign_thread_capture;
  assert(!preview(owner.host_,9)&&!owner.pinned_split_drop_&&thread_queries==1);
  os_capture=&same_thread_capture;assert(preview(owner.host_,9)&&owner.pinned_split_drop_->capture==os_capture);
  os_capture=nullptr;assert(preview(owner.host_,9)&&owner.pinned_split_drop_->capture==&same_thread_capture);
  owner.intent_current=false;assert(!preview(owner.host_,9)&&!owner.pinned_split_drop_);
 }
 Owner unauthenticated;unauthenticated.logical_capture=false;
 assert(!read(unauthenticated));assert(!unauthenticated.PreparePinnedSplitSidebarDrop(unauthenticated.host_,"moving",9,7,"target",71,false)&&unauthenticated.prepares==0);
 unauthenticated.released_state=true;assert(!read(unauthenticated));assert(!unauthenticated.PreparePinnedSplitSidebarDrop(unauthenticated.host_,"moving",9,7,"target",71,true));
 Owner stale;stale.source_current=false;assert(!read(stale));assert(!stale.PreparePinnedSplitSidebarDrop(stale.host_,"moving",9,7,"target",71,false)&&stale.prepares==0);
 stale.released_state=true;stale.auth_releases.clear();assert(!read(stale)&&stale.auth_releases==std::vector<bool>{false});
 assert(!stale.PreparePinnedSplitSidebarDrop(stale.host_,"moving",9,7,"target",71,true)&&!stale.pinned_split_drop_);
 Owner no_source;assert(!no_source.PreparePinnedSplitSidebarDrop(no_source.host_,nullptr,9,7,"target",71,false)&&no_source.authenticated==0);
 Owner foreign;os_capture=&foreign_thread_capture;assert(!foreign.PreparePinnedSplitSidebarDrop(foreign.host_,"moving",9,7,"target",71,false)&&foreign.prepares==0);
 Owner release_only;os_capture=nullptr;release_only.released_state=true;assert(read(release_only));
 auto direct=release_only.PreparePinnedSplitSidebarDrop(release_only.host_,"moving",9,7,"target",71,true);
 assert(direct&&release_only.pinned_split_drop_&&release_only.pinned_split_drop_->capture==nullptr&&release_only.CommitPinnedSplitDrop(release_only.host_,9,direct)&&release_only.commits==1);
 Owner ordinary;os_capture=&same_thread_capture;
 auto held=ordinary.PreparePinnedSplitSidebarDrop(ordinary.host_,"moving",9,4,"target",71,false);
 assert(held&&ordinary.pinned_split_drop_->capture==&same_thread_capture);
 os_capture=nullptr;ordinary.released_state=true;auto released=ordinary.PreparePinnedSplitSidebarDrop(ordinary.host_,"moving",9,4,"target",71,true);
 assert(released&&ordinary.pinned_split_drop_->capture==&same_thread_capture);
 assert(ordinary.CommitPinnedSplitDrop(ordinary.host_,9,released)&&ordinary.commits==1&&ordinary.queued_focus==0&&ordinary.legacy_focus==1);
 Owner changed;auto ticket=changed.PreparePinnedSplitSidebarDrop(changed.host_,"moving",9,7,"target",71,false);assert(ticket);
 changed.source_current=false;changed.released_state=true;assert(!read(changed));assert(!changed.PreparePinnedSplitSidebarDrop(changed.host_,"moving",9,7,"target",71,true)&&!changed.pinned_split_drop_);
 Owner wrong_serial;assert(!wrong_serial.ReadPinnedSplitDragSource(wrong_serial.host_,"moving",8,nullptr,[](void*,const PinnedSplitDragSourceDisplay*){assert(false);}));
 auto release=[&](Owner&owner){assert(read(owner));auto held=owner.PreparePinnedSplitSidebarDrop(owner.host_,"moving",9,7,"target",71,false);assert(held);owner.released_state=true;assert(read(owner));auto ticket=owner.PreparePinnedSplitSidebarDrop(owner.host_,"moving",9,7,"target",71,true);assert(ticket);return ticket;};
 Owner asynchronous;asynchronous.defer_profiles=true;auto deferred=release(asynchronous);
 assert(asynchronous.CommitPinnedSplitDrop(asynchronous.host_,9,deferred)&&asynchronous.commits==0&&asynchronous.queued_focus==0&&asynchronous.publishes==0);
 assert(asynchronous.CompleteProfiles()&&asynchronous.commits==1&&asynchronous.queued_focus==1&&asynchronous.legacy_focus==0&&asynchronous.publishes==1);
 assert(!asynchronous.CompleteProfiles()&&asynchronous.queued_focus==1);
 std::vector<std::function<void(Owner&)>>stale_effects={
  [](Owner&o){++o.pinned_split_input_;},[](Owner&o){o.guard_admits=false;},
  [](Owner&o){o.active_page=&o.other;},[](Owner&o){o.group_selected=&o.destination;},
  [](Owner&o){o.renderer_=std::make_unique<Renderer>();},[](Owner&o){o.renderer_->closed=true;},
  [](Owner&o){o.focus_allowed=false;},[](Owner&o){o.apply_allowed=false;},
  [](Owner&o){o.split_present=false;},[](Owner&o){o.Retire();}
 };
 for(bool delayed:{false,true})for(const auto&change:stale_effects){
  Owner owner;owner.defer_profiles=delayed;owner.publication_effect=[&owner,change]{change(owner);};auto ticket=release(owner);
  assert(owner.CommitPinnedSplitDrop(owner.host_,9,ticket));if(delayed)assert(owner.CompleteProfiles());
  assert(owner.commits==1&&owner.queued_focus==0&&owner.legacy_focus==0);
 }
 Owner changed_while_loading;changed_while_loading.defer_profiles=true;auto delayed=release(changed_while_loading);
 assert(changed_while_loading.CommitPinnedSplitDrop(changed_while_loading.host_,9,delayed));++changed_while_loading.pinned_split_input_;
 assert(changed_while_loading.CompleteProfiles()&&changed_while_loading.queued_focus==0);
 Owner refused_save;auto refused=release(refused_save);refused_save.save_ok=false;
 assert(!refused_save.CommitPinnedSplitDrop(refused_save.host_,9,refused)&&refused_save.commits==0&&refused_save.queued_focus==0);
 auto pane=[](Owner&owner){PinnedTarget row;row.kind=SidebarRowKind::kSplit;row.page=base::WeakPtr<Page>(&owner.incoming,owner.page_life);return row;};
 for(bool already_selected:{false,true}){
  Owner owner;if(!already_selected)owner.active_page=owner.group_selected=&owner.other;
  owner.SelectFromSidebar(PinnedSidebarAction::kSelect,pane(owner));
  assert(owner.selections==1&&owner.active()==&owner.incoming&&owner.queued_focus==1&&owner.legacy_focus==0&&owner.guards_created==1);
 }
 Owner ordinary_row;auto ordinary_target=pane(ordinary_row);ordinary_target.kind=SidebarRowKind::kRegular;
 ordinary_row.SelectFromSidebar(PinnedSidebarAction::kSelect,ordinary_target);
 assert(ordinary_row.selections==1&&ordinary_row.queued_focus==0&&ordinary_row.guards_created==0);
 Owner missing_page;auto missing_target=pane(missing_page);missing_page.page_life.reset();
 missing_page.SelectFromSidebar(PinnedSidebarAction::kSelect,missing_target);assert(missing_page.selections==0&&missing_page.queued_focus==0);
 Owner selection_refused;selection_refused.selection_succeeds=false;selection_refused.active_page=&selection_refused.other;
 selection_refused.SelectFromSidebar(PinnedSidebarAction::kSelect,pane(selection_refused));assert(selection_refused.selections==1&&selection_refused.queued_focus==0);
 std::vector<std::function<void(Owner&)>>selection_changes={
  [](Owner&o){++o.pinned_split_input_;},[](Owner&o){o.active_page=&o.other;},
  [](Owner&o){o.host_=&o.destination;},[](Owner&o){o.renderer_=std::make_unique<Renderer>();},
  [](Owner&o){o.renderer_->closed=true;},[](Owner&o){o.Retire();},[](Owner&o){o.page_life.reset();},
  [](Owner&o){o.apply_allowed=false;},[](Owner&o){o.focus_allowed=false;},
  [](Owner&o){o.group_selected=&o.destination;},[](Owner&o){o.split_present=false;}
 };
 for(bool inside_guard:{false,true})for(const auto&change:selection_changes){
  Owner owner;auto effect=[&owner,change]{change(owner);};
  if(inside_guard)owner.guard_effect=effect;else owner.selection_effect=effect;
  owner.SelectFromSidebar(PinnedSidebarAction::kSelect,pane(owner));
  assert(owner.selections==1&&owner.queued_focus==0&&owner.legacy_focus==0);
 }
 Owner guard_refused;guard_refused.guard_admits=false;
 guard_refused.SelectFromSidebar(PinnedSidebarAction::kSelect,pane(guard_refused));assert(guard_refused.selections==1&&guard_refused.queued_focus==0);



}
""".replace("ACTUAL", actual)
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
