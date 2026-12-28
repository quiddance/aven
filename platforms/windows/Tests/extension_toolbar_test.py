"""Exercise the Windows extension launcher with synthetic owners and no browser."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1]


class ExtensionToolbarTests(unittest.TestCase):
    def test_layout_reserves_launcher_and_drops_whole_pins(self):
        fixture = r"""
#include <cassert>
#include "platforms/windows/WinUI/ExtensionToolbarLayout.h"
using Layout = aven::winui::ExtensionToolbarLayout;
int main() {
  assert(!Layout::PinCapacity(-100,30));
  assert(!Layout::PinCapacity(120,0));
  assert(Layout::PinCapacity(500,30)==3);
  for (unsigned pins = 1; pins <= 3; ++pins) {
    double width = (pins+1)*30;
    assert(Layout::PinCapacity(width-.01,30)==pins-1);
    assert(Layout::PinCapacity(width,30)==pins);
    assert(Layout::PinCapacity(width+.01,30)==pins);
    for (int flags = 0; flags < 8; ++flags) {
      assert(Layout::ShowLauncher(false,flags&1,flags&2,flags&4));
      assert(Layout::ShowLauncher(true,flags&1,flags&2,flags&4)==bool(flags));
      assert(Layout::PinCapacity(width,30)==pins);
    }
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_empty_window_rechecks_selection_space_and_default_profile(self):
        source = (ROOT / "chromium/page_tools_native.h").read_text()
        owner = source[source.index("bool EmptyExtensionOwner(") : source.index("std::wstring ExtensionProfileName(")]
        fixture = r"""
#include <cassert>
#include <string>
struct Window {
  bool page=false, locked=false, profile_locked=false, command_open_=false;
  bool pinned_page_actions_bound_=true, pinned_library_=false, pinned_permission_=false, pinned_password_=false;
  bool active() const {return page;}
  bool HasRegularBrowsingContainer() const {return true;}
  bool ApplicationQuitPending() const {return false;}
  struct State {std::string selected_tab_id,space_id="Work";} state;
  State Sidebar() const {return state;}
  std::string profile="Main";
  std::string ActiveSpaceProfileID() const {return profile;}
  bool IsWorkspaceSpaceAccessible(const std::string&) const {return !locked;}
  bool IsWorkspaceProfileAccessible(const std::string&) const {return !profile_locked;}
  OWNER
};
int main() {
  Window w;
  auto allowed = [&]{ return w.EmptyExtensionOwner("Work","Main"); };
  assert(allowed());
  w.state.selected_tab_id="loading"; assert(!allowed()); w.state.selected_tab_id.clear();
  w.page=true; assert(!allowed()); w.page=false;
  w.state.space_id="Personal"; assert(!allowed()); w.state.space_id="Work";
  w.profile="Other"; assert(!allowed()); w.profile="Main";
  w.locked=true; assert(!allowed()); w.locked=false;
  w.profile_locked=true; assert(!allowed()); w.profile_locked=false;
  w.pinned_password_=true; assert(!allowed()); w.pinned_password_=false;
  w.command_open_=true; assert(!allowed()); w.command_open_=false;
  assert(allowed());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("OWNER", owner))

    def test_popup_closes_on_source_loss_and_moves_with_its_button(self):
        source = (ROOT / "chromium/page_tools.h").read_text()
        anchor = source[source.index("  bool Anchor(") : source.index("  bool Run(content::WebContents* page,")]
        fixture = r"""
#include <cassert>
#include <string>
using HWND=int;
struct POINT {int x=0,y=0;};
int GetDpiForWindow(int){return 144;}
bool ClientToScreen(int,POINT* p){*p={90,45};return true;}
bool ScreenToClient(int,POINT*){return true;}
int GetParent(int){return 1;}
int MulDiv(int n,int a,int b){return n*a/b;}
namespace content {struct WebContents {int GetNativeView(){return 1;}};}
namespace gfx {
struct Rect {
  int left,top,w,h;
  int x() const {return left;}
  int y() const {return top;}
  bool operator==(const Rect&) const =default;
};
}
namespace views {
struct Widget {
  static Widget* GetWidgetForNativeView(int){static Widget w;return &w;}
  gfx::Rect GetClientAreaBoundsInScreen(){return {110,90,500,400};}
};
}
struct Popup {
  content::WebContents page;
  content::WebContents* Source(const std::string& id){return id=="ext"?&page:nullptr;}
  bool closed=false;
  void Reset(){closed=true;}
  struct Delegate {
    gfx::Rect rect{};
    int updates=0;
    gfx::Rect GetAnchorRect(){return rect;}
    void SetAnchorRect(gfx::Rect r){rect=r;++updates;}
  } delegate;
  Delegate* delegate_=&delegate;
  ANCHOR
};
int main(){
  Popup popup;
  POINT pin{180,20};
  assert(!popup.Anchor(&popup.page,"stale",1,nullptr)); assert(!popup.closed);
  assert(popup.Anchor(&popup.page,"ext",1,&pin));
  assert(popup.delegate.rect.x()==230 && popup.delegate.rect.y()==80);
  assert(popup.Anchor(&popup.page,"ext",1,&pin)); assert(popup.delegate.updates==1);
  pin.x+=50; assert(popup.Anchor(&popup.page,"ext",1,&pin));
  assert(popup.delegate.rect.x()==280 && popup.delegate.updates==2);
  assert(!popup.Anchor(&popup.page,"ext",1,nullptr)); assert(popup.closed);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ANCHOR", anchor))

    def test_empty_private_owner_exposes_only_a_hint(self):
        source = (ROOT / "chromium/page_tools_native.h").read_text()
        read = source[source.index("bool ReadEmptyPrivateExtensions(") : source.index("void BindEmptyExtensions(")]
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <string>
enum class PageTool { kReadPins, kPin, kAdd, kExtensions, kRunExtension };
namespace tools {
struct Snapshot {
  struct State { bool private_page = false; } state;
  std::wstring status, profile;
  void Visit(void* sink, void (*visit)(void*, const Snapshot&)) const {visit(sink,*this);}
};
}
using PageToolVisitor=void (*)(void*, const tools::Snapshot&);
struct Owner {
  struct Session {uint64_t token=3; bool target=false;} private_toolbar_;
  bool empty=true;
  bool EmptyPrivateExtensionOwner() const {return empty;}
  READ
};
int main(){
  Owner w;
  int calls=0;
  auto visit=[](void* out,const tools::Snapshot& data) {
    ++*static_cast<int*>(out);
    assert(data.profile.empty() && data.state.private_page);
    assert(data.status==L"Open a tab to see extension actions.");
  };
  assert(w.ReadEmptyPrivateExtensions(3,PageTool::kReadPins,&calls,visit));
  for(auto command:{PageTool::kAdd,PageTool::kExtensions,PageTool::kRunExtension,PageTool::kPin})
    assert(!w.ReadEmptyPrivateExtensions(3,command,&calls,visit));
  assert(!w.ReadEmptyPrivateExtensions(2,PageTool::kReadPins,&calls,visit));
  w.private_toolbar_.target=true;
  assert(!w.ReadEmptyPrivateExtensions(3,PageTool::kReadPins,&calls,visit));
  w.private_toolbar_.target=false; w.empty=false;
  assert(!w.ReadEmptyPrivateExtensions(3,PageTool::kReadPins,&calls,visit));
  assert(calls==1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("READ", read))

    def test_manage_and_add_do_not_follow_owner_during_dismissal(self):
        source = (ROOT / "WinUI/ExtensionToolbar.h").read_text()
        register = source[source.index("void LauncherCommand(") : source.index("void RefreshLauncher()")]
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
enum class PageTool {kAdd, kExtensions};
struct Button {
  mutable std::function<void(int,int)> fire;
  void Click(std::function<void(int,int)> f) const {fire=f;}
};
struct Toolbar {
  std::shared_ptr<int> tool_life_ = std::make_shared<int>();
  struct Flyout {int hides=0; void Hide(){++hides;}} extension_menu_;
  std::function<void()> pending_extension_;
  uint64_t extension_owner_=0, menu_owner_=0, called=0;
  void InvokeExtension(uint64_t token,PageTool,const std::wstring&){called=token;}
  REGISTER
};
int main(){
  for(auto command:{PageTool::kExtensions,PageTool::kAdd}) {
    Toolbar t;
    Button b;
    t.LauncherCommand(b,command);
    t.menu_owner_=t.extension_owner_=1;
    t.extension_owner_=2;
    b.fire(0,0); assert(!t.pending_extension_);
    t.menu_owner_=0;
    b.fire(0,0); assert(!t.pending_extension_);
    t.menu_owner_=2;
    b.fire(0,0); assert(t.pending_extension_ && t.extension_menu_.hides==1);
    t.extension_owner_=3;
    t.pending_extension_(); assert(t.called==2);
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("REGISTER", register))

    def test_popup_returns_focus_only_to_the_current_invoker(self):
        source = (ROOT / "WinUI/ExtensionToolbar.h").read_text()
        follow = source[source.index("void FollowPopup()") : source.index("void InvokeExtension(")]
        fixture = r"""
#include <cassert>
#include <cmath>
#include <functional>
#include <memory>
#include <string>
using LONG=long;
struct ExtensionAnchor {struct {LONG x,y;} center; bool restore_focus;};
enum class Visibility {Visible};
enum class FocusState {Keyboard};
enum class PageTool {kExtensionAnchor};
int foreground=1,focused=0;
int GetForegroundWindow(){return foreground;}
struct Button {
  int id;
  Button(int id):id(id){}
  Button(std::nullptr_t):id(0){}
  explicit operator bool()const{return id!=0;}
  bool IsLoaded(){return true;}
  bool IsEnabled(){return true;}
  auto Visibility(){return ::Visibility::Visible;}
  double ActualWidth(){return 30;}
  double ActualHeight(){return 20;}
  Button TransformToVisual(std::nullptr_t){return *this;}
  struct Point {float X,Y;};
  Point TransformPoint(Point p){p.X+=id*100;return p;}
  void Focus(FocusState){focused=id;}
};
struct Toolbar {
  Button launcher_{1},anchor_{2},extension_pins_[1]={{3}};
  std::wstring popup_key_,pin_keys_[1]={L"key"};
  bool popup_from_pin_=false,popup_from_page_actions_=false;
  size_t extension_capacity_=1;
  std::shared_ptr<int> tool_life_=std::make_shared<int>(1);
  int extension_owner_=5, owner_=1;
  bool open_=false, menu_owner_=false, permission_token_=false, password_token_=false;
  std::function<bool()> can_use_extensions=[] {return true;};
  struct Binding {
    int owner=1,generation=5;
    std::function<bool(int,int,PageTool,const wchar_t*,bool,void*,void*)> perform;
  } toolbar_tools_;
  struct {void Start(){}} popup_timer_;
  void RevealLauncher(){}
  void ForgetPopup(){popup_key_.clear();}
  FOLLOW
};
int main(){
  Toolbar t;
  bool open=true,restore=false;
  long x=0;
  t.toolbar_tools_.perform=[&](int,int,PageTool,const wchar_t*,bool extended,void* sink,void*){
    assert(extended);
    if(!sink)return false;
    auto* anchor=static_cast<ExtensionAnchor*>(sink);
    x=anchor->center.x;
    anchor->restore_focus=restore;
    return open;
  };
  t.TrackPopup(L"key",true,false);
  assert(x==315 && !focused && !t.popup_key_.empty());
  open=false;restore=true;t.FollowPopup();
  assert(focused==3 && t.popup_key_.empty());
  focused=0;
  t.TrackPopup(L"key",false,true);assert(focused==2 && x==215);
  t.TrackPopup(L"key",false,false);assert(focused==1 && x==115);
  focused=0;restore=false;
  t.TrackPopup(L"key",false,false);assert(!focused);
  restore=true;foreground=2;
  t.TrackPopup(L"key",false,false);assert(!focused);
  foreground=1;t.permission_token_=true;
  t.TrackPopup(L"key",false,false);assert(!focused);
  t.permission_token_=false;t.extension_capacity_=0;
  t.TrackPopup(L"key",true,false);assert(!focused);
  t.can_use_extensions=[&]{++t.extension_owner_;return true;};
  t.TrackPopup(L"key",false,false);assert(!focused);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("FOLLOW", follow))
