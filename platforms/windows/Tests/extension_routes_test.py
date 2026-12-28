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
  bool active = true;
  bool ActiveFor(content::WebContents* page) {return active && source==page;}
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
  owner.extension_panel_.active=false;
  assert(!ExtensionSource(&popup,&a,"enabled"));
  owner.extension_panel_.active=true;
  popup.profile=&b;
  assert(!ExtensionSource(&popup,&a,"enabled"));
  popup.profile=&a;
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
  struct {void Stop(){}} layout_timeout_;
  bool observing=true, closing_=false;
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

    def test_popup_waits_for_layout_and_resizes_while_loading(self):
        header = (ROOT / "page_tools.h").read_text()
        popup = header[header.index("class PopupView final") : header.index("// Own the extension renderer")]
        window = (ROOT / "window.cc").read_text()
        popup += window[window.index("PopupView::PopupView(") : window.index("}  // namespace aven::tools")]
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <utility>
#define FROM_HERE 0
#define METADATA_HEADER(type,parent)
#define BEGIN_METADATA(type)
#define END_METADATA
namespace base {
template<class T> using WeakPtr=T*;
using OnceClosure=std::function<void()>;
struct SingleThreadTaskRunner {
  OnceClosure task;
  static SingleThreadTaskRunner* GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
  void PostTask(int,OnceClosure ready){assert(!task);task=std::move(ready);}
};
}
namespace gfx {
struct Size {
  int width=0,height=0;
  bool IsEmpty() const {return width<=0 || height<=0;}
};
struct Rect : Size {
  void AdjustToFit(Rect area){
    width=std::min(width,area.width);
    height=std::min(height,area.height);
  }
};
}
namespace content {
struct WebContents {
  gfx::Rect bounds{{410,245}};
  WebContents* GetWeakPtr(){return this;}
  gfx::Rect GetContainerBounds(){return bounds;}
};
}
struct Profile {};
namespace extensions {struct ExtensionViewHost {content::WebContents page;};}
namespace views {
struct WebView {
  gfx::Size size;
  virtual void ResizeDueToAutoResize(content::WebContents*,const gfx::Size& next){size=next;}
  virtual ~WebView()=default;
};
struct BubbleBorder {enum Type{TOP_RIGHT,DIALOG_SHADOW};};
struct BubbleDialogDelegate {
  BubbleDialogDelegate(void*,int,int,bool autosize){assert(autosize);}
  virtual ~BubbleDialogDelegate()=default;
  virtual gfx::Rect GetBubbleBounds(){return {{480,310}};}
};
}
struct ExtensionViewViews:views::WebView {
  extensions::ExtensionViewHost* host;
  ExtensionViewViews(Profile*,extensions::ExtensionViewHost* source):host(source){}
  content::WebContents* web_contents(){return &host->page;}
};
POPUP
int main(){
  int shown=0;
  extensions::ExtensionViewHost host;
  content::WebContents other;
  PopupView popup(nullptr,&host,[&]{++shown;});
  auto& task=base::SingleThreadTaskRunner::GetCurrentDefault()->task;
  popup.ResizeDueToAutoResize(&other,{240,140});
  popup.ResizeDueToAutoResize(&host.page,{0,140});
  assert(!task && shown==0);
  popup.ResizeDueToAutoResize(&host.page,{240,140});
  popup.ResizeDueToAutoResize(&host.page,{402,180});
  assert(shown==0 && task && popup.size.width==402);
  std::exchange(task,{})();
  popup.ResizeDueToAutoResize(&host.page,{480,310});
  assert(shown==1 && !task && popup.size.height==310);
  PopupBubble bubble(&other);
  auto bounds=bubble.GetBubbleBounds();
  assert(bounds.width==410 && bounds.height==245);
  other.bounds={{500,600}};
  assert(bubble.GetBubbleBounds().width==480);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("POPUP", popup))

    def test_popup_focus_and_hidden_consent_retire_with_owner(self):
        header = (ROOT / "page_tools.h").read_text()
        live = header[header.index("  bool ActiveFor") : header.index("  content::WebContents* ConsentParent")]
        show = header[
            header.index("  void Show(base::OnceCallback") : header.index("  base::OneShotTimer layout_timeout_;")
        ]
        fixture = r"""
#include <cassert>
#include <functional>
#include <string>
#include <utility>
namespace base {
template<class T> using WeakPtr=T*;
template<class T> struct OnceCallback;
template<class R, class... T> struct OnceCallback<R(T...)>{
  std::function<R(T...)> fn;
  R Run(T... args){return fn(args...);}
};
template<class F, class T> auto BindOnce(F fn,T* owner){
  return OnceCallback<void(bool)>{[=](bool resume){fn(owner,resume);}};
}
}
namespace content {
struct WebContents {
  bool pending=false;
  int frame=1,focus=0;
  auto& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
  int GetPrimaryMainFrame(){return frame;}
  void Focus(){++focus;}
};
}
struct ExtensionPanel {
  struct {int AsRenderFrameHostIfValid()const{return 1;}} document_;
  struct {ExtensionPanel* self; auto GetWeakPtr(){return self;}} weak_{this};
  struct Host {
    content::WebContents page;
    auto* host_contents(){return &page;}
    std::string extension_id(){return "ext";}
  } host;
  Host* host_=&host;
  content::WebContents source;
  auto* web_contents() const {return &source;}
  struct {bool waiting=true; void Stop(){waiting=false;}} layout_timeout_;
  bool closing_=false;
  bool Source(const std::string&) const {return !closing_ && source.frame==1;}
  struct Widget {
    int shown=0;
    bool active=false, closed=false;
    void Show(){++shown;active=true;}
    void Hide(){active=false;}
    void Close(){closed=true;}
    bool IsClosed(){return closed;}
    bool IsActive(){return active;}
  } widget;
  Widget* widget_=&widget;
  struct Delegate {
    int sized=0;
    bool close=true;
    void SizeToContents(){++sized;}
    void set_close_on_deactivate(bool enabled){close=enabled;}
  } delegate;
  Delegate* delegate_=&delegate;
  void Reset(){weak_.self=nullptr;widget_=nullptr;host_=nullptr;}
  LIVE
  SHOW
};
int main(){
  ExtensionPanel stale,live,cancelled;
  stale.Show({[]{return false;}});
  assert(!stale.widget_ && !stale.widget.shown);
  live.Show({[]{return true;}});
  assert(live.ActiveFor(&live.source) && live.host.page.focus==1 && live.delegate.sized==1);
  assert(!live.ActiveFor(&stale.source));
  live.source.pending=true;assert(!live.ActiveFor(&live.source));live.source.pending=false;
  live.source.frame=2;assert(!live.ActiveFor(&live.source));live.source.frame=1;
  auto denied=live.HideForConsent();
  assert(!live.ActiveFor(&live.source) && !live.delegate.close);
  denied.Run(true);
  assert(live.ActiveFor(&live.source) && live.delegate.close);
  auto retired=live.HideForConsent();
  retired.Run(false);
  assert(live.widget.closed && !live.layout_timeout_.waiting);
  cancelled.closing_=true;
  cancelled.Show({[]{return true;}});
  assert(!cancelled.widget.shown);
  cancelled.widget.active=true;
  assert(!cancelled.ActiveFor(&cancelled.source));
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("LIVE", live).replace("SHOW", show))

    def test_popup_focus_tick_waits_for_widget_release(self):
        header = (ROOT / "page_tools.h").read_text()
        native = (ROOT / "page_tools_native.h").read_text()
        start = header.index("  void Reset() {", header.index("class ExtensionPanel final"))
        reset = header[start : header.index("  bool ActiveFor", start)]
        focus = header[header.index("  enum class FocusReturn") : header.index("  bool Anchor(")]
        start = native.index("    case PageTool::kExtensionAnchor: {")
        tick = native[start : native.index("    case PageTool::kReadStreaming:", start)]
        fixture = r"""
#include <cassert>
#include <functional>
#include <string>
struct POINT {};
struct ExtensionAnchor {POINT center; bool restore_focus=false;};
enum class PageTool {kExtensionAnchor};
int foreground=2;
int GetForegroundWindow(){return foreground;}
namespace tools {
struct ExtensionPanel {
  struct {void InvalidateWeakPtrs(){}} weak_;
  struct {void Stop(){}} layout_timeout_;
  struct {void Reset(){}} registry_;
  struct {void reset(){}} delegate_,host_;
  struct {std::function<void()> reset;} widget_;
  void Observe(void*){}
  bool closing_=true;
  std::string return_focus_="ext";
  bool Anchor(int,const std::string&,int,const POINT*){return false;}
  RESET
  FOCUS
};
}
struct Window {
  tools::ExtensionPanel extension_panel_;
  int owner=1,page=1,viewport=1;
  bool poll(std::string text,ExtensionAnchor& anchor) {
    bool enabled=true;
    void* sink=&anchor;
    auto* current=this;
    switch(PageTool::kExtensionAnchor) {
      TICK
    }
    return false;
  }
};
int main(){
  Window w;
  ExtensionAnchor anchor;
  // The close callback has run but its posted Reset hasn't.
  assert(!w.poll("foreign",anchor));
  assert(w.poll("ext",anchor) && !anchor.restore_focus);
  w.extension_panel_.widget_.reset=[&]{
    // Destruction can pump messages before the browser regains activation.
    assert(w.poll("ext",anchor) && !anchor.restore_focus);
    foreground=w.owner;
  };
  w.extension_panel_.Reset();
  assert(!w.poll("ext",anchor) && anchor.restore_focus);
  anchor.restore_focus=false;
  assert(!w.poll("ext",anchor) && !anchor.restore_focus);
  // Switching away does not let a delayed tick steal focus later.
  Window away;
  away.extension_panel_.widget_.reset=[]{foreground=3;};
  away.extension_panel_.Reset();
  assert(!away.poll("ext",anchor) && !anchor.restore_focus);
  foreground=away.owner;
  assert(!away.poll("ext",anchor) && !anchor.restore_focus);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(
            self, fixture.replace("RESET", reset).replace("FOCUS", focus).replace("TICK", tick)
        )
