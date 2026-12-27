"""Check Windows popup and side panel ownership and post-install routing with controlled peers."""

import unittest
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[1] / "chromium"


class ExtensionRouteTests(unittest.TestCase):
    def test_prompt_reply_checks_profile_before_parent(self):
        patch = (ROOT / "extension_routes.patch").read_text()
        added = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
        start = added.index("auto result = Result::USER_CANCELED;")
        end = added.index("if (result == Result::ACCEPTED", start)
        fixture = r"""
#include <cassert>
enum class Result { USER_CANCELED, ABORTED, ACCEPTED, ACCEPTED_WITH_WITHHELD_PERMISSIONS };
struct Parent {
  bool gone;
  bool WasParentDestroyed() const { return gone; }
};
Result reply(bool profile, Parent* params, bool accepted, bool withhold, bool grant_hosts) {
  DECISION
  return result;
}
int main() {
  Parent parent{true};
  assert(reply(false, nullptr, true, false, false) == Result::ABORTED);
  assert(reply(true, &parent, true, false, false) == Result::ABORTED);
  parent.gone = false;
  assert(reply(true, &parent, false, false, false) == Result::USER_CANCELED);
  assert(reply(true, &parent, true, true, false) == Result::ACCEPTED_WITH_WITHHELD_PERMISSIONS);
  assert(reply(true, &parent, true, true, true) == Result::ACCEPTED);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("DECISION", added[start:end]))

    def test_panel_viewport_clamps_and_remembers_each_orientation(self):
        native = (ROOT / "extension_dock.h").read_text()
        sizing = native[native.index("  bool Stacked()") : native.index("  bool CurrentResource()")]
        layout = native[native.index("  if (host_ && !closing_) {", native.index("void ExtensionDock::Layout")) :]
        layout = layout[: layout.index("    gfx::Rect panel = page;")]
        fixture = r"""
#include <algorithm>
#include <cassert>
struct Dock {
  int w=900,h=700,side_=340,bottom_=280;
  bool host_=true,closing_=false;
  int width() const {return w;}
  int height() const {return h;}
  void InvalidateLayout() {}
  SIZING
  int reserved() const {
    LAYOUT
      return grip + length;
    }
    return 0;
  }
};
int main() {
  Dock dock;
  assert(!dock.Stacked() && dock.reserved()==346);
  dock.Resize(500);
  dock.w=560;
  assert(!dock.Stacked() && dock.reserved()==266);
  dock.w=559;
  assert(dock.Stacked() && dock.reserved()==286);
  dock.Resize(180);
  assert(dock.reserved()==226);
  dock.h=199;
  assert(dock.reserved()==0);
  dock.w=1100;
  assert(dock.reserved()==506);
  dock.Resize(900);
  assert(dock.reserved()==606);
  dock.closing_=true;
  assert(dock.reserved()==0);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("SIZING", sizing).replace("LAYOUT", layout)
        )

    def test_panel_cold_unload_and_fullscreen(self):
        source = (ROOT / "extension_dock.h").read_text()
        handlers = source[
            source.index("inline void ExtensionDock::OnSidePanelServiceShutdown") : source.index(
                "inline void ExtensionDock::WebContentsDestroyed"
            )
        ]
        fixture = r"""
#include <cassert>
namespace content { struct BrowserContext {}; }
namespace extensions {
struct ExtensionRegistry {};
struct Extension {int value; int id()const{return value;}};
enum UnloadedExtensionReason { disabled };
}
struct ExtensionDock {
  int id_=1;
  bool closing=false,host=true;
  void Close(bool focus){assert(!focus);closing=true;}
  void Clear(){host=false;}
  void OnSidePanelServiceShutdown();
  void OnExtensionUnloaded(content::BrowserContext*,const extensions::Extension*,extensions::UnloadedExtensionReason);
  void OnShutdown(extensions::ExtensionRegistry*);
  void DidToggleFullscreenModeForTab(bool,bool);
};
HANDLERS
int main() {
  ExtensionDock live,opening,service,registry;
  extensions::Extension current{1},other{2};
  live.OnExtensionUnloaded(nullptr,&other,extensions::disabled);
  assert(live.host && !live.closing);
  live.DidToggleFullscreenModeForTab(true,false);
  assert(live.closing);
  live.OnExtensionUnloaded(nullptr,&current,extensions::disabled);
  opening.OnExtensionUnloaded(nullptr,&current,extensions::disabled);
  service.OnSidePanelServiceShutdown();
  registry.OnShutdown(nullptr);
  assert(!live.host && !opening.host && !service.host && !registry.host);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("HANDLERS", handlers))

    def test_delayed_panel_prompt_cannot_grant_to_a_replacement(self):
        patch = (ROOT / "extension_routes.patch").read_text()
        added = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
        start = added.index("          auto* frame = source.AsRenderFrameHostIfValid();")
        end = added.index("        },", start)
        fixture = r"""
#include <cassert>
#include <utility>
struct Frame {bool active;bool IsActive(){return active;}};
struct Document {Frame* original; Frame* AsRenderFrameHostIfValid(){return original;}};
struct ExtensionInstallPromptClient {
  enum class Result { ACCEPTED, ABORTED };
  using DoneCallbackPayload = Result;
};
using Result=ExtensionInstallPromptClient::Result;
struct Reply {
  int count=0;Result value=Result::ABORTED;
  void Run(Result answer){++count;value=answer;}
};
void deliver(Document source,Reply& reply,Result result){
  RESOLVE
}
int main(){
  Frame frame{true};
  Reply granted,removed,inactive;
  deliver({&frame},granted,Result::ACCEPTED);
  deliver({nullptr},removed,Result::ACCEPTED);
  frame.active=false;
  deliver({&frame},inactive,Result::ACCEPTED);
  assert(granted.count==1 && granted.value==Result::ACCEPTED);
  assert(removed.count==1 && removed.value==Result::ABORTED);
  assert(inactive.count==1 && inactive.value==Result::ABORTED);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("RESOLVE", added[start:end]))

    def test_popup_and_profile_admission(self):
        source = (ROOT / "page_tools_native.h").read_text()
        selector = source[
            source.index("static content::WebContents* ExtensionSource") : source.index(
                "static void ExtensionInstalled"
            )
        ]
        fixture = r"""
#include <cassert>
#include <string>
#include <map>
namespace content {
struct BrowserContext {
  bool priv = false;
  bool IsOffTheRecord() { return priv; }
};
struct WebContents {
  BrowserContext* profile;
  BrowserContext* GetBrowserContext() {return profile;}
};
}
namespace extensions {
struct ExtensionRegistry {
  static ExtensionRegistry* Get(content::BrowserContext*) {static ExtensionRegistry reg;return &reg;}
  ExtensionRegistry& enabled_extensions() {return *this;}
  bool Contains(const std::string& id) {return id == "enabled";}
};
}
int foreground = 0;
int GetForegroundWindow() {return foreground;}
struct Popup {
  content::WebContents* popup = nullptr;
  content::WebContents* source = nullptr;
  bool Owns(content::WebContents* sender) {return sender==popup;}
  content::WebContents* Source(const std::string&) {return source;}
};
struct Dock : Popup {
  content::WebContents* Source(content::WebContents* sender, const std::string&) {
    return Owns(sender) ? source : nullptr;
  }
};
struct Owner {
  Dock* extension_dock_ = nullptr;
  int host_ = 1;
  bool pinned_permission_ = false, pinned_password_ = false, accessible=true;
  content::WebContents* page = nullptr;
  Popup extension_panel_;
  content::WebContents* active(){return page;}
  bool IsWorkspacePageAccessible(content::WebContents*){return accessible;}
};
std::map<int,Owner*> owners;
auto& LegacyCallbacks(){return owners;}
SELECTOR
int main(){
  content::BrowserContext a,b;
  content::WebContents page{&a},popup{&a},other{&a},foreign{&b};
  Owner owner;
  owner.page=&page;
  owner.extension_panel_={&popup,&page};
  owners[1]=&owner;
  assert(ExtensionSource(&popup,&a,"enabled")==&page);
  assert(!ExtensionSource(&other,&a,"enabled"));
  Dock dock{{&other,&page}};
  owner.extension_dock_=&dock;
  assert(ExtensionSource(&other,&a,"enabled")==&page);
  assert(!ExtensionSource(&other,&b,"enabled"));
  assert(!ExtensionSource(&other,&a,"disabled"));
  dock.source=&foreign;
  assert(!ExtensionSource(&other,&a,"enabled"));
  assert(!ExtensionSource(&popup,&a,"disabled"));
  assert(!ExtensionSource(&popup,&b,"enabled"));
  owner.page=&other;
  assert(!ExtensionSource(&popup,&a,"enabled"));
  owner.page=&page;
  owner.accessible=false;
  assert(!ExtensionSource(&popup,&a,"enabled"));
  owner.accessible=true;
  assert(!ExtensionSource(nullptr,&a,"enabled"));
  foreground=1;
  assert(ExtensionSource(nullptr,&a,"enabled")==&page);
  assert(!ExtensionSource(&foreign,&a,"enabled"));
  a.priv=true;
  assert(!ExtensionSource(&popup,&a,"enabled"));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("SELECTOR", selector))

    def test_install_does_not_create_a_chromium_browser(self):
        patch = (ROOT / "extension_routes.patch").read_text()
        added = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
        hook = added[added.index("  if (aven::extension_routes.installed)") :]
        hook = hook[: hook.index("#endif")]
        fixture = r"""
#include <cassert>
#include <string>
struct Profile {Profile* GetOriginalProfile() {return this;}} original;
Profile* profile(){return &original;}
struct Extension {std::string name(){return "Sample";}} value;
int notified = 0, browsers = 0;
namespace aven {
struct Routes {void (*installed)(Profile*,const std::string&) = nullptr;} extension_routes;
}
void Success(Extension* extension){
HOOK
  ++browsers;
}
int main(){
  Success(&value);
  assert(browsers==1 && notified==0);
  aven::extension_routes.installed=[](Profile* context,const std::string& name){
    assert(context==profile() && name=="Sample");
    ++notified;
  };
  Success(&value);
  assert(browsers==1 && notified==1);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("HOOK", hook))

    def test_background_tab_is_initialized_and_checked_before_publication(self):
        header = (ROOT / "page_tools.h").read_text()
        attach = header[header.index("inline void InitializeExtensionTab") : header.index("inline std::string Actions")]
        start = header.index("inline void PreparePage")
        prepare = header[start : header.index("\n}", start) + 2]
        patch = (ROOT / "extension_routes.patch").read_text()
        added = "\n".join(line[1:] for line in patch.splitlines() if line.startswith("+"))
        guard = added[added.index("      if (!contents ||") : added.index("      if (!has_callback())")]
        fixture = r"""
#include <cassert>
namespace content {
struct WebContents {
  int context=1, stage=0;
  int GetBrowserContext(){return context;}
};
}
namespace base {
template<class F> F BindRepeating(F callback){return callback;}
}
namespace sessions {
struct SessionTabHelperDelegate {};
struct SessionTabHelper {
  struct Id {bool valid; bool is_valid(){return valid;}};
  static Id IdForTab(content::WebContents* page){return {page->stage>=2};}
  template<class F> static void CreateForWebContents(content::WebContents* page,F){
    assert(page->stage==1); page->stage=2;
  }
};
}
namespace extensions {
struct ChromeExtensionWebContentsObserver {
  static void CreateForWebContents(content::WebContents* page){assert(page->stage==0); page->stage=1;}
};
struct TabHelper {
  static bool FromWebContents(content::WebContents* page){return page->stage==3;}
  static void CreateForWebContents(content::WebContents* page){
    assert(sessions::SessionTabHelper::IdForTab(page).is_valid()); page->stage=3;
  }
};
}
void CreateSubresourceFilterWebContentsHelper(content::WebContents* page){assert(page->stage==3);}
struct Players { static void CreateForWebContents(content::WebContents*){} };
ATTACH
PREPARE
namespace ExtensionTabUtil {constexpr bool kNoCurrentWindowError=false;}
bool RespondNow(bool value){return value;}
bool Error(bool value){return value;}
int browser_context(){return 1;}
bool Publish(content::WebContents* contents){
GUARD
      return true;
}
int main(){
  content::WebContents tab;
  assert(!Publish(nullptr)); assert(!Publish(&tab));
  PreparePage(&tab); assert(Publish(&tab));
  PreparePage(&tab); assert(Publish(&tab));
  tab.context=2; assert(!Publish(&tab));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("ATTACH", attach).replace("PREPARE", prepare).replace("GUARD", guard)
        )

    def test_popup_tears_down_synchronously_on_unload_and_shutdown(self):
        header = (ROOT / "page_tools.h").read_text()
        start = header.index("  void Reset() {", header.index("class ExtensionPanel final"))
        reset = header[start : header.index("  bool ActiveFor", start)]
        handlers = header[
            header.index("inline void ExtensionPanel::OnExtensionUnloaded") : header.index(
                "inline ExtensionPanel::ExtensionPanel()"
            )
        ]
        fixture = r"""
#include <cassert>
#include <memory>
namespace content {struct BrowserContext {};}
namespace extensions {
struct Extension {int number; int id()const{return number;}};
enum class UnloadedExtensionReason{Disabled};
struct ExtensionRegistry {};
}
struct ExtensionPanel {
  struct {bool alive=true; void InvalidateWeakPtrs(){alive=false;}} weak_;
  struct {bool watching=true; void Reset(){watching=false;}} registry_;
  bool observing=true;
  void Observe(void*){observing=false;}
  struct Host {int extension_id(){return 42;}};
  std::unique_ptr<Host> host_=std::make_unique<Host>();
  std::unique_ptr<int> delegate_=std::make_unique<int>(1), widget_=std::make_unique<int>(2);
  RESET
  void OnExtensionUnloaded(content::BrowserContext*,const extensions::Extension*,extensions::UnloadedExtensionReason);
  void OnShutdown(extensions::ExtensionRegistry*);
  bool Cleared(){return !weak_.alive && !registry_.watching && !observing && !host_ && !widget_ && !delegate_;}
};
HANDLERS
int main(){
  ExtensionPanel popup,other;
  extensions::Extension current{42}, foreign{54};
  auto disabled=extensions::UnloadedExtensionReason::Disabled;
  popup.OnExtensionUnloaded(nullptr,&foreign,disabled); assert(popup.host_ && popup.weak_.alive);
  popup.OnExtensionUnloaded(nullptr,&current,disabled); assert(popup.Cleared());
  other.OnShutdown(nullptr); assert(other.Cleared());
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("RESET", reset).replace("HANDLERS", handlers)
        )
