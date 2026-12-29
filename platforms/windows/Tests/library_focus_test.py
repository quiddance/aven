"""Run the Library's production decisions with disposable host peers, without WinUI or Chromium."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method

WINDOWS = Path(__file__).resolve().parents[1]
NATIVE = (WINDOWS / "chromium/window.cc").read_text()
MEDIA = (WINDOWS / "chromium/media_panel_native.h").read_text()
PRIVATE = (WINDOWS / "chromium/pinned_private_page.h").read_text()
INDEX = (WINDOWS.parent / "desktop/chromium/download_index.h").read_text()
LIBRARY = (WINDOWS / "WinUI/LibraryView.h").read_text()
WINUI = (WINDOWS / "WinUI/window.cpp").read_text()
SPACES = (WINDOWS / "chromium/spaces_manager_native.h").read_text()


def library_filters():
    saved = method(INDEX, "struct LibraryFilter {")
    selection = method(INDEX, "struct LibrarySelection : LibraryFilter {")
    return f"struct DesktopDownloadIndex {{ {saved}; {selection}; }};"


class LibraryFocusTests(unittest.TestCase):
    def test_library_returns_to_inspected_renderer_and_rejects_stale_or_extra_children(self):
        structs = ("struct PinnedRendererFocusTarget {", "struct PinnedLibrarySource {")
        methods = (
            "static bool IsRendererFocusChild(",
            "static HWND PinnedRendererEndpoint(",
            "bool MatchesPinnedRendererFocusTarget(",
            "std::optional<PinnedRendererFocusTarget> CapturePinnedRendererFocusTarget(",
            "HWND PinnedDockEndpoint(",
            "HWND UniquePinnedRendererFocusChild(",
            "std::optional<PinnedLibrarySource> CapturePinnedLibrarySource(",
        )
        actual = "\n".join([method(NATIVE, s) + ";" for s in structs] + [method(NATIVE, s) for s in methods])
        source = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <memory>
#include <optional>
#include <string>
#include <vector>
using HWND = void*;
int windows[10];
HWND owner=&windows[1], viewport=&windows[2], page_hwnd=&windows[3],
     dock_hwnd=&windows[4], unknown=&windows[5], focus=page_hwnd;
std::vector<HWND> children;
const int GW_CHILD=1, GW_HWNDNEXT=2;
HWND GetWindow(HWND h,int direction){
  if(direction==GW_CHILD){assert(h==viewport);return children.empty()?nullptr:children.front();}
  auto it=std::find(children.begin(),children.end(),h);
  assert(direction==GW_HWNDNEXT && it!=children.end());
  return ++it==children.end()?nullptr:*it;
}
HWND GetFocus(){return focus;}
bool GetCapture(){return false;}
HWND GetParent(HWND h){return h==viewport?owner:viewport;}
bool IsNativeOwner(HWND h,const wchar_t*){return h!=nullptr;}
bool IsWindowVisible(HWND){return true;}
bool IsWindowEnabled(HWND){return true;}
namespace base {
template<class T>struct WeakPtr {
  T* ptr;
  WeakPtr(T* p=nullptr):ptr(p){}
  T* get()const{return ptr;}
  T* operator->()const{return ptr;}
  explicit operator bool()const{return ptr!=nullptr;}
};
}
namespace content {
struct RenderWidgetHostViewBase{
  HWND endpoint=nullptr,native=viewport;
  int routing=37;
  HWND AccessibilityGetAcceleratedWidget(){return endpoint;}
  HWND GetNativeView(){return native;}
  bool IsShowing(){return true;}
  auto* GetRenderWidgetHost(){return this;}
  auto* GetProcess(){return this;}
  auto& GetID(){return *this;}
  int GetUnsafeValue(){return 42;}
  int GetRoutingID(){return routing;}
};
struct WebContents;
struct WeakDocumentPtr{
  WebContents* frame=nullptr;
  auto* AsRenderFrameHostIfValid()const{return frame;}
};
struct WebContents{
  RenderWidgetHostViewBase view;
  const void* delegate;
  int profile=1;
  WebContents(HWND h,const void* d):view{h},delegate(d){}
  auto* GetPrimaryMainFrame(){return this;}
  auto* GetView(){return &view;}
  auto* GetRenderWidgetHostView(){return &view;}
  WeakDocumentPtr GetWeakDocumentPtr(){return {this};}
  base::WeakPtr<WebContents> GetWeakPtr(){return this;}
  auto GetDelegate(){return delegate;}
  int GetBrowserContext(){return profile;}
  bool IsCrashed(){return false;}
  bool IsBeingDestroyed(){return false;}
};
}
using Page=content::WebContents;
namespace views {
struct Widget{
  base::WeakPtr<Widget>GetWeakPtr(){return this;}
  bool IsClosed(){return false;}
};
HWND HWNDForNativeView(HWND hwnd){return hwnd;}
HWND HWNDForWidget(Widget*){return viewport;}
struct WebView{
  Page* page=nullptr;
  bool shown=true;
  Page* web_contents(){return page;}
  bool IsDrawn(){return shown&&page;}
};
}
struct DevToolsWindow{
  Page *inspected=nullptr,*frontend=nullptr,*mounted=nullptr;
  bool docked=true;
  bool IsDocked(){return docked;}
  Page* GetDevToolsWebContents(){return frontend;}
  static DevToolsWindow* GetInstanceForInspectedWebContents(Page* page);
  static Page* GetInTabWebContents(Page*,void*){return inspector().mounted;}
  static DevToolsWindow& inspector(){static DevToolsWindow tool;return tool;}
};
DevToolsWindow* DevToolsWindow::GetInstanceForInspectedWebContents(Page* page){
  return inspector().inspected==page?&inspector():nullptr;
}
struct Window {
  struct ExtensionDock {
    HWND PanelEndpoint(Page*,HWND){return unknown;}
  } panel;
  ExtensionDock* extension_dock_=nullptr;
  HWND host_=owner;
  std::unique_ptr<views::Widget> renderer_=std::make_unique<views::Widget>();
  Page page{page_hwnd,this},frontend{dock_hwnd,nullptr},other{unknown,this};
  struct Pane{
    std::unique_ptr<views::WebView> web=std::make_unique<views::WebView>();
    std::unique_ptr<views::WebView> tools=std::make_unique<views::WebView>();
  };
  std::array<Pane,3> panes_;
  Window(){panes_[0].web->page=&page;}
  bool split_layout_=false,selected=true,accessible=true,pinned_library_closing_=false;
  bool CanUsePinnedLibrary()const{return true;}
  bool SelectedSplitPaneMounted(Page*)const{return selected&&split_layout_;}
  bool IsWorkspacePageAccessible(Page*)const{return accessible;}
  Page* active()const{return panes_[0].web->page;}
  std::string PinnedLibraryProfileID()const{return "profile";}
  struct Info{std::string space_id="space";};
  Info Sidebar()const{return {};}
  struct Group{std::vector<Page*> pages;};
  std::optional<Group> GetActiveSplit()const{
    if(split_layout_)return Group{{active(),panes_[1].web->page}};
    return {};
  }
  struct{bool bound=false;}native_media_;
  struct{bool InputEnabled(views::Widget&)const{return true;}}library_page_fade_;
ACTUAL
};
int main(){
  Window w;
  auto unique=[&]{return w.UniquePinnedRendererFocusChild(w.page,viewport);};
  auto saved=[&]{
    auto source=w.CapturePinnedLibrarySource();
    assert(source);
    return source->focus;
  };
  children={page_hwnd};
  assert(unique()==page_hwnd&&saved()->hwnd==page_hwnd);
  children={unknown};
  assert(!unique()&&!saved());
  children={page_hwnd,unknown};
  assert(!unique()&&!saved());
  w.extension_dock_=&w.panel;
  assert(unique()==page_hwnd);
  children={unknown};assert(!unique());
  children={page_hwnd,unknown,dock_hwnd};assert(!unique());
  w.extension_dock_=nullptr;
  auto& tools=DevToolsWindow::inspector();
  tools={&w.page,&w.frontend,&w.frontend};
  w.panes_[0].tools->page=&w.frontend;
  focus=dock_hwnd;
  children={dock_hwnd,page_hwnd};
  assert(!w.CapturePinnedRendererFocusTarget(w.page,viewport,dock_hwnd));
  assert(w.CapturePinnedRendererFocusTarget(w.frontend,viewport,dock_hwnd));
  auto ticket=saved();
  assert(unique()==page_hwnd&&ticket&&ticket->hwnd==page_hwnd);
  auto matches=[&]{return w.MatchesPinnedRendererFocusTarget(*ticket,w.page,viewport);};
  assert(matches());
  ticket->hwnd=dock_hwnd;assert(!matches());ticket->hwnd=page_hwnd;
  w.page.view.endpoint=unknown;assert(!matches()&&!unique());w.page.view.endpoint=page_hwnd;
  w.page.view.routing++;assert(!matches());w.page.view.routing--;
  children={page_hwnd,dock_hwnd};
  assert(matches()&&unique()==page_hwnd);
  for(auto* gate:{&tools.docked,&w.accessible,&w.panes_[0].tools->shown}){
    *gate=false;assert(!unique()&&!saved());*gate=true;
  }
  tools.inspected=&w.other;assert(!unique());tools.inspected=&w.page;
  tools.mounted=nullptr;assert(!unique());tools.mounted=&w.frontend;
  tools.frontend=&w.other;assert(!unique());tools.frontend=&w.frontend;
  w.frontend.profile=2;assert(!unique());w.frontend.profile=1;
  w.frontend.view.endpoint=page_hwnd;assert(!unique());w.frontend.view.endpoint=dock_hwnd;
  children={page_hwnd};assert(!unique());
  w.panes_[0].tools->page=nullptr;assert(!unique());w.panes_[0].tools->page=&w.frontend;
  children={dock_hwnd};assert(!unique());
  children={page_hwnd,dock_hwnd,unknown};assert(!unique()&&!saved());
  w.panes_[1].web->page=&w.other;
  w.split_layout_=true;
  assert(!unique()&&saved()->hwnd==page_hwnd);
  focus=unknown;assert(!saved());
  focus=dock_hwnd;w.selected=false;assert(!saved());
}
""".replace("ACTUAL", actual)
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_media_refocus_and_private_page_actions_allow_only_owned_idle_split_popups(self):
        source = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <memory>
#include <vector>
using HWND=int;
bool captured=false;
bool GetCapture(){return captured;}
enum class FocusState{Unfocused,Keyboard};
struct ToolTip{
  bool tooltip,hit,tab;
  explicit operator bool()const{return tooltip;}
  bool IsHitTestVisible()const{return hit;}
  bool IsTabStop()const{return tab;}
};
struct UIElement{
  int id=0;
  bool tooltip=false,hit=false,tab=false,focused=false;
  explicit operator bool()const{return id;}
  bool operator==(const UIElement& other)const{return id==other.id;}
  auto FocusState()const{return focused ? ::FocusState::Keyboard : ::FocusState::Unfocused;}
  template<typename T>T try_as()const{return {tooltip,hit,tab};}
};
namespace Controls::Primitives{
struct Popup{
  int id,root;
  UIElement child;
  bool open=true;
  explicit operator bool()const{return id;}
  bool operator==(const Popup& other)const{return id==other.id;}
  int XamlRoot()const{return root;}
  bool IsOpen()const{return open;}
  UIElement Child()const{return child;}
};
}
using Controls::Primitives::Popup;
namespace Media::VisualTreeHelper {
std::vector<Popup> shown;
const auto& GetOpenPopupsForXamlRoot(int){return shown;}
}
namespace Input::FocusManager {
UIElement focused;
UIElement GetFocusedElement(int){return focused;}
}
struct Resize{
  struct Handle{Popup popup;UIElement input;bool setting=false;};
  int owner_=1,root_=2;
  std::vector<std::shared_ptr<Handle>> handles_;
  bool dragging=false;
  bool Active()const{return dragging;}
  RESIZE_CHECK
};
struct Board{
  int owner_=1,root_=2;
  Popup popup_{12,2,{22}};
  UIElement strip_{22};
  bool gesture=false,menu=false,focus=false;
  bool GestureActive()const{return gesture;}
  bool MenuOpen()const{return menu;}
  bool HasFocus()const{return focus;}
  BOARD_POPUP
  BOARD_CHECK
};
struct Surface{
  int owner_=1;
  bool available=true;
  struct {bool drag=false;bool DragActive()const{return drag;}} sidebar_;
  Resize resize_;
  Board board_;
  bool Available()const{return available;}
  SURFACE_CHECK
};
using IdleSplitPopup=std::function<bool(HWND,const Popup&)>;
struct Regular{
  bool application_quit_key_=false;
  HWND native_=1;
  Board& split_board_;
  Resize& split_resize_;
  Surface& surface;
  explicit Regular(Surface& s):split_board_(s.board_),split_resize_(s.resize_),surface(s){}
  bool SplitSurfaceAvailable()const{return surface.available && !surface.sidebar_.drag && !GetCapture();}
  IdleSplitPopup Bind(std::weak_ptr<int> life){return REGULAR_CALLBACK;}
};
struct Private:std::enable_shared_from_this<Private>{
  struct{int window=1;} key_;
  Surface* split_surface_=nullptr;
  IdleSplitPopup Bind(){auto weak=weak_from_this();return PRIVATE_CALLBACK;}
  struct Controls {
    bool open()const{return false;}
    bool composing()const{return false;}
    bool blocks_page()const{return false;}
    bool OwnsPopup(UIElement child)const{return child.id==id;}
    bool OwnsReader(UIElement child)const{return child.id==41;}
    int id=42;
  } actions, find_bar_{43};
  Controls *page_actions_=&actions, *copy_toast_=&actions, *recent_=nullptr,
           *command_=nullptr, *library_=nullptr;
  bool page_action_=true,mounted_=true,ready_=true,application_quit_key_=false,
       quick_view_=false,find_open_=false;
  bool CanUseTitleMenu()const{return true;}
  struct{int XamlRoot()const{return 2;}} root_;
  PRIVATE_ACTIONS
};
struct Library{
  IdleSplitPopup idle_split_popup_;
  bool media=true,blocked=false,allowed=false;
  bool media_open()const{return media;}
  bool blocks_page()const{return blocked;}
  struct {bool expired()const{return false;}} life,ticket;
  void Check(const std::vector<Popup>& popups,HWND owner){
    allowed=false;
    auto eligible=[] {return !GetCapture();};
    POPUP_FILTER
    allowed=true;
  }
};
int main(){
 for(bool is_private:{true,false}){
  Surface surface;
  auto& resize=surface.resize_;
  auto& board=surface.board_;
  Popup first{10,2,{20}},second{11,2,{21}};
  for(auto popup:{first,second})
    resize.handles_.push_back(std::make_shared<Resize::Handle>(Resize::Handle{popup,popup.child}));
  auto owner=std::make_shared<Private>();owner->split_surface_=&surface;
  auto life=std::make_shared<int>(1);
  Regular regular(surface);
  Library library;
  library.idle_split_popup_=is_private?owner->Bind():regular.Bind(life);
  auto verify=[&](bool expected,std::vector<Popup> popups,int window=1){
    library.Check(popups,window);
    assert(library.allowed==expected);
  };
  std::vector<Popup> split{first,second,board.popup_};
  if(is_private){
    auto& shown=Media::VisualTreeHelper::shown;
    shown=split;
    owner->mounted_=false;
    assert(!owner->CanUsePageActions() && owner->CanUsePageActions(false,true));
    owner->ready_=false;
    assert(!owner->CanUsePageActions(false,true));
    owner->ready_=true;
    owner->mounted_=true;
    assert(owner->CanUsePageActions());
    shown.push_back({14,2,{41}});
    assert(owner->CanUsePageActions());
    resize.dragging=true;
    assert(!owner->CanUsePageActions());
    resize.dragging=false;
    shown.push_back({15,2,{43}});
    owner->find_open_=true;
    assert(!owner->CanUsePageActions()&&owner->CanUsePageActions(true));
    shown.push_back({16,2,{44}});
    assert(!owner->CanUsePageActions(true));
  }
  verify(true,split);
  verify(true,{first,second,{13,2,{30,true}}});
  verify(false,split,3);
  verify(false,{first,{99,2,{21}}}); // Same child in a foreign popup.
  verify(false,{first,{11,2,{99}}});
  verify(false,{first,{11,9,{21}}});
  verify(false,{first,{11,2,{21},false}});
  verify(false,{first,{13,2,{30,true,true}}});
  verify(false,{first,{13,2,{30,true,false,true}}});
  for(auto flag:{&library.blocked,&captured,&resize.dragging,&surface.sidebar_.drag,
                 &board.gesture,&board.menu,&board.focus,&resize.handles_[1]->input.focused,
                 &resize.handles_[1]->setting}){
    *flag=true;verify(false,split);*flag=false;
  }
  Input::FocusManager::focused=second.child;verify(false,split);
  Input::FocusManager::focused={};
  library.media=false;verify(false,split);library.media=true;
  surface.available=false;verify(false,split);surface.available=true;
  verify(true,split);
  owner.reset();life.reset();verify(false,split);
 }
}
"""
        board = (WINDOWS / "WinUI/SplitBoard.h").read_text()
        resize = (WINDOWS / "WinUI/SplitResizeControls.h").read_text()
        surface = (WINDOWS / "WinUI/PrivateSplitSurface.h").read_text()
        private = (WINDOWS / "WinUI/PrivateWindow.h").read_text()
        regular = (WINDOWS / "WinUI/AvenView.h").read_text()
        source = source.replace("BOARD_POPUP", method(board, "bool OwnsPopup("))
        for name, text in (("RESIZE", resize), ("BOARD", board), ("SURFACE", surface)):
            source = source.replace(name + "_CHECK", method(text, "bool OwnsIdlePopup("))
        source = source.replace("PRIVATE_CALLBACK", method(private, "[weak](HWND window, const auto& popup)"))
        source = source.replace("PRIVATE_ACTIONS", method(private, "bool CanUsePageActions("))
        source = source.replace("REGULAR_CALLBACK", method(regular, "[this, life](HWND owner, const auto& popup)"))
        focus = LIBRARY[LIBRARY.index("void FocusSearchWhenReady(") :]
        popup_filter = focus[
            focus.index("const auto idle_split =") : focus.index("const auto current = FocusManager::")
        ]
        source = source.replace("POPUP_FILTER", popup_filter)
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_regular_downloads_share_only_the_current_authorized_filter(self):
        source = r"""
#include <algorithm>
#include <cassert>
#include <memory>
#include <optional>
#include <string>
#include <vector>
namespace base {
std::wstring UTF8ToWide(const std::string& s) { return {s.begin(),s.end()}; }
}
enum class LibrarySection { kDownloads, kMedia, kArchive, kSpaces };
struct WindowsWindow {
  FILTER;
  struct Owner { std::string profile="p", space="s"; };
  struct State {
    LibrarySection section = LibrarySection::kDownloads;
    Owner source;
    LibraryFilter filter{{"p","q"}, "", "", "all", -1, false};
    int generation=1,request=2,preview=3,selected=4,action_revision=7,reveal=8;
    int refresh_count=42,restore=0;
    bool media_refreshing=true,media_dirty=true,archive_dirty=false;
    std::wstring archive_status;
    std::vector<int> downloads{1},media_rows{4},refresh_rows{6},thumbnails{4};
    std::optional<int> next=10;
    bool downloads_dirty=false;
    std::string query="old";
  } state;
  State* pinned_library_=&state;
  struct {bool window=false;} private_key_;
  struct {bool GetWeakPtr()const{return true;}} weak_factory_;
  struct Bridge {
    std::wstring text;
    bool accepted=true;
    bool select(int, int, LibrarySection section, const wchar_t* query) {
      assert(section==LibrarySection::kDownloads);
      if(accepted)text=query;
      return accepted;
    }
  } bridge;
  Bridge* pinned_library_api_=&bridge;
  bool pinned_media_library_bound_=true,pinned_library_downloads_ready_=true;
  bool foreground=false,live=true,visible=true,accessible=true;
  int host_=1,index=1;
  std::string encrypted;
  std::vector<std::weak_ptr<WindowsWindow>> owners;
  struct Peer {
    WindowsWindow* p;
    explicit operator bool()const{return p;}
    WindowsWindow* get()const{return p;}
  };
  std::vector<Peer> RegularWindowOwners()const {
    std::vector<Peer> result;
    for(auto ref:owners)result.push_back({ref.lock().get()});
    return result;
  }
  bool CanDisplayPinnedLibrary()const{return visible&&!private_key_.window;}
  bool SamePinnedLibrarySource(const Owner&)const{return live;}
  bool IsWorkspaceSpaceAccessible(const std::string&)const{return accessible;}
  bool IsWorkspaceProfileAccessible(const std::string&)const{return accessible;}
  bool IsEncryptedPrivateProfile(const std::string& p)const{return p==encrypted;}
  bool OwnsPinnedLibraryForeground()const{return foreground;}
  void ClosePinnedLibrary(bool){pinned_library_=nullptr;}
  void OnBackground() { BACKGROUND }
  int PinnedLibraryContext()const{return 1;}
  int PinnedLibraryDownloadIndex()const{return index;}
  struct SidebarData{std::string space_id;};
  SidebarData Sidebar()const{return {state.source.space};}
  std::string PinnedLibraryProfileID()const{return state.source.profile;}
  struct Profile{std::string id;};
  std::vector<Profile> PinnedLibraryProfiles()const{return {{"q"},{"p"}};}
  METHODS
};
int main() {
  using Section=LibrarySection;
  auto a=std::make_shared<WindowsWindow>(), b=std::make_shared<WindowsWindow>();
  a->foreground=true;
  a->owners=b->owners={a,b};
  a->state.query="latest";
  b->state.filter.profiles.clear();
  assert(b->InitialPinnedDownloadQuery()=="latest");
  assert(b->KeepBackgroundDownloads());
  auto unchanged=[&]{
    a->PublishPinnedDownloadQuery();
    assert(b->state.query=="old" && b->bridge.text.empty() && b->state.request==2);
  };
  for(auto section:{Section::kArchive,Section::kMedia,Section::kSpaces}) {
    b->state.section=section; unchanged();
    b->state.section=Section::kDownloads;
    a->state.section=section; unchanged();
    a->state.section=Section::kDownloads;
  }
  for(bool* flag:{&a->accessible,&b->accessible,&b->live,&a->live,&a->visible,
      &b->visible,&a->foreground,&b->pinned_library_downloads_ready_}){
    *flag=false;unchanged();*flag=true;
  }
  b->private_key_.window=true;unchanged();b->private_key_.window=false;
  b->index=2;unchanged();b->index=1;
  b->state.source.space="other";unchanged();b->state.source.space="s";
  b->state.source.profile="q";unchanged();b->state.source.profile="p";
  b->encrypted="p";unchanged();b->encrypted="q";unchanged();b->encrypted="";
  auto& filter=b->state.filter;
  filter.profiles.pop_back();unchanged();filter.profiles.push_back("q");
  filter.media=true;unchanged();filter.media=false;
  filter.kind="image";unchanged();filter.kind="all";
  filter.state=1;unchanged();filter.state=-1;
  filter.profile="p";unchanged();
  a->state.filter.profile=filter.profile="missing";unchanged();
  a->state.filter.profile=filter.profile="p";
  auto revoked=[&]{
    // A queued native file completion can run after foreground returns but
    // before the posted activation refresh. No old token may still match.
    b->foreground=true;
    const auto& state=b->state;
    assert(state.downloads_dirty && !state.request && !state.selected && !state.preview);
    assert(state.reveal!=8 && state.action_revision!=7);
    assert(state.downloads.empty() && state.media_rows.empty() && state.refresh_rows.empty());
    assert(state.thumbnails.empty() && !state.next && !state.refresh_count);
    assert(!state.media_dirty && !state.media_refreshing);
    b->foreground=false;
  };
  b->OnBackground();revoked();
  assert(b->state.query=="old" && b->pinned_library_);
  auto reset=[&]{b->state=WindowsWindow::State{};b->state.filter.profile="p";};
  reset();b->bridge.accepted=false;a->PublishPinnedDownloadQuery();revoked();
  assert(b->state.query=="old");
  reset();b->bridge.accepted=true;
  a->PublishPinnedDownloadQuery();
  revoked();
  assert(b->state.query=="latest" && b->bridge.text==L"latest");
  assert(!b->state.request && !b->state.selected && b->state.downloads_dirty);
  assert(filter.profile=="p" && filter.kind=="all" && filter.state==-1);
}
"""
        methods = [
            "bool PinnedMediaProfilesCurrent(",
            "void RevokePinnedArchiveRestore(",
            "void RevokePinnedDownloadActions(",
            "void InvalidatePinnedDownloadResults(",
            "bool CanSharePinnedDownloadQuery(",
            "bool SamePinnedDownloadOwner(",
            "bool KeepBackgroundDownloads(",
            "bool SharesPinnedDownloadQuery(",
            "std::string InitialPinnedDownloadQuery(",
            "void PublishPinnedDownloadQuery(",
        ]
        source = source.replace("FILTER", method(INDEX, "struct LibraryFilter {"))
        update = method(NATIVE, "void UpdatePinnedLibrary()")
        source = source.replace(
            "BACKGROUND",
            method(
                update[
                    update.index("if (!OwnsPinnedLibraryForeground())", update.index("ResetPinnedMediaResults();")) :
                ],
                "if (!OwnsPinnedLibraryForeground())",
            ),
        )
        source = source.replace("METHODS", "\n".join(method(NATIVE, signature) for signature in methods))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_regular_fallback_media_reads_and_spaces_restore_keep_downloads_type(self):
        source = r"""
#include <algorithm>
#include <cassert>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
namespace base {
std::wstring UTF8ToWide(std::string_view text){return {text.begin(),text.end()};}
std::string WideToUTF8(const std::wstring& text){return {text.begin(),text.end()};}
}
FILTERS
enum class LibrarySection{kDownloads,kMedia,kArchive,kSpaces,kFolios};
constexpr bool FALSE=false;
bool GetCapture(){return false;}
void EnableWindow(int,bool){assert(false);}
struct Window {
  struct Source {std::string profile="p",space="s";int viewport=1;bool enabled=false;};
  struct State {
    DesktopDownloadIndex::LibrarySelection filter;
    std::string query="draft";
    Source source;
    int restore=0,generation=1;
    std::vector<int> input{1},ax{1};
    LibrarySection section=LibrarySection::kDownloads;
  } state;
  State* pinned_library_=&state;
  struct {
    DesktopDownloadIndex::LibrarySelection filter;
    std::optional<Source> query_source;
    bool open=false;
  } native_spaces_;
  struct {bool bound=false;std::wstring query;} native_media_;
  struct {bool GetWeakPtr()const{return true;}} weak_factory_;
  struct Bridge {
    bool select(int,int,LibrarySection,const wchar_t* query){return std::wstring(query)==L"draft";}
    void close(int,int,bool){assert(false);}
  } bridge;
  Bridge* pinned_library_api_=&bridge;
  bool folio_library_bound_=false,saved=true;
  bool FlushLocalFolios(){return saved;}
  bool pinned_media_library_bound_=true,pinned_library_downloads_ready_=true,accessible=true;
  int host_=1,pinned_library_serial_=1;
  bool NativeMediaOpen(){return native_media_.bound;}
  bool PinnedLibraryCurrent(){return pinned_library_;}
  bool NativeSpacesCurrent(){return native_spaces_.open;}
  bool CanUsePinnedLibrary(){return true;}
  int PinnedLibraryContext(){return 0;}
  bool SamePinnedLibrarySource(const Source&)const{return true;}
  bool IsWorkspaceProfileAccessible(const std::string&)const{return accessible;}
  bool IsWorkspaceSpaceAccessible(const std::string&)const{return accessible;}
  std::optional<Source> CapturePinnedLibrarySource(bool){return Source{};}
  void RetireNativeMedia(bool){assert(false);}
  void SetNativeMediaModal(bool,bool){assert(false);}
  void PublishNativeMedia(bool){assert(false);}
  void RefreshNativeMedia(bool){assert(false);}
  void InvalidatePinnedDownloadResults(bool){}
  void ClosePinnedLibrary(bool){assert(false);}
  void ShowPinnedArchive(){}
  DesktopDownloadIndex::LibraryFilter read;
  std::wstring shown;
  void RequestPinnedDownloadHistory(){
    state.filter.query=state.query;
    read=READ_FILTER;
    DISPLAY_KIND
    shown=kind;
  }
  void OpenNativeSpaces(){
    const bool same_source=accessible;
    SAVE_SPACES
    native_spaces_.open=true;pinned_library_=nullptr;
  }
  void CloseNativeSpaces(bool,bool){native_spaces_={};}
  bool OpenPinnedLibrary(LibrarySection section,std::optional<Source> source,std::wstring query,
                         DesktopDownloadIndex::LibrarySelection filter){
    assert(source);
    state=State{};pinned_library_=&state;state.section=section;
    RESTORE_FILTER
    state.query=base::WideToUTF8(query);
    RequestPinnedDownloadHistory();
    return true;
  }
  QUERY_CURRENT
  SELECT_SECTION
};
int main(){
  using Section=LibrarySection;
  {
    Window w;
    w.SelectPinnedLibrarySection(Section::kFolios);
    assert(w.state.section==Section::kDownloads);
    w.folio_library_bound_=true;
    w.pinned_library_downloads_ready_=false;
    w.SelectPinnedLibrarySection(Section::kFolios);
    assert(w.state.section==Section::kFolios);
    w.saved=false;
    w.SelectPinnedLibrarySection(Section::kArchive);
    assert(w.state.section==Section::kFolios);
  }
  for(const std::string type:{"document","archive","other","image","video","audio","all"}){
    for(bool via_spaces:{false,true}){
      Window w;
      auto& f=w.state.filter;
      assert(f.SetKind(type) && !f.SetKind("unknown"));
      f.profile="p";f.state=1;
      if(via_spaces)w.SelectPinnedLibrarySection(Section::kSpaces);
      w.SelectPinnedLibrarySection(Section::kMedia);
      const auto expected=type=="document" || type=="archive" || type=="other" ? "all" : type;
      assert(w.read.media && w.read.kind==expected && w.shown==base::UTF8ToWide(expected));
      assert(f.kind==type && w.read.query=="draft" && w.read.profile=="p" && w.read.state==1);
      assert(!f.SetKind("document") && !f.SetKind("archive") && !f.SetKind("other"));
      assert(f.SetKind("video"));
      w.SelectPinnedLibrarySection(Section::kSpaces);
      w.SelectPinnedLibrarySection(Section::kDownloads);
      assert(!w.read.media && w.read.kind==type && w.shown==base::UTF8ToWide(type));
      assert(w.read.query=="draft" && w.read.profile=="p" && w.read.state==1);
      w.SelectPinnedLibrarySection(Section::kArchive);
      w.SelectPinnedLibrarySection(Section::kMedia);
      assert(w.read.media && w.read.kind=="video" && w.shown==L"video");
      assert(f.SetKind("all"));
      w.SelectPinnedLibrarySection(Section::kDownloads);
      assert(f.kind==type && w.read.kind==type);
      assert(f.SetKind("audio"));
      w.SelectPinnedLibrarySection(Section::kMedia);
      assert(w.read.kind=="audio");
      w.SelectPinnedLibrarySection(Section::kSpaces);
      w.accessible=false;
      w.SelectPinnedLibrarySection(Section::kDownloads);
      assert(w.native_spaces_.open && !w.pinned_library_);
    }
  }
}
"""
        source = source.replace("FILTERS", library_filters())
        source = source.replace("QUERY_CURRENT", method(SPACES, "bool NativeSpacesQueryCurrent()"))
        source = source.replace("SELECT_SECTION", method(NATIVE, "void SelectPinnedLibrarySection("))
        source = source.replace("SAVE_SPACES", method(method(SPACES, "bool OpenNativeSpaces()"), "if (same_source)"))
        opened = NATIVE[NATIVE.index("bool OpenPinnedLibrary(") :]
        start = opened.index("pinned_library_->filter =")
        source = source.replace("RESTORE_FILTER", opened[start : opened.index("if (continuing_query)", start)])
        request = method(NATIVE, "void RequestPinnedMediaLibrary()")
        read = request.split("index->ReadLibrary(", 1)[1].split(",", 1)[0]
        source = source.replace("READ_FILTER", read)
        show = method(NATIVE, "void ShowPinnedMediaLibrary(")
        source = source.replace(
            "DISPLAY_KIND", show[show.index("const auto kind =") : show.index("pinned_media_library_api_->update(")]
        )
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_download_actions_expire_before_the_activation_queue_drains(self):
        source = r"""
#include <cassert>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND=void*;
int windows[5];
HWND host=&windows[0],popup=&windows[1],foreign=&windows[2],dialog=&windows[3],foreground=host;
HWND nested=&windows[4], print_dialog=nullptr, image_dialog=nullptr;
namespace winui {
struct FolioImages {
  static bool OwnsPicker(HWND owner, HWND next) {
    return owner==host && next && next==image_dialog;
  }
};
}
bool IsDownloadPrintDialog(HWND owner,HWND next){
  return owner==host && next && next==print_dialog;
}
HWND GetForegroundWindow(){return foreground;}
constexpr int GA_ROOTOWNER=1,GWL_STYLE=2,WS_POPUP=4,WS_CAPTION=8,WS_THICKFRAME=16;
HWND GetAncestor(HWND h,int){return h==popup||h==nested||h==dialog ? host : h;}
int GetWindowThreadProcessId(HWND,void*){return 1;}
int GetCurrentThreadId(){return 1;}
int GetWindowLongPtrW(HWND h,int){return h==dialog ? WS_POPUP|WS_CAPTION : WS_POPUP;}
bool IsWindowEnabled(HWND){return true;}
bool IsWindowVisible(HWND){return true;}
struct hresult_error { std::wstring message()const{return {};} };
void OutputDebugStringW(const wchar_t*){assert(false);}
constexpr int FROM_HERE=0,WM_ACTIVATE=6,WA_INACTIVE=0,WM_NCDESTROY=130;
int LOWORD(int w){return w&65535;}
#define CALLBACK
using LRESULT=intptr_t;
using UINT=int;
using WPARAM=uintptr_t;
using LPARAM=intptr_t;
using UINT_PTR=uintptr_t;
using DWORD_PTR=uintptr_t;
using Proc=LRESULT(*)(HWND,UINT,WPARAM,LPARAM,UINT_PTR,DWORD_PTR);
struct Watch { HWND window; Proc proc; UINT_PTR id; DWORD_PTR context; } watch;
bool canWatch=true;
bool SetWindowSubclass(HWND window,Proc proc,UINT_PTR id,DWORD_PTR context){
  assert(!watch.window && (window==popup||window==nested||window==print_dialog||window==image_dialog));
  if(canWatch)watch={window,proc,id,context};
  return canWatch;
}
void RemoveWindowSubclass(HWND window,Proc proc,UINT_PTR id){
  assert(window==watch.window && proc==watch.proc && id==watch.id);watch={};
}
LRESULT DefSubclassProc(HWND,UINT,WPARAM,LPARAM){return 0;}
void YieldPopup(HWND next,UINT message=WM_ACTIVATE){
  assert(watch.window==foreground);
  watch.proc(watch.window,message,WA_INACTIVE,reinterpret_cast<LPARAM>(next),watch.id,watch.context);
  foreground=next;
}
struct AvenWindow;
AvenWindow* registered=nullptr;
AvenWindow* FindPinnedRegularOwner(HWND,void*);
std::deque<std::function<void()>> jobs;
void drain(){
  while(!jobs.empty()){auto job=jobs.front();jobs.pop_front();job();}
}
namespace Microsoft::UI::Dispatching {
struct DispatcherQueue {
  static DispatcherQueue GetForCurrentThread(){return {};}
  explicit operator bool()const{return true;}
  void TryEnqueue(std::function<void()> job)const{jobs.push_back(job);}
};
}
namespace base {
struct SingleThreadTaskRunner {
  static auto GetCurrentDefault(){static SingleThreadTaskRunner queue;return &queue;}
  void PostTask(int,std::function<void()> job){jobs.push_back(job);}
};
template<class... T> auto BindOnce(T... args){return std::bind(args...);}
std::string WideToUTF8(const std::wstring& s){return {s.begin(),s.end()};}
}
enum class LibrarySection {kDownloads,kMedia,kArchive,kFolios};
enum class DownloadLibraryAction {kPrepare,kOpen,kClose,kReveal,kSearch,kMore};
enum class MediaPanelAction {kQuery};
struct WindowsWindow {
  uint64_t regular_activation_epoch_=0;
  bool folio_library_bound_=false,folio_tabs_bound_=false;
  int native_shows=0;
  void PublishFolioTabs(bool show){assert(show);++native_shows;}
  int host_=1;
  int PinnedLibraryContext(){return 1;}
  struct FolioHooks {
    bool active=false;
    void activate(int,int,bool value){active=value;}
  } hooks;
  FolioHooks* folio_library_api_=&hooks;
  struct State {
    LibrarySection section=LibrarySection::kDownloads;
    std::string query="old";
    uint64_t generation=1,request=2,preview=3,selected=4,action_revision=7,reveal=8,restore=0;
    bool archive_dirty=false;
    std::wstring archive_status;
    int refresh_count=42;
    bool media_refreshing=true,media_dirty=true,downloads_dirty=false;
    std::vector<int> downloads{1},media_rows{4},refresh_rows{6},thumbnails{4};
    std::optional<int> next=10;
  } state;
  State* pinned_library_=&state;
  struct {WindowsWindow* p;WindowsWindow* GetWeakPtr(){return p;}} weak_factory_{this};
  struct {bool bound=false;std::optional<int> focus_return=1;} native_media_;
  int NativeClipboardSequence(){return 0;}
  void UpdateNativeClipboardOwner(int){assert(false);}
  NATIVE_MEDIA_OPEN
  bool OwnsPinnedLibraryForeground()const{return foreground==host || foreground==popup || foreground==nested;}
  bool PinnedLibraryOwnerCurrent()const{return pinned_library_ && OwnsPinnedLibraryForeground();}
  bool pinned_media_library_bound_=true;
  int updates=0,reads=0;
  std::string read_query;
  void RequestPinnedDownloadHistory(){assert(PinnedLibraryCurrent());++reads;read_query=state.query;}
  struct {bool open=false;} native_spaces_;
  bool pinned_library_downloads_ready_=true;
  std::optional<int> prepared_library_source_;
  void CloseNativeSpaces(bool){assert(false);}
  void ClosePinnedLibrary(bool){assert(false);}
  int CapturePinnedLibrarySource(){assert(false);}
  bool OpenPinnedLibrary(LibrarySection,std::optional<int>){assert(false);}
  bool RunNativeMedia(bool,MediaPanelAction,int,const wchar_t*){assert(false);}
  bool RevealPinnedLibraryDownload(const wchar_t*){assert(false);}
  void ShowPinnedDownloadLibrary(const wchar_t*){assert(false);}
  void ResetPinnedMediaResults(){InvalidatePinnedDownloadResults(false);RequestPinnedDownloadHistory();}
  int archive_updates=0;
  std::wstring feedback;
  void ShowPinnedArchive(const wchar_t* status){
    ++archive_updates;
    feedback=status;
    read_query=state.query;
  }
  void UpdatePinnedLibrary(){
    if(!pinned_library_)return;
    ++updates;
    REFRESH
    ARCHIVE_UPDATE
  }
  NATIVE_METHODS
};
struct AvenWindow {
  HWND hwnd_=host,library_popup_=nullptr;
  bool primary_ready_=true;
  std::shared_ptr<int> primary_lifetime_=std::make_shared<int>(1);
  struct View {
    int closed=0;
    struct {operator bool() const {return false;} void Exit(){assert(false);}} website;
    bool revealing=true, hover_pending=true;
    void HoldSidebarReveal(){hover_pending=false;}
    void InterruptSelectedTabReveal(){revealing=false;}
    struct Library {
      LibrarySection section_=LibrarySection::kDownloads;
      bool open_=true,downloads_=true,archive_restoring_=false,folios_=true;
      struct {bool available=false;bool bound()const{return available;}} media_panel_;
      struct {std::vector<int> bounds() const {return {};}} tabs;
      LIBRARY_METHODS
    } library_;
    VIEW_ROWS
    void RefreshClearAvailability(){}
    void Deactivate(bool){++closed;}
  } view;
  View* view_=&view;
  struct {WindowsWindow* context;} callbacks_;
  void (*pinned_library_activation_)(WindowsWindow*,bool)=[](WindowsWindow* window,bool active){
    window->PinnedLibraryActivationChanged(active);
  };
  void Bind(WindowsWindow& owner,LibrarySection section,bool live=false){
    registered=this;
    callbacks_.context=&owner;
    view.library_.section_=owner.state.section=section;
    view.library_.downloads_=section==LibrarySection::kDownloads || section==LibrarySection::kMedia;
    view.library_.media_panel_.available=owner.native_media_.bound=live;
  }
  void Activate(int wparam,HWND next){
    auto* self=this;
    auto lparam=reinterpret_cast<intptr_t>(next);
    switch(WM_ACTIVATE){ ACTIVATE }
  }
  WINUI_METHODS
};
AvenWindow* FindPinnedRegularOwner(HWND hwnd,void* context){
  return registered && registered->hwnd_==hwnd && registered->callbacks_.context==context ? registered : nullptr;
}
int main(){
  using Action=DownloadLibraryAction;
  using Section=LibrarySection;
  {
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,Section::kDownloads);
    owner.pinned_library_=nullptr;
    ui.Activate(WA_INACTIVE,foreign);
    ui.Activate(1,foreign);
    assert(owner.regular_activation_epoch_==1);
    drain();
  }
  // An Archive that survived in the background rechecks sibling changes
  // on activation. The callback preserves the filter and delivers status once.
  {
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,Section::kArchive);
    owner.state.query="example";
    owner.state.archive_status=L"Restore cancelled";
    ui.Activate(WA_INACTIVE,foreign);
    foreground=foreign;
    drain();
    assert(!owner.archive_updates && !owner.reads);
    foreground=host;
    ui.Activate(1,foreign);
    assert(!owner.archive_updates);
    drain();
    assert(owner.archive_updates==1 && owner.read_query=="example" && !owner.reads);
    assert(owner.feedback==L"Restore cancelled" && owner.state.archive_status.empty());
    ui.Activate(1,foreign);
    drain();
    assert(owner.archive_updates==2 && owner.feedback.empty());
    owner.state.restore=1;
    ui.view.library_.archive_restoring_=true;
    ui.Activate(1,foreign);
    drain();
    assert(owner.archive_updates==2 && !owner.state.archive_dirty && owner.state.restore==1);
    // The user leaves and returns before the deactivation queue drains.
    // Revoke the old restore immediately, then refresh once on reactivation.
    ui.Activate(WA_INACTIVE,foreign);
    assert(!owner.state.restore && owner.state.archive_dirty && owner.archive_updates==2);
    foreground=foreign;
    assert(!owner.PinnedLibraryCurrent());
    foreground=host;
    ui.Activate(1,foreign);
    assert(!owner.state.restore && owner.archive_updates==2);
    drain();
    assert(owner.archive_updates==3 && owner.read_query=="example" && !owner.reads);
    assert(owner.feedback==L"Restore cancelled. Select the archived tab again.");
    assert(!owner.state.archive_dirty && owner.state.archive_status.empty());
  }
  // Follow the owned popup only while a restore is active. Returning
  // directly preserves it, but passing to a foreign owner must revoke it.
  {
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,Section::kArchive);
    owner.state.restore=7;
    ui.view.library_.archive_restoring_=true;
    ui.Activate(WA_INACTIVE,popup);
    foreground=popup;
    assert(watch.window==popup && owner.state.restore==7);
    YieldPopup(host);
    ui.Activate(1,popup);
    drain();
    assert(owner.state.restore==7 && !owner.archive_updates && !watch.window);
    ui.Activate(WA_INACTIVE,popup);
    foreground=popup;
    YieldPopup(nested);
    assert(watch.window==nested && owner.state.restore==7);
    YieldPopup(foreign);
    assert(!watch.window && !owner.state.restore && !owner.archive_updates);
    foreground=host;
    ui.Activate(1,foreign);
    drain();
    assert(owner.archive_updates==1 && owner.feedback.starts_with(L"Restore cancelled"));
  }
  // The chooser alone keeps a captioned dialog in the Downloads owner
  // chain. Returning to the window retains selection. Leaving revokes it.
  {
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,Section::kDownloads);
    print_dialog=dialog;
    assert(!ui.PrimaryOwnsActivation(dialog));
    ui.Activate(WA_INACTIVE,dialog);
    foreground=dialog;
    drain();
    assert(watch.window==dialog && owner.state.selected==4);
    YieldPopup(host);
    ui.Activate(1,dialog);
    drain();
    assert(!watch.window && owner.state.selected==4 && !owner.state.downloads_dirty);
    ui.Activate(WA_INACTIVE,dialog);
    foreground=dialog;
    YieldPopup(foreign);
    assert(!watch.window && !owner.state.selected && owner.state.downloads_dirty);
    drain();
    foreground=host;
    print_dialog=nullptr;
  }
  // Reactivation refreshes native tabs even with Library closed.
  {
    WindowsWindow owner;
    owner.pinned_library_=nullptr;
    owner.folio_library_bound_=owner.folio_tabs_bound_=true;
    owner.PinnedLibraryActivationChanged(true);
    assert(owner.hooks.active && owner.native_shows==1);
    owner.PinnedLibraryActivationChanged(false);
    assert(!owner.hooks.active && owner.native_shows==1);
  }
  // A captioned image picker keeps its Folio active only until the
  // dialog passes activation out of the owner chain.
  {
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,Section::kFolios);
    owner.folio_library_bound_=true;
    owner.hooks.active=true;
    assert(!ui.PrimaryOwnsActivation(dialog));
    image_dialog=dialog;
    ui.Activate(WA_INACTIVE,dialog);
    foreground=dialog;
    drain();
    assert(watch.window==dialog && owner.hooks.active);
    YieldPopup(foreign);
    image_dialog=nullptr;
    assert(!watch.window && !owner.hooks.active);
    drain();
    foreground=host;
  }
  // A formatting popup owns activation until the user leaves the app.
  // The top level won't see a second WM_ACTIVATE when that happens.
  {
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,Section::kFolios);
    owner.folio_library_bound_=true;
    owner.hooks.active=true;
    ui.Activate(WA_INACTIVE,popup);
    foreground=popup;
    drain();
    assert(watch.window==popup && owner.hooks.active);
    YieldPopup(foreign);
    assert(!watch.window && !owner.hooks.active);
    drain();
    foreground=host;
    ui.Activate(1,foreign);
    drain();
    assert(owner.hooks.active);
  }
  // Basic Downloads, enhanced Downloads and the fallback Media grid.
  for(const auto& [section,catalog]:{std::pair{Section::kDownloads,false},
                                    std::pair{Section::kDownloads,true},
                                    std::pair{Section::kMedia,true}})
  for(int route=0;route<4;++route){
    WindowsWindow owner;
    owner.pinned_media_library_bound_=catalog;
    AvenWindow ui;
    ui.Bind(owner,section);
    auto& state=owner.state;
    const auto* borrowed=state.media_rows.data();
    auto valid=[&]{return owner.PinnedLibraryCurrent() && state.reveal==8 && state.action_revision==7;};
    ui.Activate(WA_INACTIVE,popup);
    assert(!ui.view.hover_pending && !ui.view.revealing && valid() && watch.window==popup);
    foreground=popup;
    drain();
    assert(valid() && !ui.view.closed && !owner.updates);
    YieldPopup(host);
    ui.Activate(1,popup);
    drain();
    assert(valid() && !ui.view.closed && !watch.window && !owner.reads);
    owner.updates=0;
    if(route==1 || route==2){
      ui.Activate(WA_INACTIVE,popup);
      foreground=popup;
      drain();
      if(route==2){YieldPopup(nested);drain();}
      assert(valid() && watch.window==foreground && !owner.updates);
    }
    // The file completion was queued before WM_ACTIVATE. It runs after
    // foreground returns, before both deactivation and activation tasks.
    jobs.push_back([&]{
      assert(foreground==host && !owner.updates && !owner.PinnedLibraryCurrent());
      assert(!valid() && !state.reveal && state.action_revision!=7);
      assert(!state.request && !state.preview && !state.selected);
      assert(state.media_rows.data()==borrowed && *borrowed==4);
    });
    // No second host WA_INACTIVE when an owned popup passes to a foreign window.
    ui.view.revealing=true;
    if(route==0)ui.Activate(WA_INACTIVE,foreign);
    else if(route==3){canWatch=false;ui.Activate(WA_INACTIVE,popup);canWatch=true;}
    else YieldPopup(foreign);
    assert(!ui.view.revealing && !valid() && !owner.updates && !ui.view.closed && !watch.window);
    foreground=foreign;
    assert(!owner.RunPinnedDownloadLibrary(Action::kSearch,L"wrong owner"));
    assert(state.query=="old");
    foreground=host;
    ui.Activate(1,foreign);
    assert(!owner.RunPinnedDownloadLibrary(Action::kReveal,L"4"));
    assert(!owner.RunPinnedDownloadLibrary(Action::kMore,L""));
    assert(!owner.RunPinnedDownloadLibrary(Action::kSearch,nullptr));
    assert(owner.RunPinnedDownloadLibrary(Action::kSearch,L""));
    assert(owner.RunPinnedDownloadLibrary(Action::kSearch,L"new"));
    assert(state.query=="new" && state.downloads_dirty && !owner.reads && !valid());
    assert(state.media_rows.data()==borrowed && state.next==10);
    drain();
    assert(!ui.view.closed && owner.updates==1 && owner.reads==1 && owner.read_query=="new");
    assert(owner.PinnedLibraryCurrent() && !valid());
    assert(state.media_rows.empty() && state.downloads.empty() && !state.next);
    state=WindowsWindow::State{};state.section=section;
    ui.Activate(WA_INACTIVE,dialog);
    assert(!valid() && !ui.view.closed && owner.updates==1);
    foreground=dialog;
    drain();
    assert(ui.view.closed==1 && owner.updates==2 && owner.reads==1);
    foreground=host;
    state=WindowsWindow::State{};state.section=section;
    ui.Activate(WA_INACTIVE,nullptr);
    assert(!valid());
    ++state.generation;
    ui.primary_lifetime_.reset();
    foreground=foreign;
    drain();
    assert(ui.view.closed==1 && owner.updates==2);
    foreground=host;
  }
  for(auto section:{Section::kArchive,Section::kMedia}){
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,section,true);
    ui.Activate(WA_INACTIVE,popup);
    foreground=popup;
    drain();
    assert(!watch.window && !owner.state.downloads_dirty && !owner.updates);
    foreground=host;
    ui.Activate(WA_INACTIVE,foreign);
    assert(!owner.state.downloads_dirty && owner.state.reveal==8 && owner.state.action_revision==7);
    foreground=foreign;
    drain();foreground=host;
  }
  for(auto section:{Section::kDownloads,Section::kMedia})for(bool retired:{false,true}){
    WindowsWindow owner;
    AvenWindow ui;
    ui.Bind(owner,section);
    ui.Activate(WA_INACTIVE,popup);
    foreground=popup;
    if(retired)registered=nullptr;
    YieldPopup(foreign,WM_NCDESTROY);
    assert(!watch.window && owner.state.downloads_dirty!=retired);
    drain();foreground=host;
  }
}
"""
        native = [
            "bool PinnedDownloadRowsOpen(",
            "bool PinnedLibraryCurrent(",
            "bool RunPinnedDownloadLibrary(",
            "void ReconcilePinnedLibraryDeactivation(",
            "void PinnedLibraryActivationChanged(",
            "void RevokePinnedArchiveRestore(",
            "void RevokePinnedDownloadActions(",
            "void InvalidatePinnedDownloadResults(",
        ]
        winui = [
            "bool PrimaryOwnsActivation(",
            "void StopWatchingLibraryPopup(",
            "static LRESULT CALLBACK LibraryPopupActivation(",
            "void DeferPinnedLibraryActivation(",
            "void HandlePrimaryDeactivation(",
        ]
        view = (WINDOWS / "WinUI/AvenView.h").read_text()
        source = source.replace("VIEW_ROWS", method(view, "bool WatchLibraryPopup()"))
        source = source.replace("NATIVE_MEDIA_OPEN", method(MEDIA, "bool NativeMediaOpen()"))
        library = ["bool open()", "bool downloads_open()", "bool media_open()", "bool archive_restoring()", "bool ShowingFolios()"]
        source = source.replace("LIBRARY_METHODS", "\n".join(method(LIBRARY, signature) for signature in library))
        procedure = WINUI[WINUI.index("static LRESULT CALLBACK PrimaryProcedure(") :]
        source = source.replace(
            "ACTIVATE }", procedure[procedure.index("case WM_ACTIVATE:") : procedure.index("case WM_CLOSE:")] + "}"
        )
        source = source.replace(
            "REFRESH", method(NATIVE, "if (pinned_library_->downloads_dirty && PinnedLibraryOwnerCurrent())")
        )
        source = source.replace(
            "ARCHIVE_UPDATE", method(NATIVE, "if (pinned_library_->archive_dirty && PinnedLibraryCurrent())")
        )
        source = source.replace("NATIVE_METHODS", "\n".join(method(NATIVE, signature) for signature in native))
        source = source.replace("WINUI_METHODS", "\n".join(method(WINUI, signature) for signature in winui))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_nested_escape_and_background_updates_do_not_change_focus(self):
        source = r"""
#include <cassert>
#include <string>
enum class LibrarySection { kMedia,kDownloads,kSpaces,kArchive,kFolios };
enum class ArchiveAction { kClose };
enum class DownloadLibraryAction { kClose };
struct Library {
  using Section=LibrarySection;
  Section section_=Section::kDownloads;
  bool modal=false,preview=false,ime=false,shown=true,saved=true;
  bool ShowingFolios()const{return section_==Section::kFolios;}
  bool FlushFolios()const{return saved;}
  int closed=0,media_revision_=0;
  std::wstring last_search_text_;
  struct {
    std::wstring text;
    bool IsLoaded()const{return true;}
    void Text(const wchar_t* value){text=value;}
    std::wstring Text()const{return text;}
  } search_;
  struct Rows {Rows& Children(){return *this;}void Clear(){}} rows_;
  bool open()const{return shown;}
  bool composing()const{return ime;}
  bool downloads_open()const{return section_==Section::kDownloads||section_==Section::kMedia;}
  bool DismissSpacesModal(){if(!modal)return false;modal=false;return true;}
  bool DismissMediaPreview(){if(!preview)return false;preview=false;return true;}
  static void close(int* count,DownloadLibraryAction,const wchar_t*){++*count;}
  decltype(&close) download_action_=close;
  int* download_context_=&closed;
  void Send(ArchiveAction){++closed;}
  void SendDownload(DownloadLibraryAction){++closed;}
  void SetStatus(const wchar_t*){}
  void ClearPreview(){}
  DISMISS
  UPDATE
};
int main(){
  Library blocked;
  blocked.section_=LibrarySection::kFolios;
  blocked.saved=false;
  blocked.Dismiss();
  assert(!blocked.closed);
  blocked.saved=true;
  blocked.Dismiss();
  assert(blocked.closed==1);
  Library view;
  assert(view.UpdateDownloadsQuery(L"latest") && view.last_search_text_==L"latest");
  view.ime=true;view.Dismiss();
  assert(!view.UpdateDownloadsQuery(L"changed")&&!view.closed);
  view.ime=false;
  view.section_=LibrarySection::kSpaces;view.modal=true;view.Dismiss();
  assert(!view.modal&&!view.closed);view.Dismiss();assert(view.closed==1);
  view.section_=LibrarySection::kMedia;view.preview=true;view.Dismiss();
  assert(!view.preview && view.closed==1);view.Dismiss();assert(view.closed==2);
  for(auto section:{LibrarySection::kMedia,LibrarySection::kArchive,LibrarySection::kSpaces}){
    view.section_=section;assert(!view.UpdateDownloadsQuery(L"other"));
    assert(view.search_.text==L"latest");
  }
}
"""
        source = source.replace("DISMISS", method(LIBRARY, "void Dismiss()"))
        source = source.replace("UPDATE", method(LIBRARY, "bool UpdateDownloadsQuery("))
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_private_takeover_and_deferred_focus_validate_original_document(self):
        source = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
#define FROM_HERE 0
#define FALSE 0
FILTERS
namespace base {
struct OnceClosure {
  std::function<void()> callback;
  OnceClosure()=default;
  OnceClosure(std::function<void()> f):callback(std::move(f)){}
  void Reset(){callback={};}
  explicit operator bool()const{return bool(callback);}
  void Run()&&{auto f=std::move(callback);Reset();f();}
};
std::wstring UTF8ToWide(std::string_view s){return {s.begin(),s.end()};}
std::u16string UTF8ToUTF16(std::string_view s){return {s.begin(),s.end()};}
namespace i18n { std::u16string ToLower(std::u16string s){return s;} }
std::string WideToUTF8(const std::wstring& s){return {s.begin(),s.end()};}
template<typename F,typename ...Args>
std::function<void()> BindOnce(F f, Args... args){return std::bind(f,args...);}
struct SingleThreadTaskRunner {
  static SingleThreadTaskRunner* GetCurrentDefault(){static SingleThreadTaskRunner queue;return &queue;}
  std::function<void()> task;
  void PostTask(int, std::function<void()> restore){task=std::move(restore);}
};
}
int front=1, parent=1;
bool captured=false, visible=true, enabled=true, quitting=false;
int GetForegroundWindow(){return front;}
bool GetCapture(){return captured;}
int GetParent(int){return parent;}
bool IsWindowVisible(int){return visible;}
bool IsWindowEnabled(int){return enabled;}
bool ApplicationQuitPending(){return quitting;}
using HWND=int;
#define CALLBACK
using LRESULT=intptr_t;
using UINT=int;
using WPARAM=uintptr_t;
using LPARAM=intptr_t;
using DWORD_PTR=uintptr_t;
constexpr int WM_ACTIVATE=6,WA_INACTIVE=0,WM_ENABLE=10,WM_CANCELMODE=31,
  WM_SHOWWINDOW=24,WM_KILLFOCUS=8,WM_NCDESTROY=130;
int LOWORD(int w){return w&65535;}
LRESULT DefSubclassProc(HWND,UINT,WPARAM,LPARAM){return 0;}
bool IsFocusInterruptingInput(UINT){return false;}
struct Widget {
  bool closed=false;
  int handle=2;
  bool IsVisible(){return visible;}
  bool IsClosed(){return closed;}
  std::shared_ptr<Widget> GetWeakPtr(){return {};}
};
namespace views {using Widget=::Widget;int HWNDForWidget(Widget* widget){return widget->handle;}}
struct Frame;
namespace content {
struct WeakDocumentPtr { Frame* frame=nullptr;Frame* AsRenderFrameHostIfValid()const{return frame;} };
}
struct Frame {
  content::WeakDocumentPtr GetWeakDocumentPtr(){return {this};}
};
struct Page {
  Frame initial;
  Frame* current=&initial;
  Frame* GetPrimaryMainFrame(){return current;}
  bool pending=false;
  bool IsBeingDestroyed(){return false;}
  bool IsCrashed(){return false;}
  Page& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
};
enum class DownloadLibraryAction{kClose};
enum class LibrarySection{kDownloads,kMedia,kArchive,kSpaces};
struct PrivateWindowKey{
  int window=1,epoch=10;
  bool operator==(const PrivateWindowKey&)const=default;
};
struct PinnedLibrarySource{
  int owner,viewport;
  std::shared_ptr<Widget> widget;
  std::shared_ptr<Page> page;
  content::WeakDocumentPtr document;
  std::string space,profile;
  std::vector<int> panes;
  std::optional<int> focus;
  bool enabled;
};
struct WindowsWindow {
  PrivateWindowKey private_key_;
  struct {WindowsWindow* window;WindowsWindow* GetWeakPtr(){return window;}} weak_factory_{this};
  uint64_t pinned_split_input_=0;
  struct PrivatePage {
    std::shared_ptr<Page> page=std::make_shared<Page>();
    std::shared_ptr<Widget> widget=std::make_shared<Widget>();
    std::shared_ptr<Widget>& widget_=widget;
    int focused=0;
    bool blocked=false;
    bool& recent_presented_=blocked;
    PrivateWindowKey key_;
    struct {PrivatePage* page;PrivatePage* GetWeakPtr(){return page;}} weak_{this};
    struct {
      bool waiting=false;
      int rejected=0;
      bool ready()const{return !waiting;}
      void Settle(bool show){assert(!show);waiting=false;++rejected;}
    } library_page_fade_;
    base::OnceClosure library_focus_after_presentation_;
    bool page_visible_=true,page_library_=false,page_presentation_bound_=true;
    int page_presentation_context_=0,page_layout_=1;
    uint64_t page_layout_serial_=0;
    bool owned=true,accepted=true;
    bool IsOwnedWindow()const{return owned;}
    std::function<void()> publishing;
    bool present_page_(PrivateWindowKey,int,int){if(publishing)publishing();return accepted;}
    using UINT_PTR=uintptr_t;
    struct {bool IsObserving(){return false;}void Reset(){assert(false);}} row_focus_visibility_;
    struct Focus{int input_site;};
    std::optional<Focus> page_focus_;
    using PinnedPrivatePage=PrivatePage;
    uint64_t library_activation_epoch_=0;
    struct {explicit operator bool()const{return true;}void Run(){}} clipboard_activated_;
    bool clipboard_activation_bound_=true,tabs_=false,tab_focus_after_command_=false;
    void RemoveWindowSubclass(int,auto,UINT_PTR){assert(false);}
    void Observe(void*){assert(false);}
    void CancelCloseVetoFocus(){}
    bool EqualRect(int* a,int* b){return *a==*b;}
    void Layout(int bounds,bool visible,bool library){
      LAYOUT_CHANGE
      page_layout_=bounds;page_visible_=visible;page_library_=library;
    }
    PRIVATE_METHODS
    std::vector<int> input{1,2},accessibility{1,2};
    auto RecentTabsWidget(){return widget;}
    auto RecentTabsPage(){return page;}
    auto BrowserShortcutPage(){return blocked?nullptr:page;}
    auto HoldLibraryInput(){return input;}
    auto HoldRecentTabsAccessibility(){return accessibility;}
    void FocusAfterRecentTabs(std::shared_ptr<Page> p,content::WeakDocumentPtr document){
      assert(!blocked && p==page && document.frame==p->current && library_page_fade_.ready());++focused;
    }
  } page;
  PrivatePage* private_page_=&page;
  struct State {
    bool open=true;
    uint64_t generation=10;
    std::string policy_profile="private";
    DesktopDownloadIndex::LibrarySelection filter;
    State(){filter.query="prior";filter.SetKind("document");filter.media=true;}
    LibrarySection section=LibrarySection::kMedia;
    int limit=0,selected=1,preview=0,shell=0;
    std::vector<int> input,accessibility;
    std::shared_ptr<Page> page;
    content::WeakDocumentPtr document;
  } state;
  State* private_media_=&state;
  struct Close {
    uint64_t token;
    int owner,viewport;
    void* context;
    PrivateWindowKey key;
    std::shared_ptr<Widget> widget;
    std::shared_ptr<Page> page;
    std::function<void()> restore_focus;
  };
  using NativeMediaPageClose=Close;
  struct Panel {std::wstring query=L"local";std::optional<Close> page_close;bool bound=true;} native_private_media_;
  Panel& NativeMedia(bool){return native_private_media_;}
  struct {bool bound=false;} native_media_;
  bool pinned_library_closing_=false,pinned_library_=false,empty_focus=false;
  PinnedLibrarySource* closing_media_source_=nullptr;
  int host_=1;
  std::shared_ptr<Widget> renderer_;
  bool SamePinnedLibrarySource(const PinnedLibrarySource&){return false;}
  bool IsWorkspacePageAccessible(Page*){return false;}
  bool NativeMediaCurrent(bool){return NativePrivateMediaOpen() && current;}
  bool current=true,animation=true,accept=true,interrupt=false;
  int published=0,retired=0,selected=0;
  bool PrivateLibraryCurrent(bool=false)const{
    return current && (!state.open || state.section==LibrarySection::kMedia ||
      (state.page==page.page && (!page.page || state.document.frame==page.page->current)));
  }
  bool NativePrivateMediaOpen(){return native_private_media_.bound && state.open && state.section==LibrarySection::kMedia;}
  void* PrivateLibraryContext(){return this;}
  void* NativeMediaContext(bool){return this;}
  int NativeMediaOwner(bool){return private_key_.window;}
  bool NativeMediaPageClosing(bool){return native_private_media_.page_close.has_value();}
  void RetireNativeMedia(bool){++retired;}
  void SetNativeMediaModal(bool,bool blocked){page.blocked=blocked;state.input.clear();state.accessibility.clear();}
  void PublishNativeMedia(bool){++published;}
  void RefreshNativeMedia(bool){}
  std::vector<std::string> visible_types;
  std::wstring shown;
  void ShowPrivateMediaLibrary(){
    ++published;
    struct Row {std::string kind,name="local",host="fixture";int state=1;};
    std::vector<Row> all{{"image"},{"audio"},{"video"},{"document"},{"archive"},{"other"},
                         {"audio","unrelated"},{"video","local","fixture",0}};
    PRIVATE_TYPES
    visible_types.clear();
    for(const auto& row:all)visible_types.push_back(row.kind);
    PRIVATE_LABEL
    shown=kind;
  }
  std::optional<PinnedLibrarySource> CapturePinnedLibrarySource(){return {};}
  CAPTURE_LIBRARY
  CAPTURE_MEDIA
  std::function<void()> during_close;
  struct Bridge{
    WindowsWindow* w;
    bool select(int,void*,LibrarySection section,const wchar_t* query){
      ++w->selected;
      if(section==LibrarySection::kDownloads){
        assert(w->page.blocked && !w->state.input.empty() && !w->state.accessibility.empty());
        assert(std::wstring(query)==L"local");
      }
      if(w->interrupt)++w->state.generation;
      return w->accept;
    }
    bool close(int,void*,bool focus){
      if(w->NativePrivateMediaOpen() && w->NativeMediaPageCloseAction(true,true,11) && !w->animation)
        assert(w->End(11));
      assert(!focus || !w->page.page);
      w->empty_focus=focus && !w->native_private_media_.page_close;
      w->state.open=false;++w->state.generation;
      if(w->page.blocked)enabled=true;
      w->SetNativeMediaModal(true,false);
      if(w->during_close)w->during_close();
      return true;
    }
  } api{this};
  Bridge* pinned_library_api_=&api;
  SELECT
  REQUEST
  RESTORE
  bool CloseDrawer(DownloadLibraryAction action=DownloadLibraryAction::kClose) {
    CLOSE
    return false;
  }
  PAGE_ACTION
  bool End(uint64_t token) {return NativeMediaPageCloseAction(true,false,token);}
};
int main(){
  using Section=LibrarySection;
  {
    WindowsWindow w;
    w.SelectPrivateLibrarySection(Section::kSpaces);
    w.SelectPrivateLibrarySection(Section::kArchive);
    w.page.input.clear();w.SelectPrivateLibrarySection(Section::kDownloads);
    w.page.input={1,2};w.page.accessibility.pop_back();
    w.SelectPrivateLibrarySection(Section::kDownloads);
    assert(!w.selected && !w.retired && !w.page.blocked && w.NativePrivateMediaOpen());
    w.page.accessibility={1,2};
    w.SelectPrivateLibrarySection(Section::kDownloads);
    assert(w.page.blocked && w.state.page==w.page.page && w.state.document.frame==w.page.page->current);
    assert(w.state.filter.query=="local" && w.state.filter.kind=="document");
    w.state.filter.query="changed";w.SelectPrivateLibrarySection(Section::kMedia);
    assert(!w.page.blocked && w.state.input.empty() && w.state.accessibility.empty());
    assert(w.native_private_media_.query==L"changed" && w.published==2);
  }
  for(const std::string type:{"document","archive","other","audio"}){
    WindowsWindow w;
    w.SelectPrivateLibrarySection(Section::kDownloads);
    w.native_private_media_.bound=false;
    auto& f=w.state.filter;
    f.state=1;
    assert(f.SetKind(type));
    w.SelectPrivateLibrarySection(Section::kMedia);
    assert(w.page.blocked && !w.state.input.empty() && !w.state.accessibility.empty());
    assert(f.query=="local" && f.kind==type && f.media);
    if(type=="audio"){
      assert(w.visible_types==std::vector<std::string>{"audio"} && w.shown==L"audio");
    }else{
      assert(w.visible_types==std::vector<std::string>({"image","audio","video"}) && w.shown==L"all");
    }
    assert(f.SetKind("image"));
    w.SelectPrivateLibrarySection(Section::kDownloads);
    assert(!f.media && w.visible_types==std::vector<std::string>{type} && w.shown==base::UTF8ToWide(type));
    w.SelectPrivateLibrarySection(Section::kMedia);
    assert(f.media && w.visible_types==std::vector<std::string>{"image"} && w.shown==L"image");
  }
  for(bool interrupted:{false,true}){
    WindowsWindow w;w.accept=false;w.interrupt=interrupted;
    w.SelectPrivateLibrarySection(Section::kDownloads);
    assert(!w.published && w.state.open==interrupted && w.page.blocked==interrupted);
  }
  {
    WindowsWindow w;w.animation=false;
    assert(w.CloseDrawer() && w.page.focused==1 && !w.native_private_media_.page_close);
  }
  {
    WindowsWindow w;w.page.page.reset();
    assert(w.page.widget && w.CloseDrawer() && w.empty_focus);
    assert(!w.native_private_media_.page_close && !w.page.focused);
  }
  auto& task=base::SingleThreadTaskRunner::GetCurrentDefault()->task;
  // Sent WM_ACTIVATE does not pass through the queued input observer.
  // Leave and return during close, animation, the posted task or first frame.
  for(int phase=0;phase<5;++phase){
    WindowsWindow w;
    auto& page=w.page;
    page.library_page_fade_.waiting=true;
    const auto roundtrip=[&]{
      page.WatchPageFocus(1,WM_ACTIVATE,WA_INACTIVE,3,0,reinterpret_cast<DWORD_PTR>(&page));
      front=3;
      page.WatchPageFocus(1,WM_ACTIVATE,1,3,0,reinterpret_cast<DWORD_PTR>(&page));
      front=1;
      assert(!w.pinned_split_input_ && page.LibraryActivationEpoch()==1);
    };
    if(phase==0)w.during_close=roundtrip;
    if(phase==4)page.clipboard_activation_bound_=false;
    assert(w.CloseDrawer() && !task && !page.focused);
    if(phase==1)roundtrip();
    assert(w.End(11));
    if(phase==2)roundtrip();
    if(task){task();task={};}
    if(phase==3){assert(page.library_focus_after_presentation_);roundtrip();}
    assert(!page.library_focus_after_presentation_);
    page.library_page_fade_.waiting=false;
    page.PublishPage(page.widget.get());
    assert(!page.focused);
  }
  {
    WindowsWindow w;
    w.SelectPrivateLibrarySection(Section::kDownloads);
    Frame changed;
    w.page.page->current=&changed;
    assert(!w.CapturePrivateLibraryFocus());
    assert(w.CloseDrawer() && !w.page.focused && !w.empty_focus && !task);
  }
  // Releasing the disabled HWND is insufficient. A split can only name the
  // selected renderer after the compositor publishes its restored viewport.
  for(bool wait:{false,true})for(bool takeover:{false,true})for(int stale=0;stale<=18;++stale){
    WindowsWindow w;
    w.page.library_page_fade_.waiting=wait;
    Frame replaced;
    const auto interrupt=[&]{
      switch(stale){
      case 1: ++w.private_key_.epoch; break;
      case 2: ++w.state.generation; break;
      case 3: ++w.pinned_split_input_; break;
      case 4: w.state.open=true; break;
      case 5: w.state.policy_profile="new"; break;
      case 6: w.page.widget=std::make_shared<Widget>(); break;
      case 7: w.page.page=std::make_shared<Page>(); break;
      case 8: w.page.page->current=&replaced; break;
      case 9: w.page.page->pending=true; break;
      case 10: captured=true; break;
      case 11: front=3; break;
      case 12: parent=3; break;
      case 13: visible=false; break;
      case 14: enabled=false; break;
      case 15: quitting=true; break;
      case 16: w.current=false; break;
      case 17: w.page.widget->closed=true; break;
      case 18: w.page.widget->handle=9; break;
      }
    };
    if(takeover){
      w.SelectPrivateLibrarySection(Section::kDownloads);
      enabled=false;
      auto saved=w.CapturePrivateLibraryFocus();
      assert(saved && !saved->enabled && !w.CaptureNativeMediaFocus(true));
      if(!wait)w.during_close=interrupt;
      assert(w.CloseDrawer() && !w.empty_focus && !task && !w.native_private_media_.page_close);
      assert(!w.page.blocked && w.state.input.empty() && w.state.accessibility.empty());
    }else{
      assert(w.CloseDrawer() && !w.page.focused && !task);
      assert(!w.End(12) && !task);
      ++w.private_key_.epoch;assert(!w.End(11) && !task);--w.private_key_.epoch;
      assert(w.End(11) && !w.End(11) && !w.page.focused && task);
      if(!wait)interrupt();
      task();task={};
    }
    if(wait){
      assert(w.page.library_focus_after_presentation_ && !w.page.focused);
      w.page.PublishPage(w.page.widget.get());
      assert(w.page.library_focus_after_presentation_ && !w.page.focused);
      interrupt();
      w.page.library_page_fade_.waiting=false;
      w.page.PublishPage(w.page.widget.get());
      w.page.PublishPage(w.page.widget.get());
      assert(!w.page.library_focus_after_presentation_);
    }
    assert(w.page.focused==(stale==0));
    captured=quitting=false;visible=enabled=true;parent=front=1;
  }
  // An immediate WinUI close can still have a pending native frame. An
  // identical layout keeps the request. Interruptions must retire it.
  for(int change=0;change<=9;++change){
    WindowsWindow w;
    w.animation=false;
    auto& page=w.page;
    page.library_page_fade_.waiting=true;
    auto first=w.CapturePrivateLibraryFocus();
    assert(first && w.CloseDrawer() && !page.focused && !task);
    assert(page.library_focus_after_presentation_);
    page.Layout(1,true,false);
    assert(page.library_focus_after_presentation_);
    switch(change){
      case 1: page.Layout(2,true,false);break;
      case 2: page.Layout(1,false,false);break;
      case 3: page.Layout(1,false,true);break;
      case 4: page.SetRecentTabsPresented(true);page.SetRecentTabsPresented(false);break;
      case 5: page.CancelPageFocus();break;
      case 6: page.accepted=false;break;
      case 7: page.publishing=[&]{page.Layout(3,true,false);};break;
      case 8: page.publishing=[&]{++w.pinned_split_input_;};break;
      case 9: page.RejectPagePresentation();break;
    }
    page.library_page_fade_.waiting=false;
    page.PublishPage(page.widget.get());
    assert(!page.library_focus_after_presentation_);
    assert(page.library_page_fade_.rejected==(change==6 || change==9));
    page.accepted=true;page.publishing={};page.Layout(1,true,false);
    page.PublishPage(page.widget.get());
    assert(page.focused==(change==0));
  }
  {
    WindowsWindow w;
    assert(w.CloseDrawer() && w.End(11) && task);
    // A later close is already waiting before the old Media task runs.
    w.state.open=true;++w.state.generation;
    w.SelectPrivateLibrarySection(Section::kDownloads);
    w.page.library_page_fade_.waiting=true;
    assert(w.CloseDrawer() && w.page.library_focus_after_presentation_);
    task();task={};
    assert(!w.page.focused);
    w.page.library_page_fade_.waiting=false;
    w.page.PublishPage(w.page.widget.get());
    assert(w.page.focused==1);
  }
}
"""
        methods = (
            "std::optional<uint64_t> LibraryActivationEpoch(",
            "static LRESULT CALLBACK WatchPageFocus(",
            "void AfterLibraryPagePresentation(",
            "void CancelPageFocus(",
            "void SetRecentTabsPresented(",
            "void RejectPagePresentation(",
            "void PublishPage(",
        )
        source = source.replace("PRIVATE_METHODS", "\n".join(method(PRIVATE, signature) for signature in methods))
        source = source.replace("FILTERS", library_filters())
        show = method(NATIVE, "void ShowPrivateMediaLibrary(")
        start = show.index("const auto query =")
        source = source.replace("PRIVATE_TYPES", show[start : show.index("const bool more =", start)])
        source = source.replace(
            "PRIVATE_LABEL", show[show.rindex("const auto kind =") : show.index("const wchar_t* status =")]
        )
        source = source.replace("LAYOUT_CHANGE", method(PRIVATE, "if (!EqualRect(&page_layout_, &bounds)"))
        source = source.replace("SELECT", method(NATIVE, "void SelectPrivateLibrarySection("))
        source = source.replace(
            "CAPTURE_LIBRARY", method(MEDIA, "std::optional<PinnedLibrarySource> CapturePrivateLibraryFocus(")
        )
        source = source.replace(
            "CAPTURE_MEDIA", method(MEDIA, "std::optional<PinnedLibrarySource> CaptureNativeMediaFocus(")
        )
        source = source.replace("REQUEST", method(NATIVE, "void RequestPrivateLibraryFocus("))
        source = source.replace("RESTORE", method(NATIVE, "void RestorePrivateLibraryFocus("))
        actions = method(NATIVE, "bool RunPrivateDownloadLibrary(")
        source = source.replace("CLOSE", method(actions, "if (action == DownloadLibraryAction::kClose)"))
        page_close = method(MEDIA, "bool NativeMediaPageCloseAction(")
        source = source.replace("PAGE_ACTION", page_close)
        links_settings_test.LinksSettingsTests.compile_run(self, source)

    def test_escape_fallback_requires_unbound_regular_renderer_input(self):
        source = r"""
#include <cassert>
#include <memory>
struct HWND {
  int id;
  HWND(int value):id(value){}
  HWND(std::nullptr_t):id(0){}
  operator int()const{return id;}
};
constexpr int WM_KEYDOWN=1,VK_ESCAPE=27;
struct MSG {int message=WM_KEYDOWN,wParam=VK_ESCAPE,hwnd=20;long lParam=0;};
struct ShortcutRouteKey {HWND window;int scope=0;};
namespace windows {int modifiers=0;int ShortcutModifiers(){return modifiers;}}
int focus=20,front=1;
int GetFocus(){return focus;}
int GetForegroundWindow(){return front;}
int GetParent(int hwnd){return hwnd==10?1:0;}
bool IsChild(int hwnd,int child){return hwnd==10&&child==20;}
bool captured=false,recording=false,quitting=false;
bool GetCapture(){return captured;}
bool ShortcutRecording(){return recording;}
bool ApplicationQuitPending(){return quitting;}
namespace content {
struct WebContents {
  bool focused=true;
  bool ContainsOrIsFocusedWebContents(){return focused;}
};
}
namespace views {HWND HWNDForWidget(const int* widget){return *widget;}}
struct Owner {
  struct {
    std::shared_ptr<int> site=std::make_shared<int>(10);
    auto GetWeakPtr(){return site;}
    auto RecentTabsWidget(){return site;}
  } widget,*private_page_=&widget,*renderer_=&widget;
  struct Source{std::shared_ptr<content::WebContents> page=std::make_shared<content::WebContents>();};
  struct State {Source source;} state,*pinned_library_=&state;
  std::shared_ptr<content::WebContents> page=state.source.page;
  struct {bool preview=false,focus_return=false,privacy_preview=false;} native_media_;
  bool shortcut_regular_bound_=false,command_open_=false,pinned_recent_=false;
  bool shortcut_composing_=false,ime=false,stale=false,closed=false;
  int host_=1;
  auto ShortcutPage(ShortcutRouteKey)const{return page;}
  bool SamePinnedLibrarySource(const Source&)const{return !stale;}
  bool NativeMediaCurrent(bool)const{return !closed;}
  bool RecentTabsComposition(bool)const{return ime;}
  FOCUS
  DISMISS
};
int main(){
  Owner owner;MSG key;
  auto allowed=[&]{return owner.CanDismissLegacyMediaFromPage(key);};
  assert(allowed());
  for(bool* blocked:{&owner.shortcut_regular_bound_,&owner.command_open_,&owner.pinned_recent_,
       &owner.native_media_.preview,&owner.native_media_.focus_return,&owner.native_media_.privacy_preview,
       &owner.shortcut_composing_,&owner.ime,&owner.stale,&owner.closed,&captured,&recording,&quitting}){
    *blocked=true;assert(!allowed());*blocked=false;
  }
  key.lParam=1L<<30;assert(!allowed());key.lParam=0;
  windows::modifiers=1;assert(!allowed());windows::modifiers=0;
  key.hwnd=30;assert(!allowed());focus=30;assert(!allowed()); // Island or popup, not a renderer
  key.hwnd=focus=10;assert(allowed());
  front=2;assert(!allowed());front=1;
  owner.page->focused=false;assert(!allowed());
  owner.page=std::make_shared<content::WebContents>();assert(!allowed());
}
"""
        shortcut = (WINDOWS / "chromium/shortcut_native.h").read_text()
        source = source.replace("FOCUS", method(shortcut, "bool ShortcutPageHasFocus("))
        source = source.replace("DISMISS", method(MEDIA, "bool CanDismissLegacyMediaFromPage("))
        links_settings_test.LinksSettingsTests.compile_run(self, source)
