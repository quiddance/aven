"""Actual Split normal-close barrier against explicit disposable host peers.

No browser/profile/Windows execution is performed; real Native/UI build and
actual beforeunload/input/paint remain required.
"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("owning_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SplitVisualTests(unittest.TestCase):
    def test_actual_sidebar_capture_zero_requires_current_logical_pointer(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        declarations = "\n".join(PEER.method(sidebar, marker) + ";" for marker in ("struct Pane {", "struct Row {"))
        actual = "\n".join(
            PEER.method(sidebar, marker)
            for marker in (
                "bool OwnsSplitDropCapture(",
                "bool InvalidateTabWindowDrag(",
                "bool DragActive(",
                "Button CurrentDragSourceControl(",
                "static bool HasDragPointerCapture(",
                "bool IsCurrentTabDragControl(",
                "bool BatchDragSource(",
                "static bool BatchRow(",
                "bool Draggable(",
                "static bool Ordinary(",
                "static bool IsReturnPin(",
                "bool RowAway(",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
using HWND=void*;HWND capture=nullptr;HWND GetCapture(){return capture;}
HWND H(int v){return reinterpret_cast<HWND>(intptr_t(v));}
namespace Microsoft::UI::Input {enum class PointerDeviceType {Mouse,Touch};}
using Device=Microsoft::UI::Input::PointerDeviceType;
enum class Visibility {Visible,Collapsed};
enum class SidebarRowKind {kRegular,kPin,kFolderTab,kEssential,kSplit};
struct Pointer {uint32_t id=7;bool contact=true;Device device=Device::Mouse;uint32_t PointerId()const{return id;}bool IsInContact()const{return contact;}Device PointerDeviceType()const{return device;}};
struct Captures {bool exists=true;std::vector<Pointer>items{{}};explicit operator bool()const{return exists;}auto begin()const{return items.begin();}auto end()const{return items.end();}};
struct Control {bool enabled=true;::Visibility visible=::Visibility::Visible;int root=1;Captures captures;};
struct Button {std::shared_ptr<Control>p;Button()=default;Button(std::nullptr_t){}Button(std::shared_ptr<Control>v):p(v){}explicit operator bool()const{return bool(p);}bool operator==(const Button&)const=default;bool IsEnabled()const{return p->enabled;}::Visibility Visibility()const{return p->visible;}int XamlRoot()const{return p->root;}Captures PointerCaptures()const{return p->captures;}};
template<class T>struct weak_ref {std::weak_ptr<Control>p;T get()const{return {p.lock()};}};
struct Viewport {int XamlRoot()const{return 1;}};
struct Sidebar {
"""
            + declarations
            + r"""
struct Drag {uint64_t serial=9;bool started=true,canceled=false,released=false,committing=false,finishing=false;uint32_t pointer=7;std::optional<Row>split_source;weak_ref<Button>source_control;std::string id="source";SidebarRowKind source_kind=SidebarRowKind::kRegular;uint64_t source_ticket=12;bool source_return=false;uint64_t batch_epoch=0;};
std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
struct {bool preview=true;}window_drag_callbacks_;
bool CancelDrag(){return drag_->canceled=true;}
void EndDrag(){drag_.reset();}
bool selected=false;uint64_t batch_generation_=3,batch_ticket_=7,batch_pending_=0;
bool InBatch(const std::string& id) const { return selected && id=="source"; }
struct Controls {bool root=true;Button button,pin_return;};
bool private_mode_=false;std::optional<Drag>drag_{std::in_place};std::vector<Row>last_;std::vector<Controls>controls_;Viewport viewport_;
bool pinned()const{return true;}uint64_t PinnedReturnToken(const std::string&)const{return 0;}
"""
            + actual
            + r"""
};
int main(){
 Sidebar s;auto state=std::make_shared<Control>();s.last_={{SidebarRowKind::kRegular,"source","p",L"Source",L"",false,false,false,false,"",{},12}};s.controls_.push_back({true,Button{state},{}});s.drag_->source_control.p=state;
 auto owns=[&]{return s.OwnsSplitDropCapture(9,nullptr,false);};
 assert(owns());
 // Canonical private ordinary sources keep their prior nonzero-HWND requirement.
 s.private_mode_=true;assert(!owns());capture=H(2);assert(s.OwnsSplitDropCapture(9,H(2),false));capture=nullptr;s.private_mode_=false;assert(owns());
 for(auto kind:{SidebarRowKind::kRegular,SidebarRowKind::kPin,SidebarRowKind::kFolderTab,SidebarRowKind::kEssential}){s.last_[0].kind=s.drag_->source_kind=kind;assert(owns());}
 s.last_[0].kind=s.drag_->source_kind=SidebarRowKind::kRegular;
 // A remote member has a tab ticket but no single-row reorder profile.
 s.last_[0].profile_id.clear();
 for(auto kind:{SidebarRowKind::kRegular,SidebarRowKind::kPin,SidebarRowKind::kFolderTab,SidebarRowKind::kEssential}){
  s.last_[0].kind=s.drag_->source_kind=kind;
  assert(!s.Draggable(s.last_[0]) && !s.CurrentDragSourceControl());
  s.selected=true;s.drag_->batch_epoch=s.batch_generation_;
  assert(s.CurrentDragSourceControl() && !owns());
  // A held group can be canceled from page focus without gaining split
  // or tear-off authority. A stale pointer or selection cannot claim Escape.
  assert(s.InvalidateTabWindowDrag(0) && s.drag_->canceled && s.selected);
  s.drag_->canceled=false;
  state->captures.items[0].id=8;assert(!s.InvalidateTabWindowDrag(0));state->captures.items[0].id=7;
  ++s.batch_generation_;assert(!s.InvalidateTabWindowDrag(0));--s.batch_generation_;
  ++s.batch_generation_;assert(!s.CurrentDragSourceControl());--s.batch_generation_;
  s.batch_pending_=8;assert(!s.CurrentDragSourceControl());s.batch_pending_=0;
  s.last_[0].ticket=s.drag_->source_ticket=0;assert(!s.CurrentDragSourceControl());
  s.last_[0].ticket=s.drag_->source_ticket=12;
  s.drag_->canceled=true;assert(!s.CurrentDragSourceControl());s.drag_->canceled=false;
  s.selected=false;assert(!s.CurrentDragSourceControl());s.drag_->batch_epoch=0;
 }
 s.last_[0].kind=s.drag_->source_kind=SidebarRowKind::kRegular;
 s.last_[0].profile_id="p";assert(owns());
 state->captures.items.clear();assert(!owns());state->captures.items.push_back({});
 state->captures.exists=false;assert(!owns());state->captures.exists=true;
 state->captures.items[0].id=8;assert(!owns());state->captures.items[0].id=7;
 state->captures.items[0].contact=false;assert(!owns());state->captures.items[0].contact=true;
 state->captures.items[0].device=Device::Touch;assert(!owns());state->captures.items[0].device=Device::Mouse;
 assert(!s.OwnsSplitDropCapture(10,nullptr,false));
 s.drag_->started=false;assert(!owns());s.drag_->started=true;
 s.drag_->canceled=true;assert(!owns());s.drag_->canceled=false;
 s.drag_->released=true;assert(!owns());s.drag_->released=false;
 s.last_[0].ticket=13;assert(!owns());s.last_[0].ticket=12;
 s.last_[0].id="newer";assert(!owns());s.last_[0].id="source";
 s.last_[0].kind=SidebarRowKind::kPin;assert(!owns());s.last_[0].kind=SidebarRowKind::kRegular;
 s.last_[0].split_id="group";assert(!owns());s.last_[0].split_id.clear();
 state->enabled=false;assert(!owns());state->enabled=true;
 state->visible=Visibility::Collapsed;assert(!owns());state->visible=Visibility::Visible;
 s.controls_[0].root=false;assert(!owns());s.controls_[0].root=true;
 s.controls_[0].button=Button{std::make_shared<Control>()};assert(!owns());s.controls_[0].button=Button{state};
 s.drag_->source_control.p.reset();assert(!owns());s.drag_->source_control.p=state;
 capture=H(2);assert(!owns());assert(!s.OwnsSplitDropCapture(9,H(3),false));assert(s.OwnsSplitDropCapture(9,H(2),false));capture=nullptr;
 // An owned regular split source can retain exact logical pointer capture with no native HWND.
 s.drag_->split_source=s.last_[0];s.last_[0].panes={{"source",L"Pane",false,12}};
 assert(owns());capture=H(2);assert(!owns());assert(s.OwnsSplitDropCapture(9,H(2),false));
 state->captures.items.clear();assert(!s.OwnsSplitDropCapture(9,H(2),false));capture=nullptr;assert(!owns());
 // Zero HWND alone cannot manufacture routed release; the original up-state rule remains.
 assert(!s.OwnsSplitDropCapture(9,nullptr,true));s.drag_->released=true;assert(s.OwnsSplitDropCapture(9,nullptr,true));assert(!s.OwnsSplitDropCapture(10,nullptr,true));
 s.drag_.reset();assert(!s.OwnsSplitDropCapture(9,nullptr,true));
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_sidebar_join_geometry_and_capture_admission(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        declarations = "\n".join(
            PEER.method(sidebar, marker) + ";"
            for marker in (
                "struct Pane {",
                "struct Row {",
                "struct PlacementIntent {",
                "struct DropArea {",
                "struct DropIntent {",
                "struct DragInput {",
            )
        )
        actual = "\n".join(
            PEER.method(sidebar, marker)
            for marker in (
                "static int FollowerDelay(",
                "void UpdateDragAlt(",
                "void RememberDragInput(",
                "static std::optional<size_t> SidebarSplitJoinPosition(",
                "const Row* DragSourceRow(",
                "std::optional<DropIntent> ResolveDrop(",
                "std::optional<BatchDestination> BatchDrop(",
                "std::optional<DropIntent> PrepareDrop(",
                "bool DragActive(",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>
namespace Windows::Foundation { struct Point { float X=0,Y=0; }; struct Rect { float X=0,Y=0,Width=0,Height=0; }; }
enum class SidebarRowKind {kSpace,kEssential,kRegular,kPin,kFolder,kFolderTab,kSplit,kNewTab};
enum class PinnedTabPlacement {kBefore,kAfter,kFolderFirst,kEssentials,kPins,kTabs,kFolder,kBeforeFolder,kAfterFolder,kGroupWithPin};
constexpr int VK_MENU=18;
int GetKeyState(int key){assert(key==VK_MENU);return 0;}
enum class PinnedSplitSidebarPlacement {kJoinBeforeFirst=7};
struct SplitDragSource {std::string key,profile;uint64_t ticket;};
struct Viewport {float ActualWidth()const{return 300;}float ActualHeight()const{return 500;}};
struct Sidebar {
"""
            + declarations
            + r"""
enum class BatchPlacement {kUnchanged,kTabs,kPins,kEssentials,kFolder,kAfterPinnedSibling};
struct BatchDestination {BatchPlacement placement;std::string space,folder,before;};
std::string batch_space_="desk";uint64_t batch_generation_=42;
bool InBatch(const std::string&id)const{return id=="source";}
bool retire_batch=false;
bool SendBatch(const BatchDestination&target,bool check){if(retire_batch)drag_.reset();return check&&target.space=="desk";}
struct Drag {uint64_t batch_epoch=0;std::string split_tab,id="source";
 bool alt=false;uint32_t pointer=33;std::optional<DragInput>pending_input;Windows::Foundation::Point location{10,38};uint64_t serial=9;bool started=true,canceled=false,finishing=false,released=false;std::optional<Row> split_source;std::optional<DropIntent> prepared_drop;bool prepared_drop_valid=false;std::vector<Windows::Foundation::Rect> targets;std::vector<DropArea> areas;std::vector<PlacementIntent> placements;};
struct Actions {std::function<std::optional<SplitDragSource>(const std::string&,uint64_t)>source;std::function<uint64_t(const std::string&,uint64_t,int32_t,const std::string&,uint64_t,bool)>sidebar;}split_drop_;
bool captured=true;
int CurrentDragSourceControl()const{return 2;}
bool HasDragPointerCapture(int control,uint32_t p)const{return captured&&p==33&&control==2;}
void ProcessDragInput(DragInput input){RememberDragInput(input);}
struct Folders {bool available=true;bool bound()const{return available;}} folders,*folder_preview_=&folders;
Viewport viewport_;int scroll_=0;bool private_mode_=false;std::optional<Drag>drag_{std::in_place};std::vector<Row>last_;std::shared_ptr<int>lifetime_=std::make_shared<int>(0);
std::function<uint64_t(const std::string&,uint64_t,PinnedTabPlacement,const std::string&)>prepare_pinned_placement_;
bool pinned()const{return true;}Windows::Foundation::Rect DragListBounds(int)const{return {0,0,300,500};}
"""
            + actual
            + r"""
};
int main(){
 Sidebar s;using Kind=SidebarRowKind;using Place=PinnedTabPlacement;
 s.last_={{Kind::kRegular,"target","p",L"Target",L"",false,false,false,false,"",{},11},{Kind::kRegular,"source","p",L"Source",L"",false,false,false,false,"",{},12}};
 s.drag_->targets={{0,20,300,37},{}};
 auto resolve=[&](float x,float y=38){return s.ResolveDrop({x,y});};
 s.drag_->batch_epoch=42;
 auto group=resolve(10,32);
 assert(group&&!group->split_join&&s.PrepareDrop(group));
 assert(s.BatchDrop(*group)->before=="target");
 auto saved=s.drag_;s.retire_batch=true;s.drag_->prepared_drop.reset();
 assert(!s.PrepareDrop(group) && !s.drag_);s.retire_batch=false;s.drag_=saved;
 s.last_[0].kind=Kind::kFolder;s.last_[1].kind=Kind::kFolderTab;
 s.last_[1].parent="target";s.last_[1].depth=1;
 s.last_.push_back(s.last_[1]);s.last_.back().id="inside";
 auto folder=*group;folder.operation=Place::kFolderFirst;
 assert(s.BatchDrop(folder)->before=="target");
 assert(resolve(10,21)->operation==Place::kBeforeFolder);
 assert(resolve(10,38)->operation==Place::kFolderFirst && resolve(10,38)->area);
 assert(resolve(10,56)->operation==Place::kFolderFirst && !resolve(10,56)->area && resolve(10,56)->bounds.X==16);
 s.last_[2].kind=Kind::kPin;s.last_[2].parent.clear();s.last_[2].depth=0;
 s.drag_->targets[1]={16,60,284,37};
 auto out=resolve(50,99);
 assert(out&&out->operation==Place::kAfterFolder&&out->anchor=="target"&&out->bounds.X==0);
 assert(!resolve(50,90));
 auto edge=s.BatchDrop(*out);
 assert(edge&&edge->placement==Sidebar::BatchPlacement::kAfterPinnedSibling&&edge->before=="target");
 s.last_[0].parent="partial";s.last_[0].depth=1;s.last_[1].depth=2;
 edge=s.BatchDrop(*resolve(50,99));
 assert(edge&&edge->folder=="partial"&&edge->before=="target"&&edge->placement==Sidebar::BatchPlacement::kAfterPinnedSibling);
 s.last_[0].parent.clear();s.last_[0].depth=0;s.last_[1].depth=1;
 s.drag_->targets[1]={16,-40,284,37};
 s.drag_->targets.push_back({0,0,300,37});
 s.drag_->batch_epoch=0;
 assert(resolve(50,9)->operation==Place::kGroupWithPin);
 assert(s.ResolveDrop({50,9},true)->split_join==0);
 s.drag_->batch_epoch=42;
 s.drag_->targets.pop_back();
 s.drag_->targets[1]={};
 s.last_.pop_back();s.last_[1].kind=Kind::kRegular;s.last_[1].parent.clear();s.last_[1].depth=0;
 assert(resolve(10,56)->operation==Place::kAfterFolder);
 s.last_[0].kind=Kind::kPin;
 assert(resolve(10,38)->operation==Place::kBefore && !resolve(10,38)->area);
 s.drag_->batch_epoch=0;
 assert(resolve(10,21)->operation==Place::kBefore&&!resolve(10,21)->area);
 assert(resolve(10,38)->operation==Place::kGroupWithPin&&resolve(10,38)->area);
 assert(resolve(10,56)->operation==Place::kAfter&&!resolve(10,56)->area);
 assert(s.ResolveDrop({10,38},true)->split_join==0);
 assert(s.ResolveDrop({200,38},true)->split_join==1);
 s.folders.available=false;assert(!resolve(10,38));s.folders.available=true;
 // A visible folder pin is indented. Alt uses the actual pin bounds for
 // both slots. Ordinary drops and outer edges remain insertion targets.
 s.last_[0].kind=Kind::kFolderTab;
 s.last_[0].parent="folder";s.last_[0].depth=1;
 s.drag_->targets[0]={32,20,260,37};
 assert(!resolve(40,38)->split_join);
 assert(s.ResolveDrop({161,38},true)->split_join==0);
 assert(s.ResolveDrop({162,38},true)->split_join==1);
 assert(!s.ResolveDrop({161,21},true)->split_join);
 assert(!s.ResolveDrop({162,56},true)->split_join);
 s.drag_->batch_epoch=42;
 assert(!s.ResolveDrop({162,38},true)->split_join);
 s.drag_->batch_epoch=0;
 s.drag_->targets[0]={0,20,300,37};
 s.last_[0].kind=Kind::kPin;s.last_[0].parent.clear();s.last_[0].depth=0;
 assert(s.FollowerDelay(0)==0&&s.FollowerDelay(2)==40&&s.FollowerDelay(7)==140&&s.FollowerDelay(11)==140);
 s.captured=false;s.UpdateDragAlt(true);assert(!s.drag_->pending_input);s.captured=true;
 auto heldInput=[&]{auto input=*s.drag_->pending_input;return s.ResolveDrop(input.point,input.alt);};
 s.UpdateDragAlt(true);assert(heldInput()->split_join==0);
 s.UpdateDragAlt(false);assert(heldInput()->operation==Place::kGroupWithPin);
 s.RememberDragInput({{200,38},false,false});
 s.UpdateDragAlt(true);assert(heldInput()->split_join==1);
 s.RememberDragInput({{200,38},true,true});s.drag_->released=true;
 s.UpdateDragAlt(false);s.RememberDragInput({{10,38},false,false});
 assert(s.drag_->pending_input->release&&heldInput()->split_join==1);
 s.drag_->released=false;s.drag_->pending_input.reset();
 s.last_[1].kind=Kind::kPin;
 s.drag_->areas.push_back({Place::kPins,{0,80,300,12},1,true});
 s.drag_->placements.push_back({Place::kPins,{},99});
 auto tail=resolve(10,85);
 assert(tail&&tail->operation==Place::kAfter&&tail->anchor=="target"&&!tail->ticket);
 s.last_[0].kind=Kind::kFolder;
 std::swap(s.last_[0],s.last_[1]);
 tail=resolve(10,85);
 assert(tail&&tail->operation==Place::kAfterFolder&&tail->anchor=="target"&&!tail->ticket&&tail->after);
 std::swap(s.last_[0],s.last_[1]);
 s.last_[1].kind=Kind::kRegular;
 s.drag_->areas.clear();s.drag_->placements.clear();
 s.drag_->batch_epoch=42;
 s.last_[0].kind=Kind::kRegular;
 ++s.batch_generation_;
 assert(!s.PrepareDrop(group));
 s.drag_->batch_epoch=0;
 assert(resolve(10)->split_join==0&&resolve(149)->split_join==0&&resolve(150)->split_join==1&&resolve(299)->split_join==1);
 assert(!resolve(10,21)->split_join&&resolve(10,21)->operation==Place::kBefore);
 assert(!resolve(10,56)->split_join&&resolve(10,56)->operation==Place::kAfter);
 auto&target=s.last_[0];target.kind=Kind::kSplit;target.id="anchor";target.ticket=0;target.profile_id.clear();target.panes={{"anchor:0",L"A",false,21},{"anchor:1",L"B",false,22}};
 assert(resolve(99)->split_join==0&&resolve(100)->split_join==1&&resolve(199)->split_join==1&&resolve(200)->split_join==2);
 target.panes.push_back({"anchor:2",L"C",false,23});
 for(int slot=0;slot<4;++slot)assert(resolve(float(slot*75))->split_join==size_t(slot));
 // Preview resolution keeps the production-shaped zero-ticket root and original pane keys.
 for(int tick=0;tick<8;++tick)assert(resolve(160)->split_join==2&&target.ticket==0&&target.panes.size()==3);
 s.drag_->areas.push_back({Place::kTabs,{0,0,300,500}});s.drag_->placements.push_back({Place::kTabs,"",77});
 target.panes.push_back({"anchor:3",L"D",false,24});assert(!resolve(160));
 int reads=0,prepares=0,ordinary=0;bool accept=true,released=false,retire=false;int32_t placement=0;
 s.prepare_pinned_placement_=[&](auto&id,auto ticket,auto where,auto&anchor){assert(id=="source"&&ticket==12&&anchor=="anchor"&&(where==Place::kBefore||where==Place::kAfter));++ordinary;return uint64_t{77};};
 // Both full-group edges actually reach generic preparation with the logical root, not pane0.
 auto above=resolve(160,21);assert(above&&!above->split_join&&above->anchor=="anchor"&&above->anchor_ticket==0&&above->operation==Place::kBefore);assert(s.PrepareDrop(above)->ticket==77);
 auto below=resolve(160,56);assert(below&&!below->split_join&&below->anchor=="anchor"&&below->anchor_ticket==0&&below->operation==Place::kAfter);assert(s.PrepareDrop(below)->ticket==77&&ordinary==2);
 target.panes.resize(2);ordinary=0;
 auto self=target;self.id="source";self.panes={{"source:0",L"A",false,21},{"source:1",L"B",false,22}};assert(!Sidebar::SidebarSplitJoinPosition(self,s.last_[1],{160,38},{0,20,300,37}));
 s.split_drop_.source=[&](auto&id,auto serial)->std::optional<SplitDragSource>{assert(id=="source"&&serial==9);++reads;return SplitDragSource{id,"p",12};};
 s.split_drop_.sidebar=[&](auto&id,auto serial,auto where,auto&anchor,auto ticket,bool up){assert(id=="source"&&serial==9&&anchor==target.id&&ticket==target.ticket);++prepares;placement=where;released=up;if(retire)s.drag_.reset();return accept?uint64_t{91}:0;};
 auto held=s.PrepareDrop(resolve(180));assert(held&&held->ticket==91&&held->anchor=="anchor"&&held->anchor_ticket==0&&placement==8&&!released&&ordinary==0);
 s.drag_->released=true;auto final=s.PrepareDrop(held);assert(final&&released&&reads==2&&prepares==2&&ordinary==0);
 accept=false;assert(!s.PrepareDrop(resolve(180))&&ordinary==0);accept=true;
 // A forged captured source profile/ticket still refuses before Native preparation.
 s.split_drop_.source=[](auto&id,auto)->std::optional<SplitDragSource>{return SplitDragSource{id,"forged",12};};assert(!s.PrepareDrop(resolve(180))&&prepares==3);
 s.split_drop_.source=[](auto&id,auto)->std::optional<SplitDragSource>{return SplitDragSource{id,"p",99};};assert(!s.PrepareDrop(resolve(180))&&prepares==3);
 s.split_drop_.source=[](auto&id,auto)->std::optional<SplitDragSource>{return SplitDragSource{id,"p",12};};
 // Standalone rows still require their real ticket; mixed target profiles are valid.
 target.kind=Kind::kRegular;target.id="target";target.panes.clear();target.profile_id="other";assert(!resolve(160));target.ticket=11;assert(resolve(160)->split_join==1);assert(s.PrepareDrop(resolve(180))&&prepares==4&&ordinary==0);
 retire=true;assert(!s.PrepareDrop(resolve(180))&&!s.drag_);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_batch_commands_only_allow_the_current_find_popup(self):
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        find = (ROOT / "platforms/windows/WinUI/PageFindBar.h").read_text()
        source = (
            r"""
#include <cassert>
#include <vector>
struct ToolTip {};
struct UIElement {
 int id;
 bool operator==(const UIElement&)const=default;
 explicit operator bool()const{return id!=0;}
 template<typename T>bool try_as()const{return id==2;}
};
struct Popup { UIElement element; UIElement Child()const{return element;} };
namespace Media::VisualTreeHelper{
 std::vector<Popup> popups;
 const auto& GetOpenPopupsForXamlRoot(int){return popups;}
}
struct Find {
 struct {bool open=true;bool IsOpen()const{return open;}} popup_;
 UIElement panel_{11};
 bool composing_=false;
"""
            + PEER.method(find, "bool composing()")
            + PEER.method(find, "bool OwnsPopup(")
            + r"""
};
struct View {
 struct {int XamlRoot()const{return 1;}} root_;
 struct Surface {
  bool open()const{return false;}
  bool covers_page()const{return false;}
  bool presented()const{return false;}
  bool media_open()const{return false;}
  bool blocks_page()const{return false;}
  bool FolderEditing()const{return false;}
  bool OwnsPopup(UIElement)const{return false;}
  bool OwnsMediaPreviewPopup(UIElement)const{return false;}
  bool OwnsSpaceEditorPopup(UIElement)const{return false;}
  bool OwnsReader(UIElement)const{return false;}
  bool TabMenuOwnsPopup(UIElement)const{return false;}
  bool FolderOwnsPopup(UIElement)const{return false;}
 } command_bar_,recent_tabs_,library_,page_actions_,spaces_,toast_,split_board_,split_resize_,website;
 bool blocked=false,find_open_=true;
 int native_=7;
 bool (*owns_form_popup_)(int,int,UIElement)=[](int owner,int root,UIElement child){
  return owner==7 && root==1 && child.id==12;
 };
 bool HasCompetingCommandSurface(bool, bool)const{return blocked;}
 Find find_bar_;
"""
            + PEER.method(view, "bool BrowsingSurfaceAvailable(")
            + PEER.method(view, "bool BatchSurfaceAvailable(")
            + r"""
};
int main(){
 View view;
 auto& popups=Media::VisualTreeHelper::popups;
 assert(view.BatchSurfaceAvailable());
 popups={{{11}}};
 assert(!view.BrowsingSurfaceAvailable(true,false) && view.BatchSurfaceAvailable());
 view.find_open_=false;assert(!view.BatchSurfaceAvailable());view.find_open_=true;
 view.find_bar_.popup_.open=false;assert(!view.BatchSurfaceAvailable());view.find_bar_.popup_.open=true;
 view.find_bar_.composing_=true;assert(!view.BatchSurfaceAvailable());view.find_bar_.composing_=false;
 view.blocked=true;assert(!view.BatchSurfaceAvailable());view.blocked=false;
 popups.push_back({{2}});assert(view.BatchSurfaceAvailable());
 popups.push_back({{12}});assert(!view.BatchSurfaceAvailable());
 popups={{{12}}};assert(!view.BatchSurfaceAvailable());
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_sidebar_projection_and_queued_selection_ownership(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        bridge = (ROOT / "platforms/windows/chromium/spaces_manager_bridge.h").read_text()
        rules = sidebar[sidebar.index("  struct BatchDestination {") : sidebar.index(" public:\n  void BindSelection(")]
        actual = "\n".join(
            PEER.method(sidebar, marker)
            for marker in (
                "void UpdateBatch(",
                "bool DeselectTabs(",
                "bool CloseSelection(",
                "void ResolveBatch(",
                "bool SendBatch(",
                "void QueueBatch(",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <vector>
"""
            + PEER.method(bridge, "enum class SpacesManagerAction")
            + ";\n"
            + PEER.method(bridge, "constexpr uint64_t SpacesManagerCapability(")
            + "\n"
            + PEER.method(bridge, "enum class SpacesManagerPlacement")
            + ";\n"
            + PEER.method(bridge, "enum class SpacesManagerProtectionMethod")
            + ";\n"
            + PEER.method(bridge, "struct SpacesManagerRequest {")
            + ";\n"
            + PEER.method(bridge, "struct SpacesManagerResult {")
            + ";\n"
            + bridge[bridge.index("using SidebarSelectionCallback") : bridge.index("struct SidebarSelectionApi")]
            + r"""
enum class SidebarRowKind {kRegular,kSplit,kEssential,kPin,kFolderTab,kFolder,kSidebar};
struct Pane { const char* id; bool selected=false; unsigned ticket=1; };
struct Row {SidebarRowKind kind; const char* id; bool selected=false;
 unsigned ticket=1; std::vector<Pane> panes{}; const wchar_t* title=L"Row";
 const Pane* split_panes=nullptr; size_t split_pane_count=0;bool pinned=false;};
struct Item {Row display;};
struct SpacesManagerColumn {
 bool selected=true, locked=false, protected_space=false;
 const char* id="desk"; const char* profile_id="profile";const wchar_t* name=L"Desk";
 uint64_t ticket=7, capabilities=SpacesManagerCapability(SpacesManagerAction::kMoveSelection);
 const Item* rows=nullptr; size_t row_count=0;
};
struct Sidebar {
 using BatchCommand=std::function<bool(const SpacesManagerRequest&)>;
 bool active_=true;
 std::vector<Row> last_;
 std::shared_ptr<int> lifetime_=std::make_shared<int>();
 bool pinned()const{return true;}
 std::string SelectedSpaceID()const{return "desk";}
 bool DragActive()const{return false;}
 bool rename=false;
 bool InlineTabRenameActive()const{return rename;}
 void PaintBatch(){}
 void AnnounceSelection(){}
 struct Queue {
  std::function<void()> task;
  Queue& DispatcherQueue(){return *this;}
  void TryEnqueue(std::function<void()> f){task=std::move(f);}
 } viewport_;
"""
            + rules
            + actual
            + r"""
};
int main(){
 using K=SidebarRowKind;
 Sidebar s;
 Pane panes[]={{"a"},{"b"}};
 // The manager also exposes b separately, and the hidden pin only there.
 Item items[]={{{K::kSidebar,"tail"}},{{K::kPin,"hidden"}},{{K::kSplit,"a",false,0,{},L"Split",panes,2}},
               {{K::kSidebar,"b"}},{{K::kEssential,"e"}},{{K::kPin,"pin"}}};
 SpacesManagerColumn column{};
 column.rows=items;column.row_count=std::size(items);
 s.last_={{K::kEssential,"e"},{K::kPin,"pin"},{K::kSplit,"a",false,0,{{"a:0"},{"a:1"}}},{K::kRegular,"tail",true}};
 int mutations=0;
 s.batch_command_=[&](const auto& request){
  assert(std::wstring(request.text,request.text_count)==L"e,pin,b,tail");
  assert(request.ticket==column.ticket);
  if(request.action==SpacesManagerAction::kCheckSelection)
    return request.placement==SpacesManagerPlacement::kPins;
  ++mutations;
  assert(request.request && request.action==SpacesManagerAction::kCloseSelection);
  return true;
 };
 s.resolve_selection_=[](void*,const char* space,const char* active,const char* clicked,
   const char* order,const char* selected,int32_t mods,void* sink,void(*visit)(void*,const char*)){
  assert(std::string_view(space)=="desk" && std::string_view(active)=="tail");
  assert(std::string_view(order)=="e,pin,a,b,tail,-hidden");
  if(mods==2){
   assert(std::string_view(clicked)=="tail" && !*selected);
   visit(sink,clicked);
  }else if(mods){
   assert(mods==3 && std::string_view(clicked)=="b" && !*selected);
   visit(sink,"e,pin,b,tail");
  }else{
   assert(!*clicked);visit(sink,selected);
  }
  return true;
 };
 auto publish=[&](uint64_t serial=0,bool committed=false){s.UpdateBatch({&column,1},{serial,false,committed,L""});};
 // Creating the set when its active pin is already hidden must not make
 // revealing that pin look like a change of active tab.
 auto resolver=s.resolve_selection_;
 s.last_.back().selected=false;
 // A collapsed folder inside a collapsed Pins section exposes only
 // kSidebar metadata with the selected and pinned flags until disclosure.
 for(auto kind:{K::kPin,K::kFolderTab,K::kSidebar}){
  items[1].display.kind=kind;
  items[1].display.pinned=true;
  items[1].display.selected=true;
  s.resolve_selection_=[](void*,const char*,const char* active,const char* clicked,
      const char* order,const char*,int32_t mods,void* sink,void(*visit)(void*,const char*)){
    assert(!*active && mods==1 && std::string_view(clicked)=="tail");
    assert(std::string_view(order)=="e,pin,a,b,tail,-hidden");
    visit(sink,clicked);return true;
  };
  publish();s.ResolveBatch("tail",1);
  assert(s.batch_active_=="hidden" && s.InBatch("tail") && !s.InBatch("hidden"));
  auto revealed=s.last_;
  revealed.push_back({kind==K::kPin?K::kPin:K::kFolderTab,"hidden",true});
  assert(!s.BatchActiveChanged(revealed));
  revealed.back().id="other";assert(s.BatchActiveChanged(revealed));
  assert(s.DeselectTabs());
 }
 items[1].display.selected=false;s.last_.back().selected=true;
 s.resolve_selection_=resolver;
 publish();
 s.ResolveBatch("tail",1,true);assert(s.InBatch("tail") && s.DeselectTabs());
 s.ResolveBatch("a:1",3);
 assert(s.InBatch("a:1") && !s.InBatch("a:0") && s.InBatch("e") && s.InBatch("pin"));
 assert(s.SendBatch({SpacesManagerPlacement::kPins,"desk",{},{}},true));
 assert(!s.SendBatch({SpacesManagerPlacement::kTabs,"desk",{},{}},true));
 s.rename=true;assert(s.CloseSelection() && !s.viewport_.task);s.rename=false;
 assert(s.CloseSelection());++column.ticket;publish();s.viewport_.task();assert(mutations==0);
 assert(s.CloseSelection());s.viewport_.task();assert(mutations==1 && s.batch_pending_);
 assert(s.CloseSelection());s.viewport_.task();assert(mutations==1);
 publish(s.batch_pending_,false);assert(s.InBatch("a:1") && !s.batch_pending_);
 assert(s.CloseSelection());s.viewport_.task();assert(mutations==2);
 publish(s.batch_pending_,true);assert(s.batch_ids_.empty() && !s.CloseSelection());
 s.ResolveBatch("a:1",3);assert(s.CloseSelection());
 column.locked=true;publish();s.viewport_.task();
 assert(s.batch_ids_.empty() && s.batch_panes_.empty() && mutations==2);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_inactive_split_close_follows_only_a_participating_selection(self):
        sidebar = (ROOT / "platforms/windows/WinUI/SidebarSpaces.h").read_text()
        actual = "\n".join(
            PEER.method(sidebar, marker)
            for marker in (
                "std::string BatchID(",
                "bool InBatch(",
                "hstring CloseSelectionLabel(",
                "bool SplitHasSelection(",
                "void InvokeSplitGroupClose(",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <vector>
using hstring = std::wstring;
enum class SidebarRowKind { kSplit };
enum class PinnedSplitAction { kCloseGroup };
struct Pane { std::string id; int ticket; bool selected = false; };
struct Row { SidebarRowKind kind; std::vector<Pane> panes; };
struct Button {
  int id;
  bool IsEnabled() const { return id != 0; }
  bool operator==(const Button&) const = default;
};
struct Sidebar {
  struct { std::function<int(std::string, int, PinnedSplitAction, std::string)> prepare;
           std::function<void(int)> commit; std::function<bool()> can_commit; } split_actions_;
  struct Control { Button split_close; };
  std::vector<Control> controls_{{{1}}};
  std::vector<Row> last_{{SidebarRowKind::kSplit, {{"s:0", 10}, {"s:1", 11}}}};
  std::map<std::string, std::string> batch_panes_{{"s:0","A"}, {"s:1","B"}};
  std::set<std::string> batch_ids_, closed;
  void CloseSelection() { closed = batch_ids_; }
"""
            + actual
            + r"""
};
int main() {
  Sidebar bar;
  int prepared = 0, committed = 0;
  bar.split_actions_.can_commit = [] { return true; };
  bar.split_actions_.prepare = [&](auto id, int ticket, auto, auto) {
    assert(id == "s:0" && ticket == 10);
    return ++prepared;
  };
  bar.split_actions_.commit = [&](int token) { assert(token == ++committed); };
  bar.batch_ids_ = {"unrelated"};
  bar.InvokeSplitGroupClose({1});
  assert(committed == 1 && bar.closed.empty());
  bar.batch_ids_.insert("B");
  assert(bar.CloseSelectionLabel() == L"Close 2 Selected Tabs");
  bar.InvokeSplitGroupClose({1});
  assert(bar.closed == bar.batch_ids_ && !bar.closed.contains("A"));
  bar.closed.clear();
  bar.batch_ids_ = {"A"};
  assert(bar.CloseSelectionLabel() == L"Close 1 Selected Tab");
  bar.InvokeSplitGroupClose({2});
  bar.last_.front().panes.front().selected = true;
  bar.InvokeSplitGroupClose({1});
  assert(bar.closed.empty() && prepared == 1);
  bar.last_.front().panes.front().selected = false;
  bar.InvokeSplitGroupClose({1});
  assert(bar.closed == bar.batch_ids_ && prepared == 1);
  bar.batch_ids_.clear();
  bar.InvokeSplitGroupClose({1});
  assert(committed == 2);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_live_preview_reentry_preserves_source_and_replacements(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        available = PEER.method(view, "bool CanUsePinnedSplit() const")
        state = PEER.method(native, "struct PinnedSplitDragPreview {") + ";"
        drop = PEER.method(native, "struct PinnedSplitDrop {") + ";"
        actual = "\n".join(
            PEER.method(native, marker)
            for marker in (
                "bool CanPresentPinnedSplit(",
                "bool CanRunPinnedSplit(",
                "bool OwnsPinnedSplitDragPreview(",
                "bool PinnedSplitDragPageCurrent(",
                "bool PinnedSplitDragTicketCurrent(",
                "bool CurrentPinnedSplitDragPreview(",
                "void ClearPinnedSplitDragVisuals(",
                "void ReconcilePinnedSplitDragPage(",
                "bool RestorePinnedSplitDragPreview(",
                "bool PositionPinnedSplitDragPreview(",
                "bool AttachPinnedSplitDragPage(",
                "std::optional<PinnedRendererFocusTarget> PinnedSplitDragFocusTarget(",
                "void CancelPinnedSplitDrop(",
                "bool RestorePinnedSplitDragLayout(",
                "bool CommitPinnedSplitDrop(",
                "void UpdatePanes(",
            )
        )
        source = (
            r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND=void*;using UINT=unsigned;using LONG=long;template<class T>using raw_ptr=T*;
struct InertLog {
 template<class T> InertLog& operator<<(const T&) { return *this; }
};
struct IgnoreLog { void operator&(const InertLog&) {} };
#define VLOG(level) true ? (void)0 : IgnoreLog{} & InertLog{}
#define VLOG_IS_ON(level) false
HWND H(int value){return reinterpret_cast<HWND>(intptr_t(value));}
HWND focus=H(3),capture=H(23);int inputs=0,axes=0,closed=0,commits=0,release_count=0,release_at=0;
HWND foreground=H(1);
std::function<void()>source_detach,source_attach,preview_attach,preview_detach,positioned,released,host_closed,requested_focus;
void Run(std::function<void()>&hook){auto once=std::exchange(hook,{});if(once)once();}
void Release(){if(++release_count==release_at)Run(released);}
void Reset(){assert(!inputs&&!axes);focus=H(3);capture=H(23);foreground=H(1);commits=closed=release_count=release_at=0;source_detach=source_attach=preview_attach=preview_detach=positioned=released=host_closed=requested_focus={};}
HWND GetForegroundWindow(){return foreground;}bool IsWindowVisible(HWND hwnd){return hwnd==H(1);}
bool IsWindowEnabled(HWND hwnd){return hwnd==H(1);}bool IsIconic(HWND){return false;}
HWND GetFocus(){return focus;}HWND GetCapture(){return capture;}HWND GetParent(HWND){return H(1);}UINT GetDpiForWindow(HWND){return 96;}
struct POINT{LONG x,y;};bool ScreenToClient(HWND,POINT*){return true;}int MulDiv(int a,int b,int c){return a*b/c;}constexpr int SWP_NOACTIVATE=1;const HWND HWND_TOP=H(100);
int native_x=0,native_y=0,native_width=0,native_height=0,positions=0;
bool SetWindowPos(HWND,HWND,int x,int y,int w,int h,int){native_x=x;native_y=y;native_width=w;native_height=h;++positions;Run(positioned);return true;}
namespace base{
template<class Signature>struct RepeatingCallback;
template<>struct RepeatingCallback<bool()>{std::function<bool()>fn;bool Run()const{return fn();}};
template<class F,class... Args>RepeatingCallback<bool()>BindRepeating(F fn,Args... args){
 return {[=]{return fn(args...);}};
}  // BindRepeating
template<class T>struct WeakPtr{T*p=nullptr;std::weak_ptr<int>token;WeakPtr()=default;WeakPtr(T*v):p(v),token(v?v->life:std::shared_ptr<int>{}){}T*get()const{return token.expired()?nullptr:p;}T*operator->()const{return get();}T&operator*()const{return *get();}explicit operator bool()const{return get();}bool operator==(const WeakPtr&v)const{return get()==v.get();}};
template<class T>struct Factory{T*p;WeakPtr<T>GetWeakPtr()const{return {p};}};
}
namespace gfx{
struct Size{int w=0,h=0;bool IsEmpty()const{return w<=0||h<=0;}int width()const{return w;}int height()const{return h;}};
struct Point{int left=0,top=0;Point()=default;Point(int x,int y):left(x),top(y){}int x()const{return left;}int y()const{return top;}};
struct Rect{int x=0,y=0,w=800,h=600;Rect()=default;Rect(int a,int b,int c,int d):x(a),y(b),w(c),h(d){}explicit Rect(Size s):w(s.w),h(s.h){}Size size()const{return {w,h};}bool operator==(const Rect&)const=default;};
}
namespace aura{struct Window{std::shared_ptr<int>life=std::make_shared<int>(0);};}
namespace views{struct WebView;struct Widget;}
namespace content{
struct Frame;struct WeakDocumentPtr{Frame*frame=nullptr;int document=0;Frame*AsRenderFrameHostIfValid()const;};
struct RenderWidgetHostViewBase{aura::Window native;HWND endpoint=H(3);aura::Window*GetNativeView(){return &native;}HWND AccessibilityGetAcceleratedWidget(){return endpoint;}};
struct Frame{int document=1;WeakDocumentPtr GetWeakDocumentPtr(){return {this,document};}};
Frame*WeakDocumentPtr::AsRenderFrameHostIfValid()const{return frame&&frame->document==document?frame:nullptr;}
struct WebContents{
 std::shared_ptr<int>life=std::make_shared<int>(0);Frame frame;RenderWidgetHostViewBase view;void*owner=nullptr;std::string profile="profile",draft="retained draft",history="retained history";int focuses=0;views::WebView*host=nullptr;
 struct ScopedIgnoreInputEvents{ScopedIgnoreInputEvents(){++inputs;}~ScopedIgnoreInputEvents(){--inputs;Release();}};
 Frame*GetPrimaryMainFrame(){return &frame;}RenderWidgetHostViewBase*GetRenderWidgetHostView(){return &view;}void*GetDelegate(){return owner;}bool IsBeingDestroyed(){return false;}bool IsCrashed(){return false;}void Focus(){++focuses;}base::WeakPtr<WebContents>GetWeakPtr(){return this;}
};
}
namespace views{
struct View{virtual~View()=default;bool visible=true;gfx::Rect bounds;Widget*widget=nullptr;void SetVisible(bool value){visible=value;}bool GetVisible()const{return visible;}gfx::Rect GetLocalBounds()const{return {0,0,bounds.w,bounds.h};}void InvalidateLayout(){}Widget*GetWidget()const{return widget;}};
struct WebView:View{
 struct ScopedAxDisconnectLock{ScopedAxDisconnectLock(){++axes;}~ScopedAxDisconnectLock(){--axes;Release();}};
 content::WebContents*page=nullptr;bool preview=false;int bounds_calls=0;
 ~WebView()override{if(page&&page->host==this)page->host=nullptr;}
 content::WebContents*web_contents()const{return page;}
 void SetWebContents(content::WebContents*value){if(page==value)return;if(page&&page->host==this)page->host=nullptr;page=value;if(value){assert(!value->host||value->host==this);value->host=this;}if(preview){if(value)Run(preview_attach);else Run(preview_detach);}else{if(value)Run(source_attach);else Run(source_detach);}}
 void SetBoundsRect(gfx::Rect value){bounds=value;++bounds_calls;}
 void RequestFocus(){if(page)focus=page->view.endpoint;Run(requested_focus);}
};
struct Widget{std::shared_ptr<int>life=std::make_shared<int>(0);bool closed=false;int shows=0;std::unique_ptr<WebView>web;
 bool IsClosed()const{return closed;}void CloseNow(){closed=true;++::closed;Run(host_closed);}bool IsVisible()const{return shows>0;}void ShowInactive(){++shows;}void LayoutRootViewIfNecessary(){}base::WeakPtr<Widget>GetWeakPtr(){return this;}};
HWND HWNDForWidget(Widget*){return H(5);}
}
namespace appearance{constexpr double kDefaultBackgroundOpacity=1;}
struct SpaceBackdropStyle{std::optional<bool>dark;std::string tint;double opacity;std::optional<int>gradient;};
constexpr size_t kSplitLimit=4;
std::vector<gfx::Rect>ResizedSplitFrames(gfx::Rect r,int,int){return {r};}
enum class PinnedSplitSidebarPlacement{kJoinBeforeFirst=7};
struct SplitSizing{operator int()const{return 0;}};
struct PinnedDragTarget{struct Row{uint64_t ticket=0;}target;};
struct AvailablePeer{
 HWND native_=H(1);std::function<bool()>pinned_split_owner_=[] {return true;};
 bool SplitSurfaceAvailable()const{return true;}
 bool BrowsingFocusAvailable(bool)const{return GetFocus()==H(3);}
"""
            + available
            + r"""
};
struct WindowsWindow{
 std::shared_ptr<int>life=std::make_shared<int>(0);
 struct PinnedRendererFocusTarget{int document=1;HWND hwnd=H(3);};
"""
            + state
            + r"""
 using Layout=int;
 struct RegularSplitIntent{
  std::string target="tab",layout="columns";std::vector<std::string>order;
  uint64_t workspace_revision=1;std::optional<int>sidebar_drop;
 };
 struct PinnedSplitClose{};
"""
            + drop
            + r"""

 struct SplitGroup{int layout=0;std::vector<base::WeakPtr<content::WebContents>>pages;content::WebContents*selected=nullptr;SplitSizing sizing;std::vector<std::string>pane_ids={};};
 struct Pane{views::View*frame=nullptr;views::WebView*web=nullptr;views::View*selection=nullptr;bool selected=false;};
 struct Motion{bool running=true;void Stop(){running=false;}}pinned_split_motion_;
 AvailablePeer availability;
 struct Api{
  bool(*available)(HWND,void*)=[](HWND owner,void* peer){
   auto& view=*static_cast<AvailablePeer*>(peer);
   return owner==view.native_ && view.CanUsePinnedSplit();
  };
 }api;
 struct Qv{bool promotion_staged=false,access_parked=false;};std::optional<Qv>pinned_quick_view_surface_;
 std::shared_ptr<PinnedSplitDragPreview>pinned_split_preview_;bool pinned_split_reconcile_=false;
 std::optional<PinnedSplitDrop>pinned_split_drop_;std::unique_ptr<views::Widget>renderer_;views::View*board_=nullptr,*pinned_split_slot_=nullptr;HWND host_=H(1);
 std::array<Pane,kSplitLimit>panes_;std::vector<std::unique_ptr<views::View>>storage;views::View board,slot;content::WebContents*model=nullptr;std::optional<int>split_layout_;Api*pinned_split_api_=&api;
 base::Factory<WindowsWindow>weak_factory_{this};int reconciliations=0,layouts=0;
 explicit WindowsWindow(content::WebContents*p):model(p){renderer_=std::make_unique<views::Widget>();board_=&board;pinned_split_slot_=&slot;slot.widget=renderer_.get();for(auto&pane:panes_){auto f=std::make_unique<views::View>();auto w=std::make_unique<views::WebView>();auto s=std::make_unique<views::View>();pane={f.get(),w.get(),s.get(),false};storage.push_back(std::move(f));storage.push_back(std::move(w));storage.push_back(std::move(s));}model->owner=this;panes_[0].web->SetWebContents(model);}
 ~WindowsWindow(){life.reset();}
 void ReplaceRenderer(){renderer_.reset();for(auto&pane:panes_)pane.web->SetWebContents(nullptr);storage.clear();renderer_=std::make_unique<views::Widget>();for(auto&pane:panes_){auto f=std::make_unique<views::View>();auto w=std::make_unique<views::WebView>();auto s=std::make_unique<views::View>();pane={f.get(),w.get(),s.get(),false};storage.push_back(std::move(f));storage.push_back(std::move(w));storage.push_back(std::move(s));}slot.widget=renderer_.get();slot.visible=false;}
 struct DropApi{bool(*captured)(HWND,void*,uint64_t,HWND,bool)=nullptr;};
 bool pinned_split_drop_bound_=false;DropApi*pinned_split_drop_api_=nullptr;
 struct {
  content::WebContents*source=nullptr;
  bool active()const{return source;}
  bool Owns(content::WebContents*p)const{return p==source;}
  content::WebContents*page(){return source;}
  void Exit(){source=nullptr;}
 }website_fullscreen_;
 bool InActiveSpace(content::WebContents*p)const{return p==model;}
 bool pinned_split_bound_=true,full_regular_ui_=true,parked_=false,primary_ready_=false,
  regular_child_ready_=false,pinned_close_queued_=false,pinned_retire_failed_=false,
  command_open_=false,pinned_recent_=false,pinned_library_=false;
 uint64_t pinned_split_input_=0,workspace_revision=1;SplitSizing split_sizing_;
 std::vector<base::WeakPtr<content::WebContents>> other_pages;
 std::optional<RegularSplitIntent> committed;
 content::WebContents*active()const{return model;}const std::string*ProfileID(content::WebContents*p)const{return &p->profile;}
 bool IsWorkspacePageAccessible(content::WebContents*p)const{return p;}
 bool SupportsRegularSplitActions()const{return true;}bool IsPinnedRegularOwner()const{return host_==H(1);}
 bool CanTraversePinnedSplitClose(const PinnedSplitClose*)const{return true;}
 bool CanTraversePageFocus()const{return GetFocus()==H(3)||GetFocus()==host_;}
 bool RecentTabsForeground(HWND hwnd)const{return GetForegroundWindow()==hwnd;}
 std::optional<int> PreviousSplitFrames(const SplitGroup*){return std::nullopt;}
 void DetachPaneTools(size_t){}
 void UpdatePaneTools(size_t,base::WeakPtr<content::WebContents>){}
 void StartSplitRearrangement(const SplitGroup&,int){assert(false);}
 void ValidatePinnedSplitResize(){}
 bool folio_tabs_bound_=false;
 std::optional<SplitGroup>DisplaySplit()const{return GetActiveSplit();}
 std::optional<SplitGroup>GetActiveSplit()const{
  SplitGroup group{0,{model},model,{}};
  group.pages.insert(group.pages.end(),other_pages.begin(),other_pages.end());
  return group;
 }
 std::optional<SpaceBackdropStyle>GetActiveSpaceBackdrop()const{return std::nullopt;}void RefreshSplitSelectionAccent(SpaceBackdropStyle){}
 bool UpdateProtectedPageHold(content::WebContents*,views::WebView*){return true;}
 std::optional<PinnedRendererFocusTarget>CapturePinnedRendererFocusTarget(content::WebContents&p,HWND,HWND hwnd)const{return PinnedRendererFocusTarget{p.frame.document,hwnd};}
 bool MatchesPinnedRendererFocusTarget(const PinnedRendererFocusTarget&t,content::WebContents&p,HWND)const{return t.document==p.frame.document&&t.hwnd==p.view.endpoint;}
 void*PinnedSettingsContext(){return &availability;}
 std::optional<std::string>PinnedSplitDropTab(const char* id,uint64_t ticket){
  if(!id||!*id)return std::nullopt;
  if(!ticket){
   const auto split=GetActiveSplit();
   if(split)for(const auto& page:split->pages)if(SidebarPageTabID(page.get())==id)return std::string(id);
   return std::nullopt;
  }
  return std::string(id)=="ui"&&ticket==17 ? std::optional<std::string>("tab") : std::nullopt;
 }
 bool ValidateRegularSplitDrop(const RegularSplitIntent& intent)const{return intent.workspace_revision==workspace_revision;}
 base::RepeatingCallback<bool()>SplitFocusGuard(){return {[]{return GetFocus()==H(3);}};}
 std::optional<PinnedDragTarget>CurrentPinnedSplitSidebarSource(const char*){return std::nullopt;}
 std::string SidebarPageTabID(content::WebContents* page){
  if(page==model)return "tab";
  if(other_pages.size()==2 && page==other_pages[0].get())return "second";
  if(other_pages.size()==2 && page==other_pages[1].get())return "third";
  return {};
 }
 bool CanApplyRegularSplit(){return true;}bool CanFocusAfterSpaceSwitch(){return true;}
 void FocusPinnedSplitAfterCommand(){}
 bool CommitRegularSplit(const RegularSplitIntent& intent,base::RepeatingCallback<bool()>,std::u16string*){
  ++commits;committed=intent;
  assert(!GetCapture() && !pinned_split_preview_ && panes_[0].web->page==model);
  return true;
 }void LayoutPanes(){++layouts;}void ShowRegularWindowWarning(const char16_t*,std::u16string){}
 void AnimatePinnedSplitFrames(std::array<gfx::Rect,kSplitLimit>,bool){pinned_split_motion_.running=false;}
"""
            + actual
            + r"""
};
using State=WindowsWindow::PinnedSplitDragPreview;
std::shared_ptr<State>Make(const std::shared_ptr<WindowsWindow>&owner,content::WebContents&page,bool source=true){
 auto state=std::make_shared<State>();state->serial=7;state->row_ticket=17;state->tab="tab";state->ui_id="ui";state->profile="profile";state->capture=H(23);state->renderer=owner->renderer_.get();state->page=&page;state->document=page.frame.GetWeakDocumentPtr();state->native_view=&page.view.native;state->size=state->size_from=state->size_to={300,400};state->cursor={400,100};state->busy=true;
 state->widget=std::make_unique<views::Widget>();state->widget->web=std::make_unique<views::WebView>();state->web=state->widget->web.get();state->web->preview=true;
 if(source){state->pane=0;state->source=owner->panes_[0].web;state->selection_visible=true;state->source_ax=std::make_unique<views::WebView::ScopedAxDisconnectLock>();}
 state->input.emplace();state->preview_ax=std::make_unique<views::WebView::ScopedAxDisconnectLock>();state->focus=owner->PinnedSplitDragFocusTarget(page);owner->pinned_split_preview_=state;owner->pinned_split_drop_=WindowsWindow::PinnedSplitDrop{};owner->pinned_split_drop_->serial=7;owner->pinned_split_drop_->ticket=11;owner->pinned_split_drop_->row_ticket=17;owner->pinned_split_drop_->ui_id="ui";owner->pinned_split_drop_->capture=H(23);owner->pinned_split_drop_->widget=owner->renderer_.get();owner->slot.visible=true;return state;
}
void Clean(std::shared_ptr<WindowsWindow>&owner,std::shared_ptr<State>&state){if(owner){if(state)state->busy=false;owner->CancelPinnedSplitDrop(0,false);}state.reset();owner.reset();}
void CheckReleasedDrop(const std::string& layout,const std::vector<std::string>& order,int refusal){
 Reset();content::WebContents page,second,third;
 auto owner=std::make_shared<WindowsWindow>(&page);
 second.owner=third.owner=owner.get();
 owner->other_pages={&second,&third};owner->split_layout_=0;
 owner->panes_[1].web->SetWebContents(&second);owner->panes_[2].web->SetWebContents(&third);
 auto state=Make(owner,page);
 state->row_ticket=0;state->ui_id="tab";
 owner->pinned_split_drop_->row_ticket=0;owner->pinned_split_drop_->ui_id="tab";
 owner->pinned_split_drop_->intent.layout=layout;owner->pinned_split_drop_->intent.order=order;
 const uint64_t ticket=owner->pinned_split_drop_->ticket;
 assert(owner->AttachPinnedSplitDragPage(state,ticket));state->busy=false;
 assert(owner->CurrentPinnedSplitDragPreview() && !owner->panes_[0].web->page);
 bool publication_cancel_called=false,ticket_erased=false;
 source_attach=[&]{
  assert(owner->pinned_split_drop_ && owner->pinned_split_drop_->ticket==ticket);
  if(refusal==4){
   assert(owner->pinned_split_drop_->released && state->restoring);
   publication_cancel_called=true;
   owner->CancelPinnedSplitDrop(state->serial,false);
   ticket_erased=!owner->pinned_split_drop_;
  }
 };
 owner->pinned_split_drop_->released=true;capture=nullptr;
 if(refusal==1)owner->CancelPinnedSplitDrop(7,false);
 if(refusal==2)++owner->workspace_revision;
 if(refusal==3)foreground=H(99);
 assert(owner->CommitPinnedSplitDrop(H(1),7,ticket)==(refusal==0));
 assert(owner->panes_[0].web->page==&page && !inputs && !axes);
 assert(owner->panes_[1].web->page==&second && owner->panes_[2].web->page==&third);
 assert(!owner->pinned_split_preview_ && !owner->pinned_split_drop_ && !owner->slot.visible);
 if(refusal==4)assert(publication_cancel_called && ticket_erased);
 if(refusal==0){
  assert(commits==1 && owner->committed->layout==layout && owner->committed->order==order);
  assert(!owner->CommitPinnedSplitDrop(H(1),7,ticket) && commits==1);
 }else assert(!commits && !owner->committed);
 Clean(owner,state);
}
int main(){
 CheckReleasedDrop("columns",{"third","second","tab"},0);
 CheckReleasedDrop("bottomRow",{"second","third","tab"},0);
 for(int refusal=1;refusal<=4;++refusal)CheckReleasedDrop("bottomRow",{"second","third","tab"},refusal);
 {Reset();content::WebContents page;auto owner=std::make_shared<WindowsWindow>(&page);focus=H(4);assert(!owner->PinnedSplitDragFocusTarget(page));focus=H(3);assert(owner->PinnedSplitDragFocusTarget(page));auto state=Make(owner,page);assert(owner->AttachPinnedSplitDragPage(state,11));state->busy=false;assert(owner->CurrentPinnedSplitDragPreview()&&owner->PositionPinnedSplitDragPreview({300,400}));assert(owner->PositionPinnedSplitDragPreview({300,400})&&state->widget->shows==1);const int x=native_x,y=native_y;assert(native_width==800&&native_height==600);assert(state->web->bounds==(gfx::Rect{250,0,300,400}));assert(owner->PositionPinnedSplitDragPreview({700,150}));assert(native_x==x&&native_y==y&&native_width==800&&native_height==600&&state->web->bounds==(gfx::Rect{50,0,700,150}));assert(owner->PositionPinnedSplitDragPreview({150,550}));assert(native_x==x&&native_y==y&&native_width==800&&native_height==600&&state->web->bounds==(gfx::Rect{325,0,150,550}));const int before=positions;assert(!owner->PositionPinnedSplitDragPreview({900,400})&&positions==before);assert(state->web->page==&page&&page.draft=="retained draft");assert(owner->panes_[0].frame->bounds==(gfx::Rect{}));owner->CancelPinnedSplitDrop(7,false);assert(!owner->pinned_split_drop_&&!owner->pinned_split_preview_&&!owner->slot.visible&&!owner->pinned_split_motion_.running&&owner->panes_[0].web->page==&page&&!inputs&&!axes&&page.draft=="retained draft"&&page.history=="retained history");Clean(owner,state);}
 {Reset();content::WebContents page,newer;WindowsWindow owner(&page);
  owner.website_fullscreen_.source=&page;
  owner.UpdatePanes(nullptr);assert(owner.website_fullscreen_.active());
  owner.model=&newer;owner.UpdatePanes(nullptr);assert(!owner.website_fullscreen_.active());}
 for(int event=0;event<2;++event){for(int change=0;change<4;++change){Reset();content::WebContents page,newer;auto owner=std::make_shared<WindowsWindow>(&page);newer.owner=owner.get();newer.view.endpoint=H(4);auto state=Make(owner,page);auto weak=owner->weak_factory_.GetWeakPtr();auto callback=[&]{if(change==0)owner.reset();else if(change==1)owner->pinned_split_drop_.reset();else if(change==2){owner->pinned_split_drop_->ticket=99;++page.frame.document;const auto group=owner->GetActiveSplit();owner->UpdatePanes(&*group);}else{owner->model=&newer;const auto group=owner->GetActiveSplit();owner->UpdatePanes(&*group);}};
 if(event==0)source_detach=callback;else preview_attach=callback;assert(!owner->AttachPinnedSplitDragPage(state,11));state->busy=false;if(owner){owner->RestorePinnedSplitDragPreview(state);owner->CancelPinnedSplitDrop(0,false);assert(!owner->pinned_split_preview_&&!owner->pinned_split_drop_&&!owner->slot.visible&&!owner->pinned_split_motion_.running&&owner->panes_[0].web->page==owner->model);}else assert(!weak);Clean(owner,state);assert(!inputs&&!axes);}}
 {Reset();content::WebContents page;auto owner=std::make_shared<WindowsWindow>(&page);auto state=Make(owner,page);assert(owner->AttachPinnedSplitDragPage(state,11));state->busy=false;preview_detach=[&]{++page.frame.document;const auto group=owner->GetActiveSplit();owner->UpdatePanes(&*group);assert(!owner->panes_[0].web->page);};owner->CancelPinnedSplitDrop(7,false);assert(!owner->pinned_split_drop_&&!owner->pinned_split_preview_&&!owner->slot.visible&&!owner->pinned_split_motion_.running&&owner->panes_[0].web->page==&page);Clean(owner,state);}
 for(int phase=1;phase<=3;++phase){for(int action=0;action<3;++action){Reset();content::WebContents page;auto owner=std::make_shared<WindowsWindow>(&page);auto state=Make(owner,page);assert(owner->AttachPinnedSplitDragPage(state,11));state->busy=false;release_at=phase;released=[&]{if(action==0)owner.reset();else if(action==1)owner->CancelPinnedSplitDrop(7,false);else{owner->pinned_split_drop_->ticket=99;++page.frame.document;}};owner->CancelPinnedSplitDrop(7,false);if(owner){if(action==2)assert(owner->pinned_split_drop_&&owner->pinned_split_drop_->ticket==99);owner->CancelPinnedSplitDrop(0,false);assert(!owner->pinned_split_drop_&&!owner->pinned_split_preview_&&!owner->slot.visible&&!owner->pinned_split_motion_.running&&owner->panes_[0].web->page==&page);}Clean(owner,state);assert(!inputs&&!axes);}}
 for(int action=0;action<3;++action){Reset();content::WebContents page;auto owner=std::make_shared<WindowsWindow>(&page);auto state=Make(owner,page);assert(owner->AttachPinnedSplitDragPage(state,11));state->busy=false;const auto before=state->web->bounds_calls;positioned=[&]{if(action==0)owner.reset();else if(action==1)owner->pinned_split_drop_.reset();else{owner->pinned_split_drop_->ticket=99;}};assert(!owner->PositionPinnedSplitDragPreview({350,400}));assert(state->web->bounds_calls==before&&!state->widget->shows);if(owner){owner->RestorePinnedSplitDragPreview(state);owner->CancelPinnedSplitDrop(0,false);}Clean(owner,state);}
 for(int action=0;action<3;++action){Reset();content::WebContents page;auto owner=std::make_shared<WindowsWindow>(&page);auto state=Make(owner,page);assert(owner->AttachPinnedSplitDragPage(state,11));state->busy=false;owner->pinned_split_drop_->released=true;capture=nullptr;host_closed=[&]{if(action==0)owner.reset();else if(action==1)owner->CancelPinnedSplitDrop(7,false);else owner->pinned_split_drop_->ticket=99;};assert(!owner->CommitPinnedSplitDrop(H(1),7,11)&&!commits);if(owner){if(action==2)assert(owner->pinned_split_drop_->ticket==99);owner->CancelPinnedSplitDrop(0,false);assert(!owner->pinned_split_drop_&&!owner->pinned_split_preview_&&!owner->slot.visible&&!owner->pinned_split_motion_.running);}Clean(owner,state);}
 {Reset();content::WebContents page;auto owner=std::make_shared<WindowsWindow>(&page);auto state=Make(owner,page);assert(owner->AttachPinnedSplitDragPage(state,11));state->busy=false;requested_focus=[&]{focus=H(4);};owner->CancelPinnedSplitDrop(7,false);assert(!page.focuses);Clean(owner,state);}
 {Reset();content::WebContents page,newer;auto owner=std::make_shared<WindowsWindow>(&page);newer.owner=owner.get();newer.view.endpoint=H(4);auto state=Make(owner,page);std::shared_ptr<State>replacement;source_detach=[&]{replacement=Make(owner,newer,false);replacement->busy=false;replacement->web->SetWebContents(&newer);owner->pinned_split_drop_->ticket=99;};assert(!owner->AttachPinnedSplitDragPage(state,11));state->busy=false;owner->RestorePinnedSplitDragPreview(state);assert(owner->pinned_split_preview_==replacement&&!replacement->widget->IsClosed()&&owner->pinned_split_drop_->ticket==99);owner->CancelPinnedSplitDrop(0,false);assert(owner->panes_[0].web->page==&page&&!owner->pinned_split_preview_);replacement.reset();Clean(owner,state);}
 for(int boundary=0;boundary<4;++boundary){Reset();content::WebContents page,newer;auto owner=std::make_shared<WindowsWindow>(&page);newer.owner=owner.get();newer.view.endpoint=H(4);auto state=Make(owner,page);std::shared_ptr<State>replacement;auto replace=[&]{replacement=Make(owner,newer,false);replacement->busy=false;replacement->web->SetWebContents(&newer);owner->pinned_split_drop_->ticket=99;};
 if(boundary==0){preview_attach=replace;assert(!owner->AttachPinnedSplitDragPage(state,11));state->busy=false;owner->RestorePinnedSplitDragPreview(state);}else{assert(owner->AttachPinnedSplitDragPage(state,11));state->busy=false;if(boundary==1){positioned=replace;assert(!owner->PositionPinnedSplitDragPreview({350,400}));owner->RestorePinnedSplitDragPreview(state);}else if(boundary==2){release_at=1;released=replace;owner->CancelPinnedSplitDrop(7,false);}else{host_closed=replace;owner->pinned_split_drop_->released=true;capture=nullptr;assert(!owner->CommitPinnedSplitDrop(H(1),7,11));}}
 assert(owner->pinned_split_preview_==replacement&&!replacement->widget->IsClosed()&&replacement->web->page==&newer&&owner->pinned_split_drop_->ticket==99&&!commits&&!page.focuses);owner->CancelPinnedSplitDrop(0,false);assert(owner->panes_[0].web->page==&page&&!owner->pinned_split_preview_&&!owner->slot.visible&&!owner->pinned_split_motion_.running);replacement.reset();Clean(owner,state);}
 {Reset();content::WebContents page;auto owner=std::make_shared<WindowsWindow>(&page);auto state=Make(owner,page);source_detach=[&]{owner->ReplaceRenderer();};assert(!owner->AttachPinnedSplitDragPage(state,11));state->busy=false;owner->RestorePinnedSplitDragPreview(state);owner->CancelPinnedSplitDrop(0,false);assert(!owner->pinned_split_preview_&&owner->panes_[0].web->page==&page&&!owner->slot.visible&&!owner->pinned_split_motion_.running);Clean(owner,state);}
 assert(!inputs&&!axes);
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_regular_pane_menu_uses_the_named_member_and_current_document(self):
        windows = ROOT / "platforms/windows/chromium"
        native = (windows / "window.cc").read_text()
        ui = (windows / "ui_bridge.h").read_text()
        core = (ROOT / "platforms/desktop/prototype/aven_core_bridge.h").read_text()
        declarations = "\n".join(
            PEER.method(native, marker) + ";"
            for marker in ("struct PinnedSplitCloseTarget {", "struct PinnedSplitRequest {")
        )
        methods = native[
            native.index("  auto LocalSidebarSplitGroups(") : native.index(
                "  base::RepeatingCallback<bool()> SplitFocusGuard()"
            )
        ]
        methods += PEER.method(native, "bool CommitPinnedSplit(HWND owner,")
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        methods += PEER.method(desktop, "bool Desktop::CloseSplitPane(").replace("Desktop::", "")
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <set>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND = int;
using GURL = std::string;
namespace base {
template<class... Args> auto BindOnce(Args... args){return std::bind_front(args...);}
template<class... Args> auto BindRepeating(Args... args){return std::bind_front(args...);}
template<class T> struct WeakPtr {
  T* p = nullptr;
  T* get() const { return p; }
  T* operator->() const { return p; }
  explicit operator bool() const { return p; }
};
}
namespace views {
struct Widget { base::WeakPtr<Widget> GetWeakPtr() {return {this};} };
}
namespace content {
struct Frame;
struct WeakDocumentPtr {
  Frame* frame = nullptr;
  Frame* AsRenderFrameHostIfValid() const {return frame;}
};
struct Frame { WeakDocumentPtr GetWeakDocumentPtr(){return {this};} };
struct WebContents {
  std::string id;
  void* owner;
  Frame frame = {}, replacement = {};
  Frame* document = &frame;
  bool pending = false;
  std::string space_id="space";
  Frame* GetPrimaryMainFrame(){return document;}
  base::WeakPtr<WebContents> GetWeakPtr(){return {this};}
  void* GetDelegate(){return owner;}
  bool IsBeingDestroyed(){return false;}
  WebContents& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
  GURL GetLastCommittedURL(){return "https://test.invalid/"+id;}
};
}
enum class PinnedSidebarAction { kSelect };
enum class PinnedDuplicateTabAction { kDuplicate };
"""
            + PEER.method(ui, "enum class PinnedSplitAction {")
            + ";\n"
            + PEER.method(core, "enum AvenCoreSplitOperation {")
            + r""";
struct Window {
  using Desktop=Window;
  struct TabState { static auto Get(content::WebContents* page){return page;} };
  struct Weak { Window* owner; base::WeakPtr<Window> GetWeakPtr(){return {owner};} } weak_{this};
  Window* swift_workspace_=this;
  std::string active_space_id_="space";
  std::function<void()> consent;
  bool SupportsTabClose(){return true;}
  void ShowRegularTabCloseError(std::u16string){assert(false);}
  struct PinnedSplitClose {};
  struct SavedRegularTab {std::string id;};
  struct RegularSplitIntent {int operation=0;std::string space,selected,target;};
"""
            + declarations
            + r"""
  using Page = content::WebContents;
  struct Row {
    uint64_t ticket;
    base::WeakPtr<Page> page;
    std::string split_tab;
    PinnedSidebarAction action=PinnedSidebarAction::kSelect;
    bool Matches(const Row& other) const {return page.get()==other.page.get()&&split_tab==other.split_tab;}
  };
  struct Projection {std::string space; std::map<std::string,Row> targets;};
  struct Group {std::string id;std::vector<std::string> pane_ids;std::vector<base::WeakPtr<Page>> pages;};
  struct Selection {std::string space_id,selected_tab_id;} selection{"space","a"};
  Page a{"a",this}, b{"b",this};
  Group group{"grid",{"a","b"},{{&a},{&b}}};
  Projection pinned_sidebar_{"space",{{"a:0",{2,{&a},"a"}},{"a:1",{3,{&b},"b"}}}};
  std::unique_ptr<views::Widget> renderer_=std::make_unique<views::Widget>();
  HWND host_=1;
  std::optional<PinnedSplitRequest> pinned_split_request_;
  uint64_t pinned_split_ticket_=0;
  std::string copied,closed,dissolved,profile="profile";
  Selection Sidebar(){return selection;}
  bool CanRunPinnedSplit(const PinnedSplitClose* = nullptr){return true;}
  bool RecentTabsComposition(bool){return false;}
  std::optional<Group> GetActiveSplit(){return group;}
  std::set<std::string> remote;
  std::vector<Group> GetSplitGroups(bool* complete,bool = false,std::set<std::string>* elsewhere=nullptr){
    *complete=remote.empty() || elsewhere;
    if(elsewhere)*elsewhere=remote;
    return {group,{"remote",{"x","y"},{{},{}}}};
  }
  std::optional<Projection> ProjectPinnedSidebar(const std::vector<Group>&,bool){return pinned_sidebar_;}
  std::string SidebarPageTabID(Page* page){return page->id;}
  bool CanBeginSplitCommand(){return false;}
  bool OpenSplitCommand(){return false;}
  const std::string* ProfileID(Page*){return &profile;}
  bool IsWorkspacePageAccessible(Page* page){return page->owner==this;}
  bool CanCloseSidebarTab(Page* page){return page->owner==this;}
  bool CanSelectSavedRegularTab(const std::string& id,bool*,bool,std::optional<SavedRegularTab>* out){
    *out=SavedRegularTab{id};return true;
  }
  void CloseSavedRegularTab(const SavedRegularTab& saved){closed=saved.id;}
  void CloseWorkspaceTab(std::string id,std::string space,std::string profile_id,
                         std::nullopt_t,std::function<bool()> valid,
                         std::function<void(bool,std::u16string)>){
    assert(space==active_space_id_&&profile_id==profile);
    consent=[this,id,valid]{if(valid())closed=id;};
  }
  bool ValidateSidebarSplitClose(RegularSplitIntent& intent){return intent.target==group.id;}
  bool BeginPinnedSplitClose(const PinnedSplitRequest& request){
    assert(request.close_group.size()==2&&request.intent);
    closed=request.intent->target;return true;
  }
  std::string PinnedDuplicateTabID(HWND,const char* key,uint64_t ticket){
    auto& row=pinned_sidebar_.targets.at(key);
    return row.ticket==ticket ? row.split_tab : "";
  }
  bool RunPinnedDuplicateTab(HWND owner,const char* key,uint64_t ticket,PinnedDuplicateTabAction){
    copied=PinnedDuplicateTabID(owner,key,ticket);return !copied.empty();
  }
  RegularSplitIntent PrepareRegularSplit(int op,const std::string& target,const char*){
    return {op,"space",selection.selected_tab_id,target};
  }
  struct {bool GetWeakPtr(){return true;}} weak_factory_;
  bool SplitFocusGuard(){return true;}
  bool CommitRegularSplit(const RegularSplitIntent& intent,bool,std::u16string*){
    assert(intent.operation==AVEN_SPLIT_DISSOLVE);dissolved=intent.target;return true;
  }
  void ShowRegularWindowWarning(const char16_t*,std::u16string){assert(false);}
"""
            + methods
            + r"""
};
int main(){
  using Action=PinnedSplitAction;
  for(int change=0;change<4;++change){
    Window window;
    // The regular sidebar already has a dedicated Duplicate item.
    assert(!window.QueryPinnedSplit(1,"a:1",3,Action::kDuplicatePane,""));
    const auto token=window.PreparePinnedSplit(1,"b",0,Action::kDuplicatePane,"");
    assert(token&&window.copied.empty());
    if(change==1) ++window.pinned_sidebar_.targets.at("a:1").ticket;
    if(change==2) window.b.document=&window.b.replacement;
    if(change==3) window.selection.selected_tab_id="b";
    assert(window.CommitPinnedSplit(1,token)==(change==0));
    assert(window.copied==(change==0?"b":"")&&window.closed.empty());
    assert(!window.CommitPinnedSplit(1,token));
  }
  for(bool active:{true,false}){
    Window window;
    if(!active) window.selection.selected_tab_id="unrelated";
    const auto selected=window.selection.selected_tab_id;
    const auto token=window.PreparePinnedSplit(1,"a:1",3,Action::kCloseGroup,"");
    assert(token&&window.CommitPinnedSplit(1,token)&&window.closed=="grid");
    assert(window.selection.selected_tab_id==selected&&window.copied.empty());
  }
  for (int change=0; change<4; ++change) {
    Window window;
    window.b.pending=true;
    assert(!window.PreparePinnedSplit(1,"b",0,Action::kClosePane,""));
    window.b.pending=false;
    const auto ticket=window.PreparePinnedSplit(1,"b",0,Action::kClosePane,"");
    assert(ticket);
    if(change==0) window.b.pending=true;
    if(change==1) window.b.document=&window.b.replacement;
    if(change==2) window.group.id="new";
    if(change==3) window.group.pane_ids.pop_back();
    assert(!window.CommitPinnedSplit(1,ticket)&&window.closed.empty());
    assert(!window.CommitPinnedSplit(1,ticket));
  }
  for(int change=0;change<3;++change){
    Window window;
    const auto ticket=window.PreparePinnedSplit(1,"b",0,Action::kClosePane,"");
    assert(ticket&&window.CommitPinnedSplit(1,ticket)&&window.consent);
    if(change==0)window.b.pending=true;
    if(change==1)window.b.document=&window.b.replacement;
    if(change==2)window.b.owner=nullptr;
    window.consent();
    assert(window.closed.empty());
  }
  for(bool loaded:{true,false}){
    Window window;
    window.selection.selected_tab_id="unrelated";
    if(!loaded){
      window.group.pages[1]={};
      window.pinned_sidebar_.targets.at("a:1").page={};
      window.group.pages[0]={};
      window.pinned_sidebar_.targets.at("a:0").page={};
      const auto group=window.PreparePinnedSplit(1,"a:0",2,Action::kCloseGroup,"");
      assert(group&&window.CommitPinnedSplit(1,group)&&window.closed=="grid");
    }
    const auto group=window.ReadPinnedSplitRequest(1,"a:1",3,Action::kCloseGroup,"");
    assert(group&&group->close_group[1].saved_id==(loaded?"":"b"));
    const auto token=window.PreparePinnedSplit(1,"a:1",3,Action::kClosePane,"");
    assert(token&&window.CommitPinnedSplit(1,token));
    if(loaded)window.consent();
    assert(window.closed=="b");
    assert(window.selection.selected_tab_id=="unrelated");
  }
  Window window;
  window.remote={"x","y"};
  assert(window.QueryPinnedSplit(1,"a:0",2,Action::kCloseGroup,""));
  const auto prepared=window.PreparePinnedSplit(1,"a:0",2,Action::kClosePane,"");
  assert(prepared);
  window.remote.insert("b");
  assert(!window.CommitPinnedSplit(1,prepared));
  assert(!window.QueryPinnedSplit(1,"a:0",2,Action::kCloseGroup,""));
  assert(!window.QueryPinnedSplit(1,"a:0",2,Action::kClosePane,""));
  window.remote.clear();
  window.b.owner=nullptr;
  assert(!window.QueryPinnedSplit(1,"a:0",2,Action::kCloseGroup,""));
  window.b.owner=&window;
  const auto token=window.PreparePinnedSplit(1,"a:1",3,Action::kDissolve,"");
  assert(token&&window.CommitPinnedSplit(1,token)&&window.dissolved=="b");
  assert(window.closed.empty()&&window.copied.empty()&&window.selection.selected_tab_id=="a");
}
"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)

    def test_actual_group_consent_barrier_veto_stale_and_normal_close_helper(self):
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        actual = "\n".join(
            PEER.method(desktop, marker)
            for marker in (
                "void Desktop::RequestTabClose(",
                "base::ScopedClosureRunner Desktop::PrepareSidebarCloseChecks(",
                "bool Desktop::CanTraversePreparedSidebarClose(",
                "bool Desktop::CommitSidebarSplitClose(",
            )
        )
        actual = actual.replace("Desktop", "WindowsWindow")
        group = (ROOT / "platforms/windows/chromium/pinned_split_group_close.h").read_text()
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <span>
#include <string>
#include <utility>
#include <vector>
#define FROM_HERE 0
#define BUILDFLAG(x) 1
namespace base {
template<class T>struct WeakPtr{T*value=nullptr;WeakPtr()=default;WeakPtr(std::nullptr_t){}WeakPtr(T*p):value(p){}T*get()const{return value;}T*operator->()const{return value;}T&operator*()const{return *value;}explicit operator bool()const{return value;}};
template<class F,class...A>auto BindOnce(F f,A...a){return [f,args=std::make_tuple(std::move(a)...)]()mutable{std::apply([&](auto...items){std::invoke(f,std::move(items)...);},std::move(args));};}
class ScopedClosureRunner{std::function<void()> fn;public:ScopedClosureRunner()=default;template<class F>explicit ScopedClosureRunner(F f):fn(std::move(f)){}ScopedClosureRunner(const ScopedClosureRunner&)=delete;ScopedClosureRunner&operator=(const ScopedClosureRunner&)=delete;ScopedClosureRunner(ScopedClosureRunner&&v):fn(std::exchange(v.fn,{})){}ScopedClosureRunner&operator=(ScopedClosureRunner&&v){RunAndReset();fn=std::exchange(v.fn,{});return *this;}~ScopedClosureRunner(){RunAndReset();}void RunAndReset(){if(auto call=std::exchange(fn,{}))call();}explicit operator bool()const{return bool(fn);}};
struct SingleThreadTaskRunner{std::vector<std::function<void()>>tasks;static auto GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}template<class F>void PostTask(int,F f){tasks.emplace_back(std::move(f));}void Drain(){while(!tasks.empty()){auto next=std::move(tasks.front());tasks.erase(tasks.begin());next();}}};
}
struct Frame;
namespace content{struct WeakDocumentPtr{Frame*value=nullptr;Frame*AsRenderFrameHostIfValid()const{return value;}};struct WebContents;}
struct Frame{content::WeakDocumentPtr GetWeakDocumentPtr(){return {this};}};
struct TabState{
 struct SplitRetirement {size_t remaining=0;bool refocus=false;};
 std::shared_ptr<SplitRetirement>split_retirement;
 bool close_committed=false;std::optional<content::WeakDocumentPtr>selected_close_document;static TabState*Get(content::WebContents*);
};
namespace content{
struct WebContents{
 struct ScopedIgnoreInputEvents{int*value;explicit ScopedIgnoreInputEvents(int*p):value(p){++*value;}ScopedIgnoreInputEvents(ScopedIgnoreInputEvents&&v):value(std::exchange(v.value,nullptr)){}~ScopedIgnoreInputEvents(){if(value)--*value;}};
 Frame frame,replacement;Frame*document=&frame;void*owner=nullptr;bool before=true,pending=false,loaded=true;unsigned dispatch=0,closed=0;int input=0;std::string draft="retained";TabState state;
 ScopedIgnoreInputEvents IgnoreInputEvents(std::nullopt_t){return ScopedIgnoreInputEvents(&input);}base::WeakPtr<WebContents>GetWeakPtr(){return this;}Frame*GetPrimaryMainFrame(){return document;}void*GetDelegate(){return owner;}bool NeedToFireBeforeUnload()const{return before;}bool NeedToFireBeforeUnloadOrUnloadEvents()const{return before;}void DispatchBeforeUnload(bool){++dispatch;}void ClosePage(){++closed;}
 struct Controller{bool pending=false;bool GetPendingEntry()const{return pending;}}controller;Controller&GetController(){controller.pending=pending;return controller;}
};}
TabState*TabState::Get(content::WebContents*page){return &page->state;}
struct DevToolsWindow{static bool NeedsToInterceptBeforeUnload(content::WebContents*){return false;}static bool InterceptPageBeforeUnload(content::WebContents*){return false;}static void OnPageCloseCanceled(content::WebContents*){}};
struct Widget{};enum class PinnedSplitAction{kCloseGroup};
struct WindowsWindow{
 struct PinnedSplitClose;
 struct PinnedSplitCloseTarget{base::WeakPtr<content::WebContents>page;content::WeakDocumentPtr document;std::string profile,url,saved_id={};};
 static constexpr int AVEN_SPLIT_CLOSE_GROUP=15;
 struct RegularSplitIntent{std::string space="space",target="group";unsigned workspace_revision=1,rows_revision=1;int operation=AVEN_SPLIT_CLOSE_GROUP;};
 std::string active_space_id_="space";std::unique_ptr<int>regular_window_;unsigned revision=1;
 WindowsWindow*swift_workspace_=this;
 content::WebContents*active_=nullptr;
 bool ApplySplit(RegularSplitIntent&intent,bool commit,int*){assert(commit);if(refuse||revision!=intent.workspace_revision)return false;++commits;data="saved";return true;}
 void NotifyOtherWindowOfWorkspaceChange(){}
 void Update(){}
 struct PinnedSplitRequest{std::string ui_id="pane",space="space",selected="other";uint64_t row_ticket=17;std::shared_ptr<Widget>widget;std::vector<PinnedSplitCloseTarget>close_group;std::optional<RegularSplitIntent>intent;};
 std::shared_ptr<Widget>renderer_=std::make_shared<Widget>();std::vector<content::WebContents*>members;std::string space="space",selected="other";uint64_t row=17;int host_=1;bool pending=false,closing_=false,profile_replacement_=false,child=false;content::WebContents*refuse=nullptr;base::WeakPtr<content::WebContents>retiring_profile_page_;unsigned warnings=0,commits=0,child_consents=0;std::u16string warning;std::string data="original";
 struct Weak{WindowsWindow*value;auto GetWeakPtr(){return base::WeakPtr<WindowsWindow>(value);}}weak_{this},weak_factory_{this};
 enum class TabClosePhase{kChecking,kUnloading,kPreparingGroup};std::map<content::WebContents*,TabClosePhase>tab_closes_;bool space_switch_canceled_=false;
 bool WindowClosePending()const{return pending;}bool HasPendingSpaceProfileChange()const{return false;}bool CanCloseSidebarTab(content::WebContents*p)const{return p&&p->owner==this;}bool IsRegularChild()const{return child;}
 bool CommitTabClose(content::WebContents*p){if(p==refuse)return false;++commits;data="saved";p->state.close_committed=true;return true;}
 void BeginChildTabClose(content::WebContents*p,bool consent){assert(consent);++child_consents;if(CommitTabClose(p)){tab_closes_.emplace(p,TabClosePhase::kUnloading);p->ClosePage();}}
 void ShowRegularWindowWarning(const char16_t*,std::u16string message){++warnings;warning=std::move(message);}
 bool PageFocusStateAvailable()const{return !pending&&!closing_;}bool CanTraversePageFocus()const{return PageFocusStateAvailable()&&tab_closes_.empty();}
 base::ScopedClosureRunner PrepareSidebarCloseChecks(std::vector<base::WeakPtr<content::WebContents>>);
 bool CanTraversePreparedSidebarClose(std::span<const base::WeakPtr<content::WebContents>>)const;
 std::optional<PinnedSplitRequest>ReadPinnedSplitRequest(int,const char*,uint64_t ticket,PinnedSplitAction,const char*,const PinnedSplitClose*own=nullptr){
  if(ticket!=row || (own?!CanTraversePinnedSplitClose(own):!CanTraversePageFocus()))return std::nullopt;PinnedSplitRequest result;result.space=space;result.selected=selected;result.widget=renderer_;
  result.intent.emplace().workspace_revision=revision;
  for(auto*page:members){if(!page->loaded){result.close_group.push_back({{},{},"","","sleeping"});continue;}if(page->owner!=this)return std::nullopt;result.close_group.push_back({page,{page->document},"profile","https://owned.test/"});}return result;
 }
 struct Preview {
  struct {base::WeakPtr<content::WebContents> page;} source_;
  void CloseSource(bool,const content::WeakDocumentPtr*){assert(false);}
 };
 std::vector<Preview*> QuickViews(){return {};}
 void CloseApprovedPage(base::WeakPtr<content::WebContents> page){
  assert(page&&page->state.close_committed&&tab_closes_.at(page.get())==TabClosePhase::kUnloading);
  page->ClosePage();
 }
 void RequestTabClose(content::WebContents*,bool,const content::WeakDocumentPtr*);
 bool CommitSidebarSplitClose(RegularSplitIntent,std::span<const base::WeakPtr<content::WebContents>>);

"""
            + group
            + "\n};\n"
            + actual
            + r"""
int main(){
 auto drain=[](){base::SingleThreadTaskRunner::GetCurrentDefault()->Drain();};
 auto bind=[](WindowsWindow&window,std::vector<content::WebContents*>&pages){window.members=pages;for(auto*page:pages)page->owner=&window;return *window.ReadPinnedSplitRequest(1,"pane",17,PinnedSplitAction::kCloseGroup,"");};
 auto answer=[](WindowsWindow&window,content::WebContents&page,bool approved){bool fire=true;assert(window.PinnedSplitBeforeUnload(&page,approved,&fire)&&!fire);};
 {
 WindowsWindow window;content::WebContents a,b;a.loaded=false;b.loaded=false;
 std::vector<content::WebContents*>pages{&a,&b};
 assert(window.BeginPinnedSplitClose(bind(window,pages)));
 assert(window.commits==1&&!a.dispatch&&!b.dispatch&&!a.closed&&!b.closed);
 assert(!window.pinned_split_close_&&window.tab_closes_.empty());
 }
 {
 WindowsWindow window;content::WebContents a,b,c;std::vector<content::WebContents*>pages{&a,&b,&c};auto source=bind(window,pages);assert(window.BeginPinnedSplitClose(source));assert(a.dispatch==1&&window.commits==0&&a.input==1&&b.input==1);answer(window,a,true);drain();assert(b.dispatch==1&&window.commits==0&&a.closed==0);answer(window,b,true);drain();answer(window,c,true);assert(window.commits==0);drain();assert(window.commits==1&&a.closed==1&&b.closed==1&&c.closed==1&&a.dispatch==1&&b.dispatch==1&&c.dispatch==1&&a.input==0&&b.input==0&&c.input==0);
 }
 {
 WindowsWindow window;content::WebContents a,b;std::vector<content::WebContents*>pages{&a,&b};assert(window.BeginPinnedSplitClose(bind(window,pages)));answer(window,a,true);drain();answer(window,b,false);drain();assert(window.commits==0&&window.data=="original"&&a.document==&a.frame&&b.document==&b.frame&&a.draft=="retained"&&b.draft=="retained"&&a.closed==0&&b.closed==0&&a.input==0&&b.input==0);
 }
 for(int change=0;change<5;++change){
 WindowsWindow window;content::WebContents a,b;std::vector<content::WebContents*>pages{&a,&b};assert(window.BeginPinnedSplitClose(bind(window,pages)));answer(window,a,true);
 if(change==0)++window.row;if(change==1)a.document=&a.replacement;if(change==2)window.members.pop_back();if(change==3)window.selected="newer";if(change==4)++window.revision;
 drain();assert(window.commits==0&&window.data=="original"&&a.draft=="retained"&&b.draft=="retained"&&a.closed==0&&b.closed==0&&!window.pinned_split_close_&&a.input==0&&b.input==0);
 }
 {
 WindowsWindow window;content::WebContents a,b,c;std::vector<content::WebContents*>pages{&a,&b,&c};a.before=b.before=c.before=false;window.refuse=&b;assert(window.BeginPinnedSplitClose(bind(window,pages)));assert(window.commits==0&&a.closed==0&&b.closed==0&&c.closed==0&&window.warnings==1&&a.input==0&&b.input==0&&c.input==0);
 }
 {
 WindowsWindow window;window.child=true;content::WebContents a,b;a.before=b.before=false;std::vector<content::WebContents*>pages{&a,&b};assert(window.BeginPinnedSplitClose(bind(window,pages)));assert(window.child_consents==0&&window.commits==1&&a.closed==1&&b.closed==1);
 }
 {
 WindowsWindow window;content::WebContents a,b;std::vector<content::WebContents*>pages{&a,&b};auto source=bind(window,pages);a.loaded=false;assert(!window.BeginPinnedSplitClose(source));a.loaded=true;b.owner=nullptr;assert(!window.BeginPinnedSplitClose(source));assert(window.commits==0&&a.input==0&&b.input==0);
 b.owner=&window;b.document=&b.replacement;
 assert(!window.BeginPinnedSplitClose(source)&&b.dispatch==0&&b.closed==0);
 }
 {
 WindowsWindow window;content::WebContents a,b,c,d;b.loaded=false;
 std::vector<content::WebContents*>pages{&a,&b,&c,&d};
 for(bool approved:{false,true}){
  assert(window.BeginPinnedSplitClose(bind(window,pages)));
  assert(window.IsPendingSplitClosePrompt(&a));
  assert(!window.IsPendingSplitClosePrompt(&b)&&!window.IsPendingSplitClosePrompt(&c));
  answer(window,a,true);
  assert(!window.IsPendingSplitClosePrompt(&a));
  drain();
  assert(window.IsPendingSplitClosePrompt(&c)&&!window.IsPendingSplitClosePrompt(&d));
  answer(window,c,true);drain();
  assert(b.dispatch==0&&d.input==1&&window.commits==0);
  assert(window.IsPendingSplitClosePrompt(&d));
  d.document=&d.replacement;assert(!window.IsPendingSplitClosePrompt(&d));d.document=&d.frame;
  d.owner=nullptr;assert(!window.IsPendingSplitClosePrompt(&d));d.owner=&window;
  d.pending=true;assert(!window.IsPendingSplitClosePrompt(&d));d.pending=false;
  assert(window.IsPendingSplitClosePrompt(&d));
  answer(window,d,approved);drain();
  assert(!window.IsPendingSplitClosePrompt(&d));
  assert(window.selected=="other"&&window.commits==unsigned(approved));
  assert(a.closed==unsigned(approved)&&!b.closed&&c.closed==a.closed&&d.closed==a.closed);
  assert(!window.pinned_split_close_&&!a.input&&!b.input&&!c.input&&!d.input);
 }
 assert(a.dispatch==2&&c.dispatch==2&&d.dispatch==2);
 assert(a.state.split_retirement==d.state.split_retirement&&!b.state.split_retirement);
 assert(a.state.split_retirement->remaining==3&&!a.state.split_retirement->refocus);
 }
 {
 WindowsWindow window;content::WebContents a,b;window.active_=&b;window.selected="b";
 std::vector<content::WebContents*>pages{&a,&b};
 assert(window.BeginPinnedSplitClose(bind(window,pages)));
 answer(window,a,true);drain();answer(window,b,true);drain();
 assert(a.state.split_retirement==b.state.split_retirement);
 assert(a.state.split_retirement->remaining==2&&a.state.split_retirement->refocus);
 assert(window.commits==1&&a.closed==1&&b.closed==1);
 }
 {
 WindowsWindow window;content::WebContents a,b;std::vector<content::WebContents*>pages{&a,&b};auto source=bind(window,pages);assert(window.BeginPinnedSplitClose(source));
 assert(!window.CanTraversePageFocus()&&window.tab_closes_.size()==2&&!window.BeginPinnedSplitClose(source));
 window.RequestTabClose(&a,false,nullptr);assert(a.dispatch==1&&a.closed==0&&window.commits==0);
 auto old=window.pinned_split_close_;window.CancelPinnedSplitClose();old.reset();assert(window.pinned_split_close_&&window.tab_closes_.size()==2&&a.input==0&&b.input==0);
 window.RequestTabClose(&a,false,nullptr);assert(a.dispatch==1&&window.commits==0);answer(window,a,true);drain();
 assert(!window.pinned_split_close_&&window.tab_closes_.empty()&&window.CanTraversePageFocus()&&window.data=="original");
 a.before=false;window.RequestTabClose(&a,false,nullptr);assert(a.closed==1&&window.commits==1&&a.dispatch==1);
 }
}

"""
        )
        PEER.BASE.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
