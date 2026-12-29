"""Exercise the actual borrowed Page Actions snapshot across the Windows UI boundary."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1]


class PageToolTests(unittest.TestCase):
    def test_minimize_keeps_last_usable_playback_geometry(self):
        window = (ROOT / "WinUI/window.cpp").read_text()
        resize = window[window.index("  void Resize() {") : window.index("  void InitializeTitleBarRegions()")]
        fixture = r"""
#include <cassert>
struct RECT { int left,top,right,bottom; };
struct Shell {
  int hwnd_=1;
  bool iconic=false;
  bool IsIconic(int) { return iconic; }
  RECT client{0,0,900,640};
  bool GetClientRect(int,RECT* rect) { *rect=client; return true; }
  struct Site {
    explicit operator bool() const { return true; }
    void MoveAndResize(RECT) {}
    void MoveInZOrderAtBottom() {}
  } site_;
  struct Backdrop { void Resize() {} } backdrop_;
  double Scale() { return 1; }
  bool custom_title_bar_=true;
  struct Title {
    int LeftInset() const { return 0; }
    int RightInset() const { return 90; }
    int Height() const { return 36; }
  };
  Title Caption() const { return {}; }
  struct View {
    struct {
      bool active=false;
      explicit operator bool() const { return active; }
      void Exit() { active=false; }
    } website;
    int calls=0;
    void SetCaptionMetrics(double,double) {}
    void Resize(double width,double height,double) {
      assert(width>0 && height>0);
      ++calls;
    }
  } view;
  View* view_=&view;
  RESIZE
};
int main() {
  Shell window;
  window.Resize();
  window.iconic=true;
  window.view.website.active=true;
  window.Resize();
  assert(!window.view.website.active);
  window.Resize();
  window.client={};
  window.Resize();
  window.iconic=false;
  window.Resize();
  assert(window.view.calls==1);
  window.client={0,0,920,680};
  window.Resize();
  assert(window.view.calls==2);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("RESIZE", resize))

    def test_snapshot_owns_its_data(self):
        bridge = (ROOT / "chromium/page_actions_bridge.h").read_text()
        native = (ROOT / "chromium/page_tools.h").read_text()
        panel = (ROOT / "WinUI/PageTools.h").read_text()
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <string>
#include <vector>
#define AVEN_PAGE_TOOLS_BORROWED
BRIDGE
NATIVE
PANEL
int main() {
  Snapshot pins;
  pins.order_pins=true;
  pins.extensions={{L"a",L"A",L"",false,true,{}},{L"b",L"B",L"",false,true,{}},
                   {L"c",L"C",L"",false,true,{}}};
  pins.SelectPin(L"c"); pins.SelectPin(L"absent"); pins.SelectPin(L"b"); pins.SelectPin(L"c");
  assert(pins.pinned==2 && pins.extensions[0].key==L"c" && pins.extensions[1].key==L"b");
  assert(!pins.extensions[2].selected && pins.extensions[2].key==L"a");
  ToolModel model;
  {
    Snapshot source;
    source.host = L"example.test";
    source.state.ads = 8;
    source.state.trackers = 12;
    source.state.requests = 16;
    source.state.allow_ads = true;
    source.profile = L"Work";
    source.favicon = {1, 2};
    source.css = L"body{color:red}";
    source.cleanup.push_back({L"banner",L"Banner",L"Remove",true,true,{}});
    source.extensions.push_back({L"pin",L"Action",L"7",true,false,{3,4}});
    source.Visit(&model, ToolModel::Read);
    source.extensions.clear();
    source.favicon[0] = 9;
    source.host.clear();
  }
  assert(model.host == L"example.test" && model.profile == L"Work");
  assert(model.ads && !model.trackers && model.ads_count == 8 && model.tracker_count == 12);
  assert(model.request_count == 16);
  assert(model.favicon[0] == 1 && model.css == L"body{color:red}");
  assert(model.cleanup.size() == 1 && model.cleanup[0].selected && model.cleanup[0].icon.empty());
  assert(model.extensions.size() == 1 && model.extensions[0].detail == L"7");
  assert(!model.extensions[0].enabled && model.extensions[0].icon[1] == 4);
}
"""
        fixture = fixture.replace(
            "BRIDGE", bridge[bridge.index("struct PageToolChoice") : bridge.index("struct PageToolBinding")]
        )
        fixture = fixture.replace(
            "NATIVE", native[native.index("struct Choice") : native.index("inline bool Eligible")]
        )
        fixture = fixture.replace("PANEL", panel[panel.index("struct ToolChoice") : panel.index("enum class Section")])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_video_requires_one_live_renderer(self):
        native = (ROOT / "chromium/page_tools.h").read_text()
        selector = native[
            native.index("  std::optional<content::MediaPlayerId> Video()") : native.index(
                " private:", native.index("class Players final")
            )
        ]
        shared = (ROOT.parent / "desktop/chromium/sidebar_playback.h").read_text()
        selection = shared[shared.index("  enum class VideoScope") : shared.index("  bool CanToggle(")]
        eligibility = shared[shared.index("  static bool ContentFrame(") : shared.index("  Kind Classify(")]
        fixture = r"""
#include <cassert>
#include <compare>
#include <optional>
#include <set>
#include <vector>
#include <utility>
namespace content {
struct MediaPlayerId { int frame_routing_id; auto operator<=>(const MediaPlayerId&) const = default; };
struct RenderFrameHost {
  int id;
  bool IsActive() { return id > 0; }
  bool IsAdFrame() { return id == 5; }
  static RenderFrameHost* FromID(int id) {
    static RenderFrameHost frame{};
    frame.id = id;
    return id ? &frame : nullptr;
  }
};
struct WebContents {
  auto& GetLastCommittedURL() { return *this; }
  bool DomainIs(const char*) { return false; }
  bool IsMediaPlayerRemoteAvailable(MediaPlayerId id) { return id.frame_routing_id != 4; }
  bool HasActiveEffectivelyFullscreenVideo() {return false;}
  std::optional<MediaPlayerId> GetFullscreenVideoMediaPlayerId() {return std::nullopt;}
};
}
struct SidebarPlayers {
  using Id = content::MediaPlayerId;
  struct Info {bool has_video; bool has_audio = false;};
  std::vector<std::pair<Id,Info>> known_;
  std::set<Id> playing_, deliberate_, unmuted_;
  static auto* Observer(content::WebContents* page){return page;}
  SELECTION
  ELIGIBILITY
};
struct Observer {
  content::WebContents contents;
  auto* web_contents() { return &contents; }
  SidebarPlayers playback;
  SELECTOR
};
int main() {
  Observer page;
  auto& state = page.playback;
  assert(!page.Video());
  state.known_ = {{{1},{false}},{{-1},{true}},{{0},{true}},{{4},{true}}};
  state.playing_ = {{1},{-1},{0},{4},{5}};
  state.known_.push_back({{5},{true,true}});
  state.unmuted_ = state.playing_;
  assert(!page.Video());
  state.known_.push_back({{2},{true}});
  assert(!page.Video());
  state.playing_.insert({2});
  assert(!page.Video()); // Even explicit selection excludes muted players and ads.
  state.unmuted_.insert({2});
  assert(page.Video()->frame_routing_id == 2);
  assert(!state.Video(&page.contents)); // Silent autoplay needs an explicit Page Action.
  state.known_.push_back({{3},{true}});
  state.playing_.insert({3});
  state.unmuted_.insert({3});
  assert(!page.Video());
  state.known_.pop_back();
  assert(page.Video()->frame_routing_id == 2);
}
"""
        program = (
            fixture.replace("SELECTOR", selector).replace("SELECTION", selection).replace("ELIGIBILITY", eligibility)
        )
        links_settings_test.LinksSettingsTests.compile_run(self, program)

    def test_streaming_read_requires_a_recognized_core_result(self):
        native = (ROOT / "chromium/page_tools_native.h").read_text()
        start = native.index("    case PageTool::kReadStreaming: {")
        branch = native[start : native.index("    case PageTool::kRead:", start)]
        fixture = r"""
#include <cassert>
#include <optional>
#include <string>
#include "platforms/desktop/prototype/profile_settings_core_bridge.h"
enum class PageTool { kReadStreaming };
struct Core { void* workspace; };
int code = 0;
bool loaded = false;
std::optional<Core> GetProfileSettingsCore() { return Core{&code}; }
bool GetModuleHandleW(const wchar_t*) { return loaded; }
std::string SidebarPageTabID(int page) { assert(page == 7); return "tab"; }
auto GetProcAddress(bool, const std::string& symbol) {
  assert(symbol == "aven_core_streaming_page_status");
  return +[](void* workspace, const char* space, const char* tab,
             const char* profile, const char* address, int32_t priv) {
    assert(workspace == &code && !priv);
    assert(std::string(space) == "space" && std::string(tab) == "tab");
    assert(std::string(profile) == "mapped" && std::string(address) == "https://example.test/");
    return code;
  };
}
struct Snapshot {
  std::wstring status;
  void Visit(std::wstring* sink, bool) { *sink = status; }
};
bool Read(std::wstring* sink, bool visitor = true) {
  std::string space = "space", profile_id = "mapped";
  int page = 7;
  bool priv = false;
  struct URL { std::string spec() const { return "https://example.test/"; } } url;
  Snapshot data;
  switch (PageTool::kReadStreaming) {
BRANCH
  }
}
int main() {
  std::wstring detail;
  assert(!Read(&detail));
  loaded = true;
  for (int value : {int(AVEN_STREAMING_HIDDEN), 77}) {
    code = value;
    assert(!Read(&detail) && detail.empty());
  }
  code = AVEN_STREAMING_STANDARD;
  assert(!Read(&detail, false) && detail.empty());
  assert(Read(&detail) && detail.find(L"Widevine") != std::wstring::npos);
  assert(detail.find(L"candidate") == std::wstring::npos);
  code = AVEN_STREAMING_LISTED;
  assert(Read(&detail) && detail.find(L"candidate") != std::wstring::npos);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("BRANCH", branch))

    def test_session_rechecks_after_ui_callbacks(self):
        native = (ROOT / "chromium/page_tools_native.h").read_text()
        session = native[native.index("struct ToolSession") : native.index("std::unique_ptr<tools::ActionUpdates>")]
        retire = native[
            native.index("bool RetireReaderForExtension(") : native.index("tools::PictureTarget regular_picture_")
        ]
        begin = native.index("  auto weak = weak_factory_", native.index("bool PerformPageTool("))
        guards = native[begin : native.index("  auto* page = current->page.get();", begin)]
        pin_start = native.index("    if (command == PageTool::kToolbarExtension) {", begin)
        pin_action = native[pin_start : native.index("\n  }", pin_start)]
        dismiss_start = native.index("      if (command != PageTool::kPicture && in_reader")
        dismiss = native[dismiss_start : native.index("      switch (command)", dismiss_start)]
        fixture = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <cstdint>
enum class PageTool { kRead, kReadAppearance, kReadStreaming, kReadPins, kToolbarExtension, kCSS,
                      kRunExtension, kPicture, kPin, kExtensionAnchor, kAdd, kExtensions };
using HWND=int;
struct PinnedPageActionTarget {
  int document;
  struct {int get()const{return 1;} explicit operator bool()const{return true;}} page;
  PinnedPageActionTarget(int id):document(id){}
};
struct Window {
  SESSION
  struct { bool GetWeakPtr(){return true;} } weak_factory_;
  bool pinned_password_=false, pinned_permission_=false;
  bool ApplicationQuitPending() { return false; }
  std::optional<PinnedPageActionTarget> page{1}, pinned_page_action_target_{1}, private_page_action_target_{2};
  std::string profile="mapped";
  const std::string* ProfileID(int){return &profile;}
  auto CurrentPinnedPanelTarget(){return page;}
  auto CurrentPrivatePageActionTarget(){return std::optional<PinnedPageActionTarget>{2};}
  bool SamePinnedPageActionTarget(PinnedPageActionTarget a,PinnedPageActionTarget b){return a.document==b.document;}
  struct {std::string space_id="work";} sidebar;
  auto Sidebar(){return sidebar;}
  int host_=1, foreground=1;
  int GetForegroundWindow(){return foreground;}
  struct {int window=2;} private_key_;
  struct {void* get(){return nullptr;}} private_tab_context_;
  void* PresentationContext(){return nullptr;}
  std::function<bool(int)> can_use_page_history_=[](int){return true;};
  struct Actions {std::function<bool(int,void*)> can_act=[](int,void*) {return true;};};
  Actions actions;
  Actions* pinned_page_actions_=&actions;
  bool pinned_page_actions_bound_=true;
  struct Reader {int document=1;bool showing=true;};
  std::shared_ptr<Reader> reader_, private_reader_;
  bool MatchesReader(PinnedPageActionTarget target){return reader_ && reader_->document==target.document;}
  int exits=0;
  std::function<void()> on_exit=[]{};
  void ExitReader(bool focus){assert(!focus); ++exits; reader_->showing=false; on_exit();}
  int after_close=1;
  void ClosePinnedPageActions(bool focus){
    assert(!focus); pinned_page_action_target_.reset(); foreground=after_close;
  }
  bool RetirePanelReader(PinnedPageActionTarget target, bool priv){
    assert(priv && target.document==2);
    ++exits;
    return false;
  }
  void ClosePrivatePageActions(bool){assert(false);}
  RETIRE
  struct Item {int key=1; bool selected=true,enabled=true;};
  struct {Item extensions[1];} data;
  struct {int runs=0; bool Run(int,int){++runs;return true;}} extension_panel_;
  bool RunExtension(int page,int text,bool priv,const std::string& space,const std::string& id){
    if(priv) return space.empty() && id.empty();
    assert(space==sidebar.space_id && id==profile);
    return extension_panel_.Run(page,text);
  }
  bool Admit(uint64_t token,PageTool command){
GUARDS
  const int value=1, text=1;
PIN_ACTION
    if(command==PageTool::kRunExtension){
DISMISS
      return extension_panel_.Run(current->page.get(),text);
    }
    return true;
  }
};
int main(){
  Window w;
  w.regular_tools_={4,1,"work","mapped"}; w.private_tools_={5,2,"",""}; w.toolbar_tools_={6,1,"work","mapped"};
  assert(!w.Admit(5,PageTool::kRunExtension));
  assert(w.exits==1);
  w.exits=0;
  w.pinned_page_action_target_.reset();
  assert(w.Admit(4,PageTool::kReadAppearance));
  assert(w.Admit(4,PageTool::kReadStreaming));
  assert(!w.Admit(3,PageTool::kReadStreaming));
  assert(!w.Admit(5,PageTool::kReadStreaming));
  w.reader_=std::make_shared<Window::Reader>();
  assert(!w.Admit(4,PageTool::kReadStreaming));
  w.reader_.reset();
  w.pinned_permission_=true;
  assert(!w.Admit(4,PageTool::kReadStreaming));
  w.pinned_permission_=false;
  assert(!w.Admit(6,PageTool::kReadStreaming));
  assert(!w.Admit(3,PageTool::kReadAppearance));
  assert(!w.Admit(6,PageTool::kReadAppearance));
  assert(!w.Admit(4,PageTool::kCSS));
  w.pinned_page_action_target_=1;
  assert(w.Admit(4,PageTool::kCSS));
  assert(!w.Admit(3,PageTool::kCSS));
  assert(!w.Admit(6,PageTool::kCSS));
  assert(!w.Admit(4,PageTool::kToolbarExtension));
  assert(!w.Admit(5,PageTool::kReadPins));
  w.private_toolbar_={7,2,"",""};
  assert(w.Admit(7,PageTool::kReadPins));
  assert(!w.Admit(7,PageTool::kExtensions));
  assert(!w.Admit(7,PageTool::kAdd));
  assert(!w.Admit(7,PageTool::kCSS));
  assert(!w.Admit(7,PageTool::kPin));
  assert(!w.Admit(7,PageTool::kRunExtension));
  w.private_page_action_target_.reset();
  w.foreground=2;
  assert(w.Admit(7,PageTool::kPin));
  assert(w.Admit(7,PageTool::kToolbarExtension));
  w.private_reader_=std::make_shared<Window::Reader>();
  assert(!w.Admit(7,PageTool::kToolbarExtension));
  w.private_reader_.reset(); w.foreground=1;
  assert(!w.Admit(6,PageTool::kExtensions));
  assert(!w.Admit(6,PageTool::kToolbarExtension));
  w.pinned_password_=true; assert(!w.Admit(4,PageTool::kCSS)); w.pinned_password_=false;
  w.pinned_permission_=true; assert(!w.Admit(4,PageTool::kCSS)); w.pinned_permission_=false;
  w.actions.can_act=[&](int,void*) {w.profile="default";return true;};
  assert(!w.Admit(4,PageTool::kCSS));
  assert(!w.Admit(6,PageTool::kReadPins));
  w.profile="mapped";
  w.actions.can_act=[&](int,void*) {w.sidebar.space_id="other";return true;};
  assert(!w.Admit(4,PageTool::kCSS));
  w.sidebar.space_id="work";
  w.actions.can_act=[&](int,void*) {w.page=9;return true;};
  assert(!w.Admit(4,PageTool::kCSS));
  w.page=1;
  w.actions.can_act=[&](int,void*) {w.regular_tools_.token=9;return true;};
  assert(!w.Admit(4,PageTool::kCSS));
  w.pinned_page_action_target_.reset();
  assert(w.Admit(6,PageTool::kAdd));
  assert(w.Admit(6,PageTool::kExtensions));
  assert(w.Admit(6,PageTool::kPin));
  assert(w.Admit(6,PageTool::kToolbarExtension));
  w.can_use_page_history_=[&](int){w.page.reset();return true;};
  assert(!w.Admit(6,PageTool::kToolbarExtension));
  w.page=1;
  w.can_use_page_history_=[&](int){return !w.reader_->showing;};
  w.reader_=std::make_shared<Window::Reader>();
  w.data.extensions[0].selected=false;
  assert(!w.Admit(6,PageTool::kToolbarExtension)); assert(w.exits==0);
  w.data.extensions[0].selected=true; w.data.extensions[0].enabled=false;
  assert(!w.Admit(6,PageTool::kToolbarExtension)); assert(w.exits==0);
  w.data.extensions[0].enabled=true;
  assert(!w.RetireReaderForExtension(1,true,7,1));
  assert(!w.RetireReaderForExtension(1,true,6,2));
  assert(!w.RetireReaderForExtension(2,true,6,1));
  assert(w.exits==0 && w.Admit(6,PageTool::kToolbarExtension) && w.exits==1);
  assert(w.extension_panel_.runs==2);
  w.reader_->showing=true; w.on_exit=[&]{w.foreground=2;};
  assert(!w.RetireReaderForExtension(1,true,6,1)); w.foreground=1;
  w.reader_->showing=true; w.on_exit=[&]{w.toolbar_tools_.token++;};
  assert(!w.RetireReaderForExtension(1,true,6,1)); w.toolbar_tools_.token=6;
  w.reader_->showing=true; w.on_exit=[&]{w.reader_=std::make_shared<Window::Reader>();};
  assert(!w.RetireReaderForExtension(1,true,6,1));
  w.on_exit=[&]{w.page=2;}; assert(!w.RetireReaderForExtension(1,true,6,1)); w.page=1;
  w.on_exit=[]{}; w.reader_->showing=true;
  w.pinned_page_action_target_=1; w.regular_tools_.token=4;
  // Foreground 2 is this panel's own popup. Foreground 3 belongs elsewhere.
  w.actions.can_act=[&](int owner,void*){return owner==1 && w.foreground==2;};
  w.foreground=3;
  assert(!w.Admit(4,PageTool::kRunExtension)); assert(w.reader_->showing);
  w.foreground=2;
  assert(w.Admit(4,PageTool::kRunExtension)); assert(!w.reader_->showing);
  assert(w.extension_panel_.runs==3 && w.foreground==w.host_);
  w.reader_->showing=true; w.pinned_page_action_target_=1;
  w.foreground=2; w.on_exit=[&]{w.foreground=3;};
  assert(!w.Admit(4,PageTool::kRunExtension)); assert(w.extension_panel_.runs==3);
  w.reader_->showing=true; w.on_exit=[]{}; w.foreground=2; w.after_close=3;
  assert(!w.Admit(4,PageTool::kRunExtension)); assert(w.extension_panel_.runs==3);
  w.reader_->showing=true; w.pinned_page_action_target_=1;
  w.actions.can_act=[&](int,void*){w.pinned_page_action_target_.reset();return true;};
  assert(!w.RetireReaderForExtension(1,false,4,1));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            fixture.replace("SESSION", session)
            .replace("RETIRE", retire)
            .replace("GUARDS", guards)
            .replace("PIN_ACTION", pin_action)
            .replace("DISMISS", dismiss),
        )

    def test_extension_consent_follows_document_and_space(self):
        native = (ROOT / "chromium/page_tools_native.h").read_text()
        start = native.index("bool Current(bool popup_active", native.index("struct Decision"))
        guard = native[start : native.index("\n    };", start)]
        fixture = r"""
#include <cassert>
#include <string>
#include <memory>
#include <optional>
namespace extensions {
struct Extension { int id()const{return 1;} };
struct ExtensionRegistry {
  const Extension* enabled=nullptr;
  static ExtensionRegistry* Get(int){static ExtensionRegistry instance;return &instance;}
  ExtensionRegistry& enabled_extensions(){return *this;}
  const Extension* GetByID(int){return enabled;}
};
}
struct Page {
  int frame=1;
  int* native=nullptr;
  bool pending=false;
  int GetPrimaryMainFrame(){return frame;}
  int* GetTopLevelNativeWindow(){return native;}
  Page& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
  int GetBrowserContext(){return 1;}
};
struct Target { std::shared_ptr<Page> page; int frame=1; };
bool SamePinnedPageActionTarget(const Target& a,const Target& b){
  return a.page==b.page && a.frame==b.frame && !b.page->pending;
}
int foreground=1;
int GetForegroundWindow(){return foreground;}
struct Window {
  int host_=1;
  bool pinned_permission_=false, pinned_password_=false, pinned_page_action_target_=false;
  struct {int id(){return 0;}} web_prompt_;
  bool (*can_use_page_history_)(int)=[](int){return true;};
  std::optional<Target> current;
  auto CurrentPinnedPanelTarget(){return current;}
  struct {std::string space_id="work";} sidebar;
  auto Sidebar(){return sidebar;}
  struct {
    Page* popup=nullptr;
    Page* ConsentParent(const extensions::Extension*){return popup;}
    bool ActiveFor(Page*){return popup && foreground==2;}
  } extension_panel_;
  decltype(extension_panel_)* extension_dock_=nullptr;
};
bool ApplicationQuitPending(){return false;}
struct Decision {
  std::shared_ptr<Window> owner=std::make_shared<Window>();
  Target source{std::make_shared<Page>()};
  std::shared_ptr<Page> parent=source.page;
  std::shared_ptr<int> native_parent=std::make_shared<int>(42);
  std::shared_ptr<extensions::Extension> requester;
  std::string space="work";
  struct {int AsRenderFrameHostIfValid()const{return 1;}} document;
  GUARD
};
int main(){
  Decision d;
  d.owner->current=d.source;
  d.parent->native=d.native_parent.get();
  assert(d.Current());
  d.parent->frame=2; assert(!d.Current()); d.parent->frame=1;
  d.parent->native=nullptr; assert(!d.Current()); d.parent->native=d.native_parent.get();
  foreground=3; assert(!d.Current()); foreground=1;
  d.owner->sidebar.space_id="personal"; assert(!d.Current()); d.owner->sidebar.space_id="work";
  d.owner->pinned_permission_=true; assert(!d.Current()); d.owner->pinned_permission_=false;
  d.owner->pinned_page_action_target_=true; assert(!d.Current()); d.owner->pinned_page_action_target_=false;
  d.owner->can_use_page_history_=[](int){return false;}; assert(!d.Current());
  d.owner->can_use_page_history_=[](int){return true;};
  d.requester=std::make_shared<extensions::Extension>();
  auto* registry=extensions::ExtensionRegistry::Get(1);
  assert(!d.Current()); registry->enabled=d.requester.get(); assert(d.Current());
  d.parent=std::make_shared<Page>(); d.parent->native=d.native_parent.get();
  assert(!d.Current());
  decltype(d.owner->extension_panel_) dock{d.parent.get()};
  d.owner->extension_dock_=&dock;
  assert(d.Current());
  dock.popup=d.source.page.get();assert(!d.Current());
  d.owner->extension_dock_=nullptr;assert(!d.Current());
  d.owner->extension_panel_.popup=d.parent.get(); assert(d.Current());
  assert(!d.Current(true)); foreground=2; assert(d.Current(true)); assert(!d.Current());
  d.parent->pending=true; assert(!d.Current(true)); d.parent->pending=false;
  d.source.page->pending=true; assert(!d.Current(true)); d.source.page->pending=false;
  extensions::Extension replacement;
  registry->enabled=&replacement; assert(!d.Current(true));
  registry->enabled=nullptr; assert(!d.Current(true)); registry->enabled=d.requester.get();
  d.owner->current.reset(); assert(!d.Current(true));
  d.owner.reset(); assert(!d.Current());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("GUARD", guard))
