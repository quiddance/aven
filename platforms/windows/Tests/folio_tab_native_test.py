"""Windows native Folio host bodies with disposable renderer and sidebar peers."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("folio_tab_peers", Path(__file__).with_name("glance_links_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class FolioTabTests(unittest.TestCase):
    def compile_run(self, source):
        PEER.GlanceLinksTests.compile_run(self, source)

    def test_selected_native_or_web_tile_loads_only_live_accessible_siblings(self):
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        focus = PEER.method(desktop, "void Desktop::FocusActive(").replace("Desktop::", "")
        self.compile_run(
            r"""
#include <algorithm>
#include <cassert>
#include <memory>
#include <optional>
#include <string>
#include <vector>
#define BUILDFLAG(x) 1
namespace base {template<class T>using WeakPtr=std::shared_ptr<T>;}
namespace content{
enum class Visibility{HIDDEN,VISIBLE};
struct WebContents : std::enable_shared_from_this<WebContents>{
  bool accessible=true;
  int loads=0,focuses=0;
  auto GetWeakPtr(){return shared_from_this();}
  auto GetVisibility(){return Visibility::VISIBLE;}
  void Focus(){++focuses;}
};
}
using Page=content::WebContents;
struct SplitGroup {std::vector<Page*>pages;std::vector<std::string>pane_ids;};
struct Desktop{
  struct{bool GetWeakPtr(){return true;}}weak_;
  Page* active_=nullptr;
  bool closing_=false,native=true,changed=false;
  int empty=0;
  struct Find{Page*web_contents(){return nullptr;}}*find_=nullptr;
  struct Preview{Page*page(){return nullptr;}}*quick_view_=nullptr;
  std::optional<SplitGroup>group;
  void ReconcileRegularPageHosts(){}void DismissFind(bool){}void Update(){}
  bool CanFocusQuickView(Page*){return false;}void FocusQuickView(Page&){assert(false);}
  bool CanFocusAfterSpaceSwitch(){return true;}
  void FocusEmptyPage(){++empty;}
  bool InActiveSpace(Page*){return true;}bool IsWorkspacePageAccessible(Page*p){return p&&p->accessible;}
  std::string SelectedFolioTab(){return native?"drawing":"";}
  void LayoutSelectedPage(Page*){assert(false);}
  void LoadVisiblePage(Page*p){assert(p&&p->accessible);++p->loads;if(changed)group.reset();}
  auto DisplaySplit(){return group;}
"""
            + focus
            + r"""
};
int main(){
 auto one=std::make_shared<Page>(),two=std::make_shared<Page>();
 Desktop d;
 d.FocusActive(true);assert(d.empty==0);
 d.group=SplitGroup{{nullptr,one.get(),two.get()},{"drawing","one","two"}};
 d.FocusActive(true);assert(one->loads==1&&two->loads==1&&!one->focuses&&!two->focuses&&!d.empty);
 d.native=false;d.active_=one.get();two->accessible=false;
 d.FocusActive(true);assert(one->loads==2&&one->focuses==1&&two->loads==1);
 two->accessible=true;d.FocusActive(false);assert(one->loads==3&&two->loads==2);
 d.native=true;d.active_=nullptr;d.changed=true;
 d.FocusActive(false);assert(one->loads==4&&two->loads==2);
 d.native=false;d.FocusActive(true);assert(d.empty==1);
}
"""
        )

    def test_native_sidebar_requires_local_identity_and_works_in_splits(self):
        host = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        projection = PEER.method(host, "std::optional<PinnedProjection> ProjectPinnedSidebar(")
        self.compile_run(
            r"""
#include <algorithm>
#include <cassert>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>
namespace base{
template<class T>using WeakPtr=std::shared_ptr<T>;
std::wstring UTF16ToWide(const std::u16string&s){return {s.begin(),s.end()};}
std::u16string UTF8ToUTF16(const std::string&s){return {s.begin(),s.end()};}
}
namespace content{
struct WebContents : std::enable_shared_from_this<WebContents>{
  auto GetWeakPtr(){return shared_from_this();}
  std::u16string GetTitle(){return u"Web";}
  struct Url{std::string host(){return "example.test";}};Url GetVisibleURL(){return {};}
};
}
using Page=content::WebContents;
using Ref=std::shared_ptr<Page>;
using SavedRegularTab=int;using SidebarSavedPinReturn=int;using SidebarPinReturn=int;
enum class SidebarPinAction{kCloseUnloaded};
enum class SidebarRowKind{kSplit,kPin,kFolderTab,kEssential,kRegular,kSpace,kDivider,kNewTab,kFolder};
enum class PinnedSidebarAction{kSelect,kTogglePins,kToggleFolder};
struct SidebarEntry{
 enum class Kind{kTab,kPin,kFolderTab,kDivider,kNewTab,kFolder};
 Kind kind;std::string id;std::u16string title={},icon={};Ref page={};
 bool in_other_window=false,collapsed=false,shared=false,pin_away=false;
 std::string folder_id={},profile_id={};
 std::optional<SidebarPinAction>pin_action={};Ref pin_page={};std::optional<int>pin_return={};
 bool IsTab()const{return kind==Kind::kTab;}bool IsPin()const{return false;}
};
struct SpaceDisplay{std::string id="space";bool selected=true;std::u16string title={},symbol={};};
struct SplitGroup{std::string anchor_id;std::vector<std::string>pane_ids;std::vector<Page*>pages;Page*selected=nullptr;};
struct WindowsWindow{
 struct Local{std::string document;std::u16string title;bool selected;};
 using LocalFolios=std::map<std::string,Local>;
 LocalFolios LocalFolioTabs()const{return {{"folio",{"document",u"Drawing",true}}};}
 bool folio_tabs_bound_=true,pinned_reorder_bound_=false,update_pinned_return_=false,can_invoke_pinned_return_=false;
 bool SupportsMultipleRegularWindows()const{return true;}
 Page* active()const{return nullptr;}
 bool CanSelectSavedRegularTab(std::string,bool*,bool,std::optional<int>* =nullptr)const{return false;}
 std::optional<int>SavedSidebarPinRemoval(std::string)const{return {};}
 std::optional<int>CaptureSavedSidebarPinReturn(std::string,std::string,SidebarEntry::Kind){return {};}
 std::vector<SplitGroup> groups;
 auto GetSplitGroups(bool*complete,bool,std::set<std::string>*,bool native)const{*complete=native;return groups;}
 struct Side{std::string space_id="space",selected_tab_id="folio";bool pins_collapsed=false;
  std::vector<SidebarEntry>entries={{SidebarEntry::Kind::kNewTab,""},{SidebarEntry::Kind::kTab,"folio",u"Drawing",u"doc.text"}},essentials;
 }side;
 auto Sidebar()const{return side;}std::vector<SpaceDisplay>Spaces()const{return {SpaceDisplay{}};}
 struct PinnedTarget{
  PinnedSidebarAction action;SidebarRowKind kind;std::string placement;Ref page;std::vector<Ref>group;
  bool collapsed=false,local=false,pin_away=false,shared_essential=false;std::string folio={},split_tab={};
  std::optional<int>saved_tab={},pin_return={},saved_pin_return={},saved_pin_removal={};
  std::optional<SidebarPinAction>pin_action={};Ref pin_page={};
 };
 bool CanPresentPinnedDrag(const PinnedTarget&)const{return false;}
"""
            + PEER.method(host, "struct PinnedRow {")
            + r""";
 struct PinnedProjection{std::string space;std::vector<PinnedRow>rows;std::map<std::string,PinnedTarget>targets;};
"""
            + projection
            + r"""
};
int main(){
 WindowsWindow window;
 auto rows=window.ProjectPinnedSidebar({},true);
 assert(rows&&rows->rows.back().selected&&rows->rows.back().title==L"Drawing");
 const auto&target=rows->targets.at("folio");
 assert(target.local&&target.folio=="document"&&!target.saved_tab&&!target.page);
 window.folio_tabs_bound_=false;assert(!window.ProjectPinnedSidebar({},true));
 window.folio_tabs_bound_=true;
 auto web=std::make_shared<Page>();
 window.groups={{"folio",{"web","folio"},{web.get(),nullptr}}};
 rows=window.ProjectPinnedSidebar({},false);
 assert(rows&&rows->rows.back().selected&&rows->rows.back().panes.size()==2);
 assert(!rows->rows.back().panes[0].selected&&rows->rows.back().panes[1].selected);
 assert(rows->targets.at("folio:1").folio=="document"&&rows->targets.at("folio:1").split_tab=="folio");
 assert(rows->targets.at("folio:0").page==web&&rows->targets.at("folio:0").folio.empty());
}
"""
        )

    def test_drag_identity_includes_the_committed_route_and_destination(self):
        host = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        origin = PEER.method(host, "class FolioDragOrigin final")
        self.compile_run(
            r"""
#include <cassert>
#include <optional>
#include <string>
#include <vector>
using GURL=std::string;
namespace base {using UnguessableToken=int;}
namespace content {
struct RenderFrameHost;
struct WeakDocumentPtr {
 RenderFrameHost* frame=nullptr;
 RenderFrameHost* AsRenderFrameHostIfValid() const {return frame;}
};
struct RenderFrameHost {WeakDocumentPtr GetWeakDocumentPtr(){return {this};}};
struct WebContents {
 GURL url;
 RenderFrameHost* frame;
 const GURL& GetLastCommittedURL(){return url;}
 RenderFrameHost* GetPrimaryMainFrame(){return frame;}
};
struct DropData {
 struct Info {GURL url;};
 std::optional<int> drag_id;
 std::vector<Info> url_infos;
};
struct WebContentsObserver {
 WebContents* page=nullptr;
 virtual void DidStartDrag(RenderFrameHost*,const DropData&)=0;
 WebContents* web_contents() const {return page;}
 void Observe(WebContents* p){page=p;}
};
}
"""
            + origin
            + r""";
int main(){
 content::RenderFrameHost first,second;
 content::WebContents page{"https://source.example/one",&first};
 FolioDragOrigin origin;
 origin.Track(&page);
 GURL target="https://saved.example/";
 origin.DidStartDrag(&first,{42,{{target}}});
 assert(!origin.Matches(42,target)&&!origin.Matches(42,page.url));
 // Navigating to the link mid-drag must not make the old drag eligible.
 page.url=target;
 assert(!origin.Matches(42,target));
 origin.DidStartDrag(&first,{43,{{target}}});
 assert(origin.Matches(43,target)&&!origin.Matches(42,target));
 page.url=target+"#section";
 assert(!origin.Matches(43,target));
 origin.DidStartDrag(&first,{44,{{target}}});
 assert(!origin.Matches(44,target));
 origin.Arm(45,page.url,&first);
 assert(origin.Matches(45,page.url));
 page.frame=&second;
 assert(!origin.Matches(45,page.url));
 origin.Track(nullptr);
 assert(!origin.Matches(45,page.url));
}
"""
        )

    def test_card_capture_requires_access_to_the_drawn_source_in_this_split(self):
        host = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        source = PEER.method(host, "bool VisibleFolioSource(") + PEER.method(host, "bool CanCaptureFolioSource(")
        self.compile_run(
            r"""
#include <cassert>
#include <cstddef>
#include <optional>
#include <string>
#include <vector>
namespace content {
enum class Visibility { VISIBLE, HIDDEN };
struct WebContents {
 bool pending=false, private_page=false, credentials=false, shown=true, allowed=true;
 WebContents* GetBrowserContext(){return this;}
 bool IsOffTheRecord(){return private_page;}
 const WebContents& GetLastCommittedURL(){return *this;}
 bool SchemeIsHTTPOrHTTPS() const {return true;}
 bool has_username() const {return credentials;}
 bool has_password() const {return false;}
 std::string spec() const {return "https://source.example/";}
 WebContents& GetController(){return *this;}
 bool GetPendingEntry(){return pending;}
 Visibility GetVisibility(){return shown?Visibility::VISIBLE:Visibility::HIDDEN;}
};
}
namespace screenshot {
 bool Allowed(content::WebContents& p){return p.allowed;}
 struct FullPage {static bool InFlight(content::WebContents&){return false;}};
}
struct View {
 content::WebContents* page;
 bool drawn=true;
 bool IsDrawn(){return drawn;}
 content::WebContents* web_contents(){return page;}
};
struct Host {
 int split_layout_=2;
 struct Group {int layout=2;std::vector<std::string> pane_ids{"doc","web"};} group;
 std::optional<Group> DisplaySplit(){return group;}
 struct Tile {View* frame;View* web;};
 std::vector<Tile> panes_;
 struct Reader{bool showing=false;} reader;
 Reader* reader_=&reader;
 bool native_space_locked_=false;
 bool owner=true,space=true,accessible=true;
 bool CanUseFolioLinks(){return owner;}
 bool InActiveSpace(content::WebContents*){return space;}
 bool IsWorkspacePageAccessible(content::WebContents*){return accessible;}
 std::string SidebarPageTabID(content::WebContents*){return "web";}
"""
            + source
            + r"""
};
int main(){
 Host host;
 content::WebContents page,other;
 View empty{nullptr},web{&page};
 host.panes_={{&empty,&empty},{&web,&web}};
 auto visible=[&]{return host.CanCaptureFolioSource(&page);};
 page.allowed=false;assert(host.VisibleFolioSource(&page)&&!visible());page.allowed=true;
 assert(visible()&&!host.VisibleFolioSource(nullptr)&&!host.VisibleFolioSource(&other));
 for(auto* gate : {&host.owner,&host.space,&host.accessible,&web.drawn,&page.shown,&page.allowed}){
  *gate=false;assert(!visible());*gate=true;
 }
 for(auto* denied : {&page.credentials,&page.pending,&page.private_page,&host.reader.showing,&host.native_space_locked_}){
  *denied=true;assert(!visible());*denied=false;
 }
 host.group.pane_ids[1]="stale";assert(!visible());
 host.group.pane_ids[1]="web";assert(visible());
 host.split_layout_=0;assert(!visible());
}
"""
        )

    def test_native_layout_clips_to_viewport_and_retires_hidden_editors(self):
        host = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        publish = PEER.method(host, "void PublishFolioTabs(")
        self.compile_run(
            r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>
using HWND=int;
struct RECT{int left,top,right,bottom;};
bool IsRectEmpty(const RECT*r){return r->left>=r->right||r->top>=r->bottom;}
bool IsIconic(HWND){return false;}bool IsWindowVisible(HWND){return true;}
bool IsWindowEnabled(HWND){return true;}int GetDpiForWindow(HWND){return 144;}HWND GetParent(HWND){return 1;}
namespace base{int ClampRound(double v){return std::lround(v);}}
namespace gfx{
struct Rect{
 int l,t,r,b;
 int x(){return l;}int y(){return t;}int right(){return r;}int bottom(){return b;}
};}
struct Widget{bool IsClosed(){return false;}};
namespace views{HWND HWNDForWidget(Widget*){return 2;}}
struct FolioTabDisplay{const char*tab;const char*document;RECT bounds;bool selected,split;};
struct Owner{
 bool folio_tabs_bound_=true,publishing_folios_=false,folio_tabs_visible_=false,folio_cleanup_pending_=false;
 bool pinned_library_=false,pinned_quick_view_surface_=false,pinned_close_queued_=false,parked_=false;
 bool allowed=true,foreground=true;
 HWND host_=1;
 struct {bool active(){return false;}}website_fullscreen_;
 struct {bool window=false;} private_key_;
 struct {bool open=false;} native_spaces_;
 struct {bool GetWeakPtr(){return true;}} weak_factory_;
 struct Board{gfx::Rect GetLocalBounds(){return {0,0,800,601};}}board,*board_=&board;
 std::shared_ptr<Widget>renderer_=std::make_shared<Widget>();
 struct Area{bool visible=true;int x=100,y=50,width=1200,height=900;}area;
 Area*ReadSettingsDockLayout(HWND){return &area;}
 bool LayoutFitsOwner(Area){return true;}bool OwnsPinnedLibraryForeground(){return foreground;}
 bool LocalFolioOwner(void**,void**){return allowed;}
 int PinnedLibraryContext(){return 1;}
 bool active(){return false;}
 struct Local{std::string document;bool selected;};
 using LocalFolios=std::map<std::string,Local>;
 void TrackFolioOrigins(bool){}
 LocalFolios LocalFolioTabs(){return {{"tab",{"doc",true}},{"background",{"other",false}}};}
 struct SplitGroup{int layout;std::vector<std::string>pane_ids;};
 std::optional<int>split_layout_;std::optional<SplitGroup>DisplaySplit(){return SplitGroup{1,{"web","tab"}};}
 struct Frame{gfx::Rect bounds(){return {405,0,800,601};}}frame;
 struct Web{bool mounted=false;bool web_contents(){return mounted;}}web;
 struct Pane{Frame*frame;Web*web;};
 std::array<Pane,2>panes_{{{nullptr,nullptr},{&frame,&web}}};
 struct Api{
   int shows=0,hides=0;bool refuse=false;
   bool update(HWND,int,const FolioTabDisplay*rows,size_t count){
     if(!count){++hides;return true;}
     assert(count==1&&std::string(rows->tab)=="tab"&&std::string(rows->document)=="doc"&&rows->selected);
     const auto& r=rows->bounds;
     assert(r.top==50&&r.left==(rows->split?708:100)&&r.right==1300&&r.bottom==950);
     ++shows;return !refuse;
   }
 }api,*folio_tabs_api_=&api;
"""
            + publish
            + r"""
};
int main(){
 Owner d;
 d.PublishFolioTabs(true);assert(d.api.shows==1);
 d.split_layout_=1;d.PublishFolioTabs(true);assert(d.api.shows==2);
 d.web.mounted=true;d.PublishFolioTabs(true);assert(d.api.shows==2&&d.api.hides==1);
 d.web.mounted=false;d.pinned_library_=true;d.folio_cleanup_pending_=true;
 d.PublishFolioTabs(true);assert(d.api.hides==2&&!d.folio_cleanup_pending_);
 d.pinned_library_=false;d.private_key_.window=true;d.PublishFolioTabs(true);
 d.private_key_.window=false;d.allowed=false;d.PublishFolioTabs(true);
 d.allowed=true;d.foreground=false;d.PublishFolioTabs(true);
 d.foreground=true;d.split_layout_=2;d.PublishFolioTabs(true);
 assert(d.api.shows==2&&!d.folio_tabs_visible_);
 d.split_layout_=1;d.api.refuse=true;d.PublishFolioTabs(true);
 assert(d.api.shows==3&&d.api.hides==3&&!d.folio_tabs_visible_);
}
"""
        )
