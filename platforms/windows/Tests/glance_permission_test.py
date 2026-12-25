"""Run Glance permission callbacks and the WinUI flyout against controlled C++ peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.application_quit_test import body

WINDOWS = Path(__file__).resolve().parents[1]
NATIVE = (WINDOWS / "chromium/window.cc").read_text()
BRIDGE = (WINDOWS / "chromium/page_actions_bridge.h").read_text()
SHARED = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
using HWND=void*;
inline const HWND host=(HWND)1,other=(HWND)2,site=(HWND)3,viewport=(HWND)4,endpoint=(HWND)5;
HWND foreground=host;
HWND GetForegroundWindow(){return foreground;}
struct ShortcutRouteKey {
  HWND window=host;
  int generation=7, scope=2;
  void* context=nullptr;
  bool operator==(const ShortcutRouteKey&)const=default;
};
""" + BRIDGE[BRIDGE.index("enum class SitePermissionDecision") : BRIDGE.index("struct PasswordPromptDisplay")]


class GlancePermissionTests(unittest.TestCase):
    def test_live_owner_only_and_regular_debugging_boundary(self):
        methods = "\n".join(
            body(NATIVE, marker)
            for marker in (
                "base::WeakPtr<SitePermissionPrompt>\nWindowsWindow::PinnedGlanceController::CurrentPermission(",
                "void WindowsWindow::PinnedGlanceController::RefreshPermission(",
                "bool WindowsWindow::PinnedGlanceController::PermissionReply(",
                "void WindowsWindow::PinnedGlanceController::FocusPage(",
                "bool IsRegularDebuggingPage(",
            )
        )
        rotate = body((WINDOWS / "chromium/site_permission.h").read_text(), "void RotateOwner(")
        links_settings_test.LinksSettingsTests.compile_run(
            self, SHARED + ENGINE.replace("ROTATE", rotate) + methods + CASES
        )

    def test_indicator_quiet_manual_light_dismiss_and_retired_callbacks(self):
        ui = (WINDOWS / "WinUI/GlancePermission.h").read_text()
        links_settings_test.LinksSettingsTests.compile_run(
            self, SHARED + XAML + body(ui, "class GlancePermission") + ";" + UI_CASES
        )

    def test_preview_uses_the_parents_live_theme_brush(self):
        ui = (WINDOWS / "WinUI/GlancePermission.h").read_text()
        parent = (WINDOWS / "WinUI/GlanceWindow.h").read_text()
        preview = (WINDOWS / "WinUI/GlanceQuickView.h").read_text()
        peer = r"""
struct PinnedGlanceKey { int window; };
struct PinnedGlanceWindow {
  SidebarStyle style_;
  STYLE
};
struct GlanceQuickViewCallbacks {};
struct QuickView {
  std::shared_ptr<int> brush;
  QuickView(const SidebarStyle& style,int):brush(style.accent()){}
  void BindGlancePermission(const Button& button){assert(button.brush==brush);}
};
struct GlanceQuickView {
  std::weak_ptr<PinnedGlanceWindow> source_;
  void *source_context_,*context_;
  GlanceQuickViewCallbacks callbacks_;
  QuickView view_;
  GlancePermission permission_;
  struct { PinnedGlanceKey source; } key_;
  CONSTRUCTOR
};
int main() {
  auto source=std::make_shared<PinnedGlanceWindow>();
  *source->style_.brush=123;
  GlanceQuickView preview(source,nullptr,{10},nullptr,{});
  const auto& button=preview.permission_.Anchor();
  assert(*button.brush==123);
  *source->style_.brush=456;
  assert(*button.brush==456);
  source.reset();
  assert(preview.source_.expired()&&*button.brush==456);
}
"""
        peer = peer.replace("STYLE", body(parent, "const SidebarStyle& QuickViewStyle() const"))
        peer = peer.replace("CONSTRUCTOR", body(preview, "GlanceQuickView(const std::shared_ptr"))
        links_settings_test.LinksSettingsTests.compile_run(
            self, SHARED + XAML + body(ui, "class GlancePermission") + ";" + peer
        )


ENGINE = r"""
#define FROM_HERE 0
namespace base {
template<class T> struct WeakPtr{
  T* value;
  WeakPtr(T* p):value(p){}
  T* get()const{return value;}
  T* operator->()const{return value;}
  explicit operator bool()const{return value!=nullptr;}
};
template<class... T>auto BindOnce(T... args){return std::bind_front(args...);}
struct ScopedClosureRunner{
  std::function<void()> task;
  ~ScopedClosureRunner(){task();}
};
struct SingleThreadTaskRunner{
  static auto GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
  std::function<void()> task;
  void PostTask(int,std::function<void()> f){assert(!task);task=std::move(f);}
  void dispatch(){assert(task);std::exchange(task,{})();}
};
}
HWND focus=site;
int transfers=0;
std::function<void()> after_web_focus,after_page_focus;
void TraceChildCancelFocus(HWND,int,int){}
HWND GetFocus(){return focus;}
void SetFocus(HWND value){assert(value==endpoint&&foreground==host);focus=value;++transfers;}
HWND GetParent(HWND hwnd){return hwnd==viewport?host:nullptr;}
bool IsChild(HWND owner,HWND child){return owner==host&&(child==site||child==viewport||child==endpoint);}
bool IsRendererFocusChild(HWND hwnd,HWND parent){return hwnd==endpoint&&parent==viewport;}
bool IsPrimarySiteFocus(HWND owner,HWND hwnd){return owner==host&&hwnd==site;}
namespace views{HWND HWNDForWidget(auto*){return viewport;}}
namespace content {
struct RenderWidgetHostViewBase{
  HWND AccessibilityGetAcceleratedWidget(){return endpoint;}
};
struct WebContents {
  RenderWidgetHostViewBase view;
  auto GetRenderWidgetHostView(){return &view;}
  void Focus(){if(after_page_focus)after_page_focus();}
  bool private_profile=false;
  WebContents* GetBrowserContext(){return this;}
  bool IsOffTheRecord(){return private_profile;}
};
}
namespace permissions {
struct PermissionRequestManager {
  uint64_t token=0;
  static auto FromWebContents(content::WebContents*){
    static PermissionRequestManager instance;
    return &instance;
  }
  void SetAvenPermissionOwner(uint64_t value){token=value;}
};
}
uint64_t NextSitePermissionToken(){static uint64_t next=0;return ++next;}
struct SitePermissionPrompt {
  bool valid=true,quiet_ui=false,visible=false,mature=false,once=false;
  int answer=-1;
  bool Current()const{return valid && answer==-1;}
  bool quiet()const{return quiet_ui;}
  uint64_t id=21;
  uint64_t token()const{return id;}
  bool shown()const{return visible;}
  void Shown(){visible=true;mature=false;}
  bool CanDecide()const{return shown() && mature;}
  bool AllowsOnce()const{return once;}
  void Respond(int decision){assert(Current());answer=decision;}
};
struct SitePermissionPage{
  static SitePermissionPage* Get(content::WebContents* p){
    static SitePermissionPage state;
    return p?&state:nullptr;
  }
  bool auxiliary=true;
  uint64_t owner=0;
  SitePermissionPrompt* prompt=nullptr;
  ROTATE
};
namespace javascript_dialogs {
struct AppModalDialogQueue{
  static AppModalDialogQueue* GetInstance(){static AppModalDialogQueue queue;return &queue;}
  bool modal=false;
  bool HasActiveDialog(){return modal;}
};
}
bool IsIconic(HWND){return false;}
bool IsWindowVisible(HWND){return true;}
bool IsWindowEnabled(HWND){return true;}
struct View:std::enable_shared_from_this<View>{
  auto GetWeakPtr(){return shared_from_this();}
  void RequestFocus(){if(after_web_focus)after_web_focus();}
  explicit View(content::WebContents* p):contents(p){}
  bool visible=true;
  content::WebContents* contents;
  bool IsClosed(){return false;}
  bool IsVisible(){return visible;}
  bool GetVisible(){return visible;}
  content::WebContents* web_contents(){return contents;}
};
struct WindowsWindow {
  struct PinnedGlanceController:std::enable_shared_from_this<PinnedGlanceController>{
    bool focus_running_=false,composing_=false,published_ready_=false,registered=true;
    struct {
      bool showing=false;
      bool active()const{return showing;}
      void Exit(){showing=false;}
    } website_fullscreen_;
    void* ContextToken(){return this;}
    static std::shared_ptr<PinnedGlanceController> Pin(void* p){
      auto* self=static_cast<PinnedGlanceController*>(p);
      return self->registered?self->shared_from_this():nullptr;
    }
    enum class Phase{kLive,kCommitted,kStaging};
    Phase phase_=Phase::kLive;
    bool prepared_=false,application_hold_=false,preview_child_=false,preview_revealed_=false;
    bool retire_running_=false,ui_retired_=false,presentable=true,admitted=true;
    std::unique_ptr<content::WebContents> page_=std::make_unique<content::WebContents>();
    std::shared_ptr<View> widget_=std::make_shared<View>(page_.get());
    View& view=*widget_;
    View* web_=&view;
    ShortcutRouteKey route{host,7,2,this};
    bool Preview()const{return route.scope==5;}
    HWND Window()const{return route.window;}
    ShortcutRouteKey QuitRoute()const{return route;}
    bool ApplicationQuitPending()const{return false;}
    uint64_t input_epoch_=0;
    using Document=int;
    struct PermissionFocus{ShortcutRouteKey route; Document document; uint64_t epoch,owner,token;};
    Document identity=1;
    std::optional<Document> PresentableDocument()const{
      if(!presentable)return std::nullopt;
      return identity;
    }
    std::optional<Document> ErrorDocument()const{
      if(presentable)return std::nullopt;
      return identity;
    }
    std::optional<Document> ReadyDocument()const{return std::nullopt;}
    bool MatchesDocument(Document)const{return false;}
    static bool SameDocument(std::optional<Document> d,Document expected){return d==expected;}
    bool CanInteract()const{return admitted&&foreground==Window();}
    void FocusPage(const PermissionFocus*);
    SetGlanceSitePermission permission_ui_=nullptr;
    base::WeakPtr<SitePermissionPrompt> CurrentPermission()const;
    void RefreshPermission();
    static bool PermissionReply(ShortcutRouteKey,uint64_t,const SitePermissionDecision*,bool);
    static void WithPermissionDisplay(base::WeakPtr<SitePermissionPrompt> prompt,auto publish){
      SitePermissionDisplay d{};d.token=prompt->token();publish(d);
    }
  };
};
"""

CASES = r"""
bool auto_open=false;
GlancePermissionCallback action=nullptr;
int main(){
  auto controller=std::make_shared<WindowsWindow::PinnedGlanceController>();
  auto& c=*controller;
  auto* page=c.page_.get();
  auto* state=SitePermissionPage::Get(page);
  SitePermissionPrompt request;
  state->prompt=&request;
  assert(!IsRegularDebuggingPage(page)&&!c.CurrentPermission());
  c.permission_ui_=+[](ShortcutRouteKey,const SitePermissionDisplay* d,bool open,GlancePermissionCallback reply){
    if (d)assert(d->token==21);
    action=reply;auto_open=open;return true;
  };
  c.website_fullscreen_.showing=true;
  c.RefreshPermission();assert(auto_open&&action&&!c.website_fullscreen_.active());
  c.website_fullscreen_.showing=true;
  request.quiet_ui=true;c.RefreshPermission();assert(!auto_open&&action);
  assert(c.website_fullscreen_.active());
  request.quiet_ui=false;c.admitted=false;c.RefreshPermission();assert(!auto_open&&action);
  auto late=action;
  auto route=c.route;
  const auto choice=SitePermissionDecision::kAllowOnce;
  assert(!late(route,21,&choice,true));
  assert(late(route,21,nullptr,false));
  request.once=true;assert(!late(route,21,&choice,true));
  request.mature=true;request.once=false;assert(!late(route,21,&choice,true));
  request.once=true;
  auto stale=route;stale.generation++;
  assert(!late(stale,21,&choice,true)&&!late(route,22,&choice,true));
  for(bool* blocked:{&c.retire_running_,&c.prepared_,&c.application_hold_,&c.preview_child_,
                     &javascript_dialogs::AppModalDialogQueue::GetInstance()->modal}){
    *blocked=true;assert(!late(route,21,&choice,true));*blocked=false;
  }
  for(bool* required:{&c.presentable,&c.view.visible,&request.valid,&state->auxiliary}){
    *required=false;assert(!late(route,21,&choice,true));*required=true;
  }
  c.view.contents=nullptr;assert(!late(route,21,&choice,true));c.view.contents=page;
  foreground=other;c.RefreshPermission();assert(!action&&!late(route,21,&choice,true));foreground=host;
  c.phase_=decltype(c.phase_)::kStaging;assert(!late(route,21,&choice,true));
  c.phase_=decltype(c.phase_)::kCommitted;assert(!late(route,21,&choice,true));
  c.phase_=decltype(c.phase_)::kLive;
  c.route.scope=5;assert(!late(route,21,&choice,true)&&!late(c.route,21,&choice,true));
  c.preview_revealed_=true;
  assert(late(c.route,21,&choice,true)&&request.answer==2);
  assert(!late(c.route,21,&choice,true));
  auto* runner=base::SingleThreadTaskRunner::GetCurrentDefault();
  c.admitted=true;
  assert(!action&&!transfers);
  runner->dispatch();assert(transfers==1&&focus==endpoint);
  const auto cancel=SitePermissionDecision::kDismiss;
  request.answer=-1;
  assert(!late(c.route,21,&choice,false));
  assert(late(c.route,21,&cancel,false)&&!runner->task);
  SitePermissionPrompt replacement;
  replacement.id=22;
  for(int mode=0;mode<19;++mode){
    state->prompt=&request;
    request.answer=-1;
    focus=site;
    transfers=0;
    c.route.scope=mode==0?2:5;
    assert(late(c.route,21,&cancel,true));
    assert(!transfers&&request.answer==0&&runner->task);
    switch(mode){
      case 2: ++c.route.generation;break;
      case 3: ++c.input_epoch_;break;
      case 4: ++c.identity;break;
      case 5: state->RotateOwner(page);break;
      case 6: state->auxiliary=false;break;
      case 7: state->prompt=&replacement;break;
      case 8: c.presentable=false;break;
      case 9: foreground=other;break;
      case 10: focus=other;break;
      case 11: c.registered=false;break;
      case 12: c.admitted=false;break;
      case 13: after_web_focus=[&]{++c.input_epoch_;};break;
      case 14: after_page_focus=[&]{foreground=other;};break;
      case 15: after_page_focus=[&]{state->prompt=&replacement;};break;
      case 16: after_web_focus=[&]{state->RotateOwner(page);};break;
      case 17: c.application_hold_=true;break;
      case 18: c.composing_=true;break;
    }
    runner->dispatch();
    assert(transfers==(mode<2)&&!c.focus_running_);
    foreground=host;state->auxiliary=true;c.presentable=true;c.admitted=true;
    c.registered=true;c.application_hold_=c.composing_=false;
    after_page_focus=after_web_focus=nullptr;
  }
  // A failed document can receive keyboard focus but no permission.
  c.presentable=false;
  state->prompt=&request;request.answer=-1;
  assert(!c.CurrentPermission()&&!late(c.route,21,&choice,true));
  transfers=0;focus=site;
  c.FocusPage(nullptr);
  assert(transfers==1&&focus==endpoint);
  transfers=0;focus=site;
  after_web_focus=[&]{++c.identity;};
  c.FocusPage(nullptr);
  assert(!transfers&&focus==site);
  after_web_focus=nullptr;c.presentable=true;
  state->RotateOwner(page);auto prior=state->owner;
  state->auxiliary=false;state->RotateOwner(page);
  assert(state->owner!=prior&&permissions::PermissionRequestManager::FromWebContents(page)->token==state->owner);
  assert(IsRegularDebuggingPage(page));
  page->private_profile=true;assert(!IsRegularDebuggingPage(page));
}
"""

XAML = r"""
using hstring=std::wstring;
auto box_value(hstring s){return s;}
enum class Visibility{Collapsed,Visible};
enum class HorizontalAlignment{Stretch};
enum class TextWrapping{Wrap};
namespace Automation{
namespace Peers{enum class AutomationLiveSetting{Polite};}
struct AutomationProperties{static void SetLiveSetting(auto,auto){}};
}
void Name(auto&,const wchar_t*){}
struct StackPanel{
  void MaxWidth(int){}void Spacing(int){}
  StackPanel& Children(){return *this;}
  void Append(auto){}
};
std::vector<std::wstring> labels;
struct TextBlock{
  void Text(const wchar_t* t){labels.emplace_back(t);}
  void TextWrapping(::TextWrapping){}
};
struct Flyout{
  struct State{bool open=false,defer=false;std::function<void()> opened,closed;};
  std::shared_ptr<State> p=std::make_shared<State>();
  void Content(StackPanel){} void ShouldConstrainToRootBounds(bool){}
  bool IsOpen()const{return p->open;}
  void ShowAt(const auto&)const{p->open=true;p->opened();}
  void Hide()const{if(std::exchange(p->open,false)&&!p->defer)p->closed();}
  void Opened(auto f){p->opened=[f]{f(1,1);};}
  void Closed(auto f){p->closed=[f]{f(1,1);};}
};
struct Choice{bool enabled=true;std::wstring title;std::function<void()> click;};
std::vector<std::shared_ptr<Choice>> choices;
struct Button{
  std::shared_ptr<Choice> choice=std::make_shared<Choice>();
  ::Flyout popup;
  bool visible=false;
  std::shared_ptr<int> brush;
  void Foreground(std::shared_ptr<int> color){brush=color;}
  void Visibility(::Visibility v){visible=v==Visibility::Visible;}
  void Flyout(::Flyout panel){popup=panel;}
  void Flyout(std::nullptr_t){popup={};}
  void IsEnabled(bool v)const{choice->enabled=v;}
  void Content(hstring s){choice->title=s;}
  bool IsLoaded()const{return true;}
  int ActualWidth()const{return 20;}
  void HorizontalAlignment(::HorizontalAlignment){}
  void Click(auto f){choice->click=[f]{f(1,1);};choices.push_back(choice);}
};
struct SidebarStyle{
  std::shared_ptr<int> brush=std::make_shared<int>(0);
  auto accent()const{return brush;}
  Button MakeAddressButton(hstring label,hstring)const{assert(label==L"Site Permission Request");return {};}
};
"""

UI_CASES = r"""
int main(){
  static uint64_t shown=0;
  static std::vector<int> replies;
  static bool explicit_choice=false;
  auto reply=+[](ShortcutRouteKey,uint64_t token,const SitePermissionDecision* decision,bool clicked){
    explicit_choice=clicked;
    if(decision){assert(shown==token);replies.push_back(static_cast<int>(*decision));}
    else shown=token;
    return true;
  };
  SidebarStyle style;
  GlancePermission badge(style);
  ShortcutRouteKey key;
  SitePermissionDisplay d{21,L"origin",L"embed",L"request",L"Allow",L"Block",true,false};
  assert(badge.Update(key,&d,false,reply));
  assert(badge.Anchor().visible&&!shown&&choices.size()==4);
  assert(labels[0]==L"origin"&&labels[1]==L"embed"&&choices[0]->title==L"Cancel");
  badge.Anchor().popup.ShowAt(badge.Anchor());
  assert(shown==21&&choices[0]->enabled&&!choices[3]->enabled);
  d.can_decide=true;badge.Update(key,&d,false,reply);
  assert(choices[3]->enabled&&choices[2]->title==L"Allow This Time");
  auto closing=badge.Anchor().popup;
  closing.p->defer=true;
  choices[2]->click();choices[1]->click();
  badge.Update(key,&d,true,reply);
  assert(!closing.IsOpen()&&replies.empty());
  closing.p->closed();closing.p->closed();
  assert(replies==std::vector<int>{2}&&explicit_choice);
  d.token=22;d.allows_once=false;foreground=other;
  badge.Update(key,&d,true,reply);assert(shown==21);
  foreground=host;badge.Update(key,&d,true,reply);
  assert(shown==22&&choices.size()==7);
  auto old=badge.Anchor().popup;d.token=23;
  badge.Update(key,&d,true,reply);assert(shown==23);
  old.p->closed();choices[6]->click();assert(replies.size()==1);
  badge.Anchor().popup.Hide();assert(replies.size()==2&&replies.back()==0);
  assert(!explicit_choice);
  d.token=24;badge.Update(key,&d,true,reply);
  auto retired=badge.Anchor().popup;
  retired.p->defer=true;
  choices.back()->click();
  badge.Clear();
  retired.p->closed();
  assert(!badge.Anchor().visible&&replies.size()==2);
}
"""
