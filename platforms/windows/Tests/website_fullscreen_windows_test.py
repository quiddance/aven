"""Compile regular, private and Glance fullscreen routes against controlled WinUI peers.

Use the actual owner gates, viewport geometry and synchronous callbacks.
Presentation, real HWND clipping and keyboard focus still need guest tests.
"""

import unittest

import links_settings_test as peer


class WebsiteFullscreenWindowTests(unittest.TestCase):
    def test_route_admission_resize_restore_and_callback_retirement(self):
        ui = peer.ROOT / "platforms/windows/WinUI"
        private = (ui / "PrivateWindow.h").read_text()
        glance = (ui / "GlanceWindow.h").read_text().split("class PinnedGlanceWindow\n", 1)[1]
        layout = peer.method(private, "  void Layout() {")
        # Supply the ordinary sidebar/title bounds to the real publisher.
        layout = layout[: layout.index("    const auto dpi =")] + "    PublishPageBounds({320,48,1200,800},true); }"
        source = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <memory>
#include <string>
#include <vector>
using LONG=int;
using HWND=int;
enum {GW_OWNER};
struct RECT {
  int left,top,right,bottom;
  bool operator==(const RECT&)const=default;
};
RECT client{0,0,1200,800};
bool GetClientRect(HWND,RECT* value){*value=client;return true;}
bool EqualRect(const RECT* a,const RECT* b){return *a==*b;}
unsigned GetDpiForWindow(HWND){return 192;}
bool IsIconic(HWND){return false;}
bool IsWindowVisible(HWND){return true;}
HWND GetWindow(HWND,int){return 5;}
enum class WebsiteFullscreenEvent {kCheck,kEnter,kExit,kUpdate};
using Event=WebsiteFullscreenEvent;
struct WebsiteFullscreenDisplay { Event event; };
struct ShortcutRouteKey { int scope,parent,window,generation,context; };
struct PinnedGlanceKey {
  int parent,window,generation;
  bool operator==(const PinnedGlanceKey&)const=default;
};
struct Presentation {
  bool active=false;
  explicit operator bool()const{return active;}
  void Exit(){active=false;}
  void Resize(){}
  bool Show(ShortcutRouteKey,WebsiteFullscreenDisplay data,int,int,bool eligible){
    if(data.event==Event::kExit){active=false;return true;}
    if(data.event==Event::kUpdate)return active;
    if(data.event==Event::kEnter)active=eligible;
    return eligible;
  }
};
struct ToolTip{};
struct Popup {
  bool tooltip=false,idle=false;
  auto Child()const{return *this;}
  explicit operator bool()const{return true;}
  template<class T>bool try_as()const{return tooltip;}
};
namespace Media::VisualTreeHelper {
 std::vector<Popup> popups;
 auto& GetOpenPopupsForXamlRoot(int){return popups;}
}
struct Base {
  Presentation website_;
  bool close_queued_=false,application_quit_key_=false,dialog_=false,setting_region_=false;
  HWND region_site_=7;
  struct Window {int AppWindow(){return 9;}operator bool()const{return true;}} window_;
  RECT published{};
  void RestoreSiteRegion(){region_site_=0;}
  int titles=0;
};
namespace Microsoft::UI::Windowing {using AppWindow=int;}
struct Regular {
  Presentation website;
  bool sidebar_motion_=false,resizing_=false,application_quit_key_=false;
  int root_=1,drawer_width_=0;
  struct {bool revealed=false;bool sidebar_revealed(){return revealed;}}store_;
  struct {bool Swiping(){return false;}}spaces_;
  bool PageFocusAvailable(bool){return true;}
  bool SidebarEditorOpen(){return false;}
  REGULAR_METHODS
};
struct Private : Base,std::enable_shared_from_this<Private> {
  struct Key{int window=8,generation=3;bool operator==(const Key&)const=default;} key_;
  struct {int XamlRoot()const{return 1;}}root_;
  struct {int generation=0;}pinned_recent_;
  struct Split {
    bool OwnsIdlePopup(int owner,const Popup& popup){return owner==8&&popup.idle;}
  }split,*split_surface_=&split;
  struct Surface{
    bool open(){return false;}
    bool presented(){return false;}
    bool composing(){return false;}
    bool covers_page(){return false;}
    bool takeover(){return false;}
  }command,*command_=&command,*recent_=nullptr,*library_=nullptr,*page_actions_=nullptr;
  bool ready_=true,mounted_=true,native_page_presentation_=true,native_page_visible_=true;
  bool sidebar_motion_=false,quick_view_=false,find_open_=false,prompt_=false;
  bool pinned_=true,command_open_=false,retire=false;
  RECT native_page_bounds_{};
  int browsing_=3;
  bool CanUseTitleMenu()const{return true;}
  void UpdateTitleInputRegions(){++titles;}
  bool OwnsRecentOwner(int hwnd,int context){return hwnd==key_.window&&context==15;}
  void PresentPinnedPage(){assert(false);}
  struct Callbacks {
    struct Browser {
      Private* context;
      void layout(Private* owner,int x,int y,int width,int height,bool visible) {
        assert(visible);owner->published={x,y,x+width,y+height};
        owner->region_site_=7;
        if(owner->retire)owner->key_.generation++;
      }
    }browser;
  }callbacks_{{this}};
  PRIVATE_METHODS
};
struct Glance : Base,std::enable_shared_from_this<Glance> {
  bool editing_=false,composing_=false,interactive=true,retire=false;
  int chrome_=3;
  double header_height_=42;
  struct {int ActualHeight()const{return 18;}}status_;
  struct {void Resize(){}}page_backdrop_;
  struct State {
    Glance* host;
    PinnedGlanceKey key_{0,8,3};
    std::string status="notice";
    bool live()const{return true;}
    auto key()const{return key_;}
    void Layout(RECT rect,bool present){
      assert(present);host->published=rect;
      if(host->retire)++key_.generation;
    }
  } state_{this};
  bool Matches(int context,PinnedGlanceKey key)const{return context==15&&state_.key()==key;}
  bool PagePresented()const{return true;}
  bool CanInteract()const{return interactive;}
  void UpdateTitleMetrics(){}
  void UpdateTitleRegions(){++titles;}
  bool PresentPinnedPage(RECT bounds){return bounds==published;}
  GLANCE_METHODS
};
int main(){
  auto priv=std::make_shared<Private>();
  ShortcutRouteKey key{1,5,8,3,15};
  Regular regular;
  assert(regular.ShowWebsite(key,{Event::kCheck},1));
  // Ctrl+S can start between Chromium's check and native presentation.
  regular.sidebar_motion_=true;
  assert(!regular.ShowWebsite(key,{Event::kCheck},1));
  assert(!regular.ShowWebsite(key,{Event::kEnter},1)&&!regular.website);
  regular.sidebar_motion_=false;
  regular.store_.revealed=true;
  assert(!regular.ShowWebsite(key,{Event::kEnter},1));
  regular.store_.revealed=false;
  assert(regular.ShowWebsite(key,{Event::kEnter},1)&&regular.website);
  regular.sidebar_motion_=true;
  assert(regular.ShowWebsite(key,{Event::kExit},1)&&!regular.website);
  auto stale=key;++stale.generation;
  assert(!priv->ShowWebsite(stale,{Event::kCheck}));
  stale=key;stale.context=16;
  assert(!priv->ShowWebsite(stale,{Event::kCheck}));
  stale=key;stale.parent=0;
  assert(!priv->ShowWebsite(stale,{Event::kEnter}));
  assert(priv->ShowWebsite(key,{Event::kCheck})&&!priv->website_&&!priv->titles);
  priv->sidebar_motion_=true;
  assert(!priv->ShowWebsite(key,{Event::kCheck}));
  priv->sidebar_motion_=false;
  auto& popups=Media::VisualTreeHelper::popups;
  popups.push_back({false,true});
  assert(priv->ShowWebsite(key,{Event::kCheck}));
  popups.push_back({false});assert(!priv->ShowWebsite(key,{Event::kCheck}));
  popups.pop_back();
  assert(priv->ShowWebsite(key,{Event::kEnter})&&priv->published==client);
  popups.clear();
  priv->application_quit_key_=true;
  assert(priv->ShowWebsite(key,{Event::kExit})&&!priv->website_);
  assert(priv->titles==2&&priv->published.left==320&&priv->published.top==48);
  priv->application_quit_key_=false;
  assert(priv->ShowWebsite(key,{Event::kEnter}));
  priv->pinned_recent_.generation=4;
  priv->Layout();
  assert(!priv->website_&&!priv->ShowWebsite(key,{Event::kCheck}));
  priv->pinned_recent_.generation=0;
  priv->retire=true;
  assert(!priv->ShowWebsite(key,{Event::kEnter}));

  auto glance=std::make_shared<Glance>();
  key.scope=2;
  assert(!glance->ShowWebsite(key,{Event::kEnter}));
  key.parent=0;glance->editing_=true;
  assert(!glance->ShowWebsite(key,{Event::kEnter}));
  glance->editing_=false;glance->interactive=false;
  assert(!glance->ShowWebsite(key,{Event::kEnter}));
  glance->interactive=true;
  assert(glance->ShowWebsite(key,{Event::kEnter})&&glance->published==client);
  client={0,0,1680,1050};glance->Layout();
  assert(glance->published==client);
  glance->interactive=false;
  assert(glance->ShowWebsite(key,{Event::kUpdate}));
  assert(glance->ShowWebsite(key,{Event::kExit})&&!glance->website_);
  assert(glance->published.top==120&&glance->published.bottom==1050);
  glance->interactive=true;glance->retire=true;
  assert(!glance->ShowWebsite(key,{Event::kEnter}));
}
"""
        source = source.replace(
            "REGULAR_METHODS", peer.method((ui / "AvenView.h").read_text(), "  bool ShowWebsite(")
        )
        source = source.replace(
            "PRIVATE_METHODS",
            layout
            + "\n"
            + "\n".join(
                peer.method(private, marker)
                for marker in ("  bool ShowWebsite(", "  bool WebsiteAvailable(", "  void PublishPageBounds(")
            ),
        )
        source = source.replace(
            "GLANCE_METHODS",
            "\n".join(
                peer.method(glance, marker)
                for marker in ("  bool ShowWebsite(", "  bool Viewport(", "  void Layout() {")
            ),
        )
        peer.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
