"""Exercise page progress against a controlled clock, including rapid updates."""

import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("glance_peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class LoadingArcTests(unittest.TestCase):
    def test_estimates_animation_and_reduced_motion(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/page_loading_badge.h").read_text()
        start = source.index("struct LoadingArc {")
        end = source.index("\n};", start) + 3
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <optional>
ACTUAL
int main() {
  LoadingArc a;
  for (double value : {0., 1., -0.1, 1.1, double(NAN), double(INFINITY)}) {
    a.Update(0.45, 0, true);
    a.Update(value, 0, true);
    assert(!a.fraction && a.Sweep(55) == 0.28);
    assert(a.Angle(550, true) == 90 && a.Angle(1100, true) == -90);
    assert(a.Moving(160, true));
    assert(!a.Moving(160, false) && a.Angle(550, false) == -90);
  }
  a.Update(0.25, 0, true);
  assert(!a.Moving(0, true) && a.Sweep(0) == 0.25);
  a.Update(0.75, 20, true);
  assert(a.Sweep(20) == 0.25 && a.Moving(20, true));
  assert(a.Sweep(100) == 0.625 && a.Angle(100, true) == -90);
  a.Update(0.75, 100, true);
  assert(a.Sweep(180) == 0.75 && !a.Moving(180, true));
  a.Update(0.9, 180, true);
  const double previous = a.Sweep(240);
  a.Update(0.95, 240, true);
  assert(std::abs(a.Sweep(240) - previous) < 1e-9);
  assert(a.Sweep(400) == 0.95);
  a.Update(0.12, 410, false);
  assert(a.Sweep(410) == 0.12 && !a.Moving(410, false));
  a = {};
  assert(!a.fraction && a.Sweep(0) == 0.28);
}
""".replace("ACTUAL", source[start:end])
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_selected_reload_eligibility_and_private_crash_retry(self):
        root = Path(__file__).resolve().parents[2]
        shared = (root / "desktop/chromium/desktop.cc").read_text()
        private = (root / "windows/chromium/pinned_private_page.h").read_text()
        fixture = r"""
#include <cassert>
#include <cstddef>
#include <functional>
#include <optional>
#define BUILDFLAG(x) 1
namespace base {
template<class T> struct WeakPtr {
  T* ptr;
  T* get() const {return ptr;}
};
}
namespace content {
enum class ReloadType {NORMAL};
struct Frame {};
struct WeakDocumentPtr {
  Frame* ptr;
  Frame* AsRenderFrameHostIfValid() const {return ptr;}
};
struct WebContents {
  Frame frame;
  const void* owner=nullptr;
  int* profile=nullptr;
  struct Entry {
    int id=20,url=21;
    bool IsInitialEntry() const {return false;}
    int GetUniqueID() const {return id;}
    int GetURL() const {return url;}
  } retained;
  int stops=0,reloads=0,id=1,visible_url=21,index=-1;
  bool visible=true,cloned=false;
  bool loading=false,crashed=false,initial=false,destroyed=false,pending=false,entry=true;
  bool IsBeingDestroyed() const {return destroyed;}
  bool IsCrashed() const {return crashed;}
  bool IsLoading() const {return loading;}
  bool IsInitialEntry() const {return initial;}
  Entry* GetPendingEntry() {return pending?&retained:nullptr;}
  Entry* GetVisibleEntry() {return visible?GetPendingEntry():nullptr;}
  int GetPendingEntryIndex() const {return index;}
  bool IsInitialBlankNavigation() const {return initial&&!cloned;}
  int GetVisibleURL() const {return visible_url;}
  auto* GetLastCommittedEntry(){return entry?this:nullptr;}
  auto GetUniqueID() const {return id;}
  auto GetLastCommittedURL() const {return 17;}
  auto* GetPrimaryMainFrame(){return &frame;}
  auto GetBrowserContext() const {return profile;}
  auto GetDelegate() const {return owner;}
  WebContents& GetController(){return *this;}
  void Reload(ReloadType,bool repost){assert(repost);++reloads;}
  void Stop(){++stops;}
};
}
using Page=content::WebContents;
using GURL=int;
bool IsPageURL(int url){return url>0;}
struct TabState {
  bool close_committed=false,pending_web_navigation=false,attempted_pending_load=false;
  static TabState* Get(Page*){static TabState state;return &state;}
};
struct Desktop {
  enum class ReloadAction {kUnavailable,kStop,kReload,kRetryInitial};
  Page* active_=nullptr;
  bool locked=false,allowed=true;
  bool CanNavigate(int url,Page* page)const{return allowed&&url==page->GetVisibleURL()&&page==active_;}
  bool IsWorkspacePageAccessible(Page* page) const {return !locked&&page&&page==active_;}
  static ReloadAction PageReloadAction(Page*,bool=false);
  ReloadAction SelectedReloadAction() const;
};
PAGE_ACTION
SELECTED_ACTION
constexpr size_t kPrivateNavigationButtonArgument=1;
struct Private {
  struct Guard {
    struct Weak {const bool* live;explicit operator bool()const{return *live;}};
    bool live=true;
    Weak GetWeakPtr(){return {&live};}
  } weak_;
  struct Permission {
    std::function<bool()> allowed=[](){return true;};
    int expected=17;
    bool Run(int url){assert(url==expected);return allowed();}
    bool Permits(Page*,int url){return Run(url);}
  } permits_,*tabs_=&permits_;
  PRESENTATION;
  ENTRY
  MATCH
  DISPATCH
  int id=4,*profile_=&id,refreshes=0;
  bool command_open_=false,enabled=true;
  Page* current=nullptr;
  std::optional<NavigationPresentation> navigation_presentation_;
  Page* CurrentPage()const{return current;}
  bool CanAcceptTabInput(){return enabled;}
  bool CanAcceptInput(){return enabled;}
  void Refresh(){++refreshes;}
  void Publish(Page& page){
    current=&page;
    page.owner=this;page.profile=profile_;
    const auto action=Desktop::PageReloadAction(current);
    const bool retained=action==Desktop::ReloadAction::kRetryInitial;
    navigation_presentation_=NavigationPresentation{
      {current},{page.crashed?nullptr:&page.frame},true,page.crashed,EntryID(current),action,
      retained?page.retained.id:0,retained?page.retained.url:0};
  }
};
int main(){
  using Action=Desktop::ReloadAction;
  Desktop owner;
  Page a,b;
  assert(owner.SelectedReloadAction()==Action::kUnavailable);
  owner.active_=&a;
  assert(owner.SelectedReloadAction()==Action::kReload);
  b.loading=true;
  assert(owner.SelectedReloadAction()==Action::kReload);
  owner.active_=&b;
  assert(owner.SelectedReloadAction()==Action::kStop);
  owner.locked=true;
  assert(owner.SelectedReloadAction()==Action::kUnavailable);
  owner.locked=false;
  b.crashed=true;
  assert(owner.SelectedReloadAction()==Action::kReload);
  b.initial=true;
  assert(owner.SelectedReloadAction()==Action::kUnavailable);
  auto* state=TabState::Get(&b);
  state->pending_web_navigation=true;
  assert(owner.SelectedReloadAction()==Action::kUnavailable);
  state->attempted_pending_load=true;
  assert(owner.SelectedReloadAction()==Action::kReload);
  state->close_committed=true;
  assert(owner.SelectedReloadAction()==Action::kUnavailable);
  b.destroyed=true;
  assert(Desktop::PageReloadAction(&b,true)==Action::kUnavailable);

  Private child;
  a.loading=true;
  child.Publish(a);
  child.ReloadOrStop(0);
  assert(a.reloads==1&&!a.stops);
  child.ReloadOrStop(kPrivateNavigationButtonArgument);
  assert(a.reloads==1&&a.stops==1);
  a.loading=false;
  child.ReloadOrStop(kPrivateNavigationButtonArgument); // stale Stop
  assert(a.reloads==1&&child.refreshes==1);
  a.loading=a.crashed=true;
  child.Publish(a);
  assert(child.NavigationPageMatches(*child.navigation_presentation_));
  child.ReloadOrStop(kPrivateNavigationButtonArgument);
  assert(child.refreshes==1&&a.reloads==2&&a.stops==1);
  child.permits_.allowed=[](){return false;};
  child.ReloadOrStop(0);assert(a.reloads==2);
  child.permits_.allowed=[&](){child.current=&b;return true;};
  child.ReloadOrStop(0);assert(a.reloads==2&&!b.reloads);
  child.Publish(a);
  child.permits_.allowed=[&](){++a.id;return true;};
  child.ReloadOrStop(0);assert(a.reloads==2);
  child.Publish(a);
  child.permits_.allowed=[&](){child.command_open_=true;return true;};
  child.ReloadOrStop(0);assert(a.reloads==2);
  child.command_open_=false;
  child.permits_.allowed=[](){return true;};
  child.tabs_=nullptr;
  child.ReloadOrStop(0);assert(a.reloads==3);
  a.pending=true;
  child.ReloadOrStop(0);assert(a.reloads==3);
  a.pending=false;a.profile=nullptr;
  child.ReloadOrStop(0);assert(a.reloads==3);

  // Chromium 159 retains an aborted, visible first navigation on a new tab.
  // A stopped initial request is neither an in-flight load nor a history retry.
  *state={};
  Page fresh;
  owner.active_=&fresh;
  fresh.initial=fresh.pending=fresh.loading=true;
  assert(owner.SelectedReloadAction()==Action::kStop);
  Private retry;
  retry.Publish(fresh);
  retry.ReloadOrStop(kPrivateNavigationButtonArgument);
  assert(fresh.stops==1&&!fresh.reloads);
  fresh.loading=false;
  assert(owner.SelectedReloadAction()==Action::kRetryInitial);
  retry.ReloadOrStop(kPrivateNavigationButtonArgument);
  assert(retry.refreshes==1&&!fresh.reloads); // stale Stop cannot silently retry
  owner.allowed=false;assert(owner.SelectedReloadAction()==Action::kUnavailable);
  owner.allowed=true;owner.locked=true;assert(owner.SelectedReloadAction()==Action::kUnavailable);
  owner.locked=false;
  for(int change=0;change<8;++change){
    Page invalid=fresh;
    if(change==0)invalid.visible=false;
    if(change==1)invalid.index=0;
    if(change==2)invalid.pending=false;
    if(change==3)invalid.initial=false;
    if(change==4)invalid.retained.url=invalid.visible_url=0;
    if(change==5)invalid.visible_url=31;
    if(change==6)invalid.cloned=true;
    if(change==7)invalid.crashed=true;
    assert(Desktop::PageReloadAction(&invalid)==Action::kUnavailable);
  }
  retry.Publish(fresh);
  retry.permits_.expected=21;
  retry.ReloadOrStop(kPrivateNavigationButtonArgument);
  assert(fresh.reloads==1&&fresh.stops==1);
  for(int change=0;change<10;++change){
    Page candidate=fresh;
    Private target;
    target.Publish(candidate);
    target.permits_.expected=21;
    target.permits_.allowed=[&](){
      if(change==0)return false;
      if(change==1)++candidate.retained.id; // different request to the same URL
      if(change==2)candidate.retained.url=candidate.visible_url=25;
      if(change==3)candidate.loading=true;
      if(change==4)candidate.pending=false;
      if(change==5)target.current=&fresh;
      if(change==6)target.enabled=false;
      if(change==7)target.command_open_=true;
      if(change==8)candidate.profile=nullptr;
      if(change==9)target.weak_.live=false;
      return true;
    };
    target.ReloadOrStop(kPrivateNavigationButtonArgument);
    assert(candidate.reloads==1&&candidate.stops==1);
  }
}
"""
        for token, source, signature in (
            ("PAGE_ACTION", shared, "Desktop::ReloadAction Desktop::PageReloadAction("),
            ("SELECTED_ACTION", shared, "Desktop::ReloadAction Desktop::SelectedReloadAction("),
            ("PRESENTATION", private, "struct NavigationPresentation {"),
            ("ENTRY", private, "static int EntryID("),
            ("MATCH", private, "bool NavigationPageMatches("),
            ("DISPATCH", private, "void ReloadOrStop("),
        ):
            fixture = fixture.replace(token, PEERS.method(source, signature))
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_winui_reload_capability_rejects_other_window_or_generation(self):
        root = Path(__file__).resolve().parents[1] / "WinUI"
        primary = (root / "AvenView.h").read_text()
        release = (root / "AppRelease.h").read_text()
        private = (root / "PrivateWindow.h").read_text()
        ui = (root / "window.cpp").read_text()
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <string>
using hstring=std::wstring;
using HWND=int;
namespace winrt {struct hresult_error{};}
namespace aven {
struct Button {bool enabled=false;void IsEnabled(bool value){enabled=value;}};
struct Context {void* context;};
struct View {
  Button back_,forward_,reload_;
  struct {void Update(const hstring&,bool){}} address_;
  struct {bool selected_=false; RELEASE_SELECTED} release_;
  hstring page_address_;
  bool page_insecure_=false,page_back_=false,page_forward_=false;
  bool has_page_=false,reload_eligible_=true;
  VIEW_SET
  VIEW_NAVIGATION
  void Update(bool has_page){has_page_=has_page;UpdateReleaseNavigation();}
  void SelectRelease(bool selected){release_.selected_=selected;UpdateReleaseNavigation();}
};
int regular_token=1,private_token=2;
struct Owner {
  Context callbacks_{&regular_token};
  bool primary_close_queued_=false,regular_close_queued_=false;
  View view,*view_=&view;
  OWNER_SET
} owner;
struct Child {
  struct Callbacks {Context browser{&private_token};} callbacks_;
  Button reload_;
  bool reload_eligible_=true,window_=true,close_queued_=false;
  CHILD_SET
  void Update(bool mounted_,bool ready_){ CHILD_UPDATE }
} child;
struct Key {HWND owner;uint64_t generation;};
auto* FindRegularOwner(HWND handle){return handle==1?&owner:nullptr;}
auto* FindPrivateWindow(Key key){return key.owner==2&&key.generation==7?&child:nullptr;}
}
EXPORT
int main(){
  using namespace aven;
  auto set=AvenSetPageReloadEligibility1;
  auto& view=owner.view;
  view.Update(true);child.Update(true,true);
  assert(view.reload_.enabled&&child.reload_.enabled); // earlier caller without export
  view.SelectRelease(true);
  assert(!view.reload_.enabled&&child.reload_.enabled);
  view.SelectRelease(false);
  assert(view.reload_.enabled&&child.reload_.enabled);
  assert(!set(2,&regular_token,0,false)&&!set(1,&private_token,0,false));
  assert(!set(2,&regular_token,7,false)&&!set(2,&private_token,8,false));
  assert(set(1,&regular_token,0,false));
  view.Update(true);child.Update(true,true);
  assert(!view.reload_.enabled&&child.reload_.enabled);
  view.SelectRelease(true);
  view.SelectRelease(false);
  assert(!view.reload_.enabled&&child.reload_.enabled);
  assert(set(2,&private_token,7,false));
  child.Update(true,true);assert(!child.reload_.enabled);
  assert(set(1,&regular_token,0,true)&&set(2,&private_token,7,true));
  view.Update(false);child.Update(true,false);
  assert(!view.reload_.enabled&&!child.reload_.enabled);
  child.Update(false,true);assert(!child.reload_.enabled);
  view.Update(true);child.Update(true,true);
  assert(view.reload_.enabled&&child.reload_.enabled);
  child.close_queued_=owner.regular_close_queued_=true;
  assert(!set(1,&regular_token,0,true)&&!set(2,&private_token,7,true));
}
"""
        for token, source, signature in (
            ("RELEASE_SELECTED", release, "bool selected() const"),
            ("VIEW_NAVIGATION", primary, "void UpdateReleaseNavigation("),
            ("VIEW_SET", primary, "void SetReloadEligibility("),
            ("OWNER_SET", ui, "bool SetReloadEligibility("),
            ("CHILD_SET", private, "bool SetReloadEligibility("),
            ("EXPORT", ui, "bool AvenSetPageReloadEligibility1("),
        ):
            fixture = fixture.replace(token, PEERS.method(source, signature))
        child_update = next(line for line in private.splitlines() if "reload_.IsEnabled(" in line)
        fixture = fixture.replace("CHILD_UPDATE", child_update)
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_glance_and_its_quick_view_install_progress_before_attaching(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/window.cc").read_text()
        start = source.index("WindowsWindow::PinnedGlanceController::BuildViewport()")
        mount = source[source.index("web_->layer()->SetFillsBoundsOpaquely(false);", start) :]
        mount = mount[: mount.index("web_->SetWebContents(page_.get());") + len("web_->SetWebContents(page_.get());")]
        fixture = r"""
#include <cassert>
struct View {
  bool installed = false, attached = false;
  View* layer() { return this; }
  void SetFillsBoundsOpaquely(bool) {}
  void SetWebContents(int*) { assert(installed); attached = true; }
};
struct PageLoadingBadge {
  static void Install(View& view) { assert(!view.installed); view.installed = true; }
};
struct Controller {
  bool preview;
  bool Preview() const { return preview; }
  struct Page { int* get() { return nullptr; } } page_;
  void Mount() {
    View view;
    View* web_ = &view;
    ACTUAL
    assert(view.attached);
  }
};
int main() {
  Controller{false, {}}.Mount();
  Controller{true, {}}.Mount();
}
"""
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", mount))

    def test_glance_can_display_a_page_before_it_can_be_promoted(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/window.cc").read_text()
        start = source.index("WindowsWindow::PinnedGlanceController::ReadyDocument() const {")
        body = source[source.index("{", start) : source.index("\n}", start) + 2]
        fixture = r"""
#include <cassert>
#include <optional>
struct Page {
  bool loading = true;
  bool complete = false;
  bool IsLoading() const { return loading; }
  bool IsDocumentOnLoadCompletedInPrimaryMainFrame() const { return complete; }
};
struct Owner {
  Page* page_ = nullptr;
  std::optional<int> permitted;
  std::optional<int> PresentableDocument() const { return permitted; }
  std::optional<int> ReadyDocument() const ACTUAL
};
int main() {
  Owner owner;
  assert(!owner.ReadyDocument());
  Page page;
  owner.page_ = &page;
  owner.permitted = 17;
  assert(owner.PresentableDocument() && !owner.ReadyDocument());
  page.complete = true;
  assert(!owner.ReadyDocument());
  page.loading = false;
  assert(owner.ReadyDocument() == 17);
  owner.permitted.reset();
  assert(!owner.ReadyDocument());
  page.complete = false;
  owner.permitted = 18;
  assert(!owner.ReadyDocument());
}
""".replace("ACTUAL", body)
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)

    def test_badge_tracks_only_its_current_visible_webview(self):
        root = Path(__file__).resolve().parents[1] / "chromium"
        header = (root / "page_loading_badge.h").read_text()
        arc = header[header.index("struct LoadingArc {") : header.index("// The view belongs")]
        observer = next(line for line in header.splitlines() if "ScopedObservation<" in line)
        source = (root / "window.cc").read_text()
        methods = "\n".join(
            source[start : source.index("\n}", start) + 2]
            for name in (
                "Attach",
                "Detach",
                "Hide",
                "DidStartLoading",
                "DidStopLoading",
                "Refresh",
                "Tick",
                "DidStartNavigation",
                "DidFinishNavigation",
                "PrimaryMainFrameRenderProcessGone",
            )
            for start in [source.index("void PageLoadingBadge::" + name + "(")]
        )
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <optional>
#include <cstdint>
#include <string>
#define FROM_HERE 0
namespace ax::mojom {enum class Role{kProgressIndicator,kStaticText};}
namespace base {
enum class TerminationStatus {kCrash};
template<class View,class Observer> struct ScopedObservation {
  View* view = nullptr;
  template<class T> explicit ScopedObservation(T*) {}
  View* GetSource() const {return view;}
};
int FormatPercent(int v) {return v;}
int Seconds(int v) {return v;}
struct TimeTicks {static int Now(){return 0;}};
}
namespace content {
enum class Visibility {HIDDEN,VISIBLE};
struct NavigationHandle {
  int64_t id;
  bool primary=true,same=false;
  bool IsInPrimaryMainFrame(){return primary;}
  bool IsSameDocument(){return same;}
  int64_t GetNavigationId(){return id;}
};
}
namespace gfx {
struct Animation {
  static inline bool reduced=false;
  static bool PrefersReducedMotion(){return reduced;}
  static bool ShouldRenderRichAnimation(){return true;}
};
}
struct Page {
  bool error=false,loading=true,hidden=false;
  double estimate=0.4;
  Page* GetPrimaryMainFrame(){return this;}
  bool IsErrorDocument(){return error;}
  bool initial=false,crashed=false,pending=false,destroyed=false;
  bool IsCrashed(){return crashed;}
  bool IsBeingDestroyed(){return destroyed;}
  Page& GetController(){return *this;}
  bool GetPendingEntry(){return pending;}
  bool IsInitialBlankNavigation(){return initial;}
  bool IsLoading(){return loading;}
  auto GetVisibility(){return hidden?content::Visibility::HIDDEN:content::Visibility::VISIBLE;}
  double GetLoadProgress(){return estimate;}
};
namespace views {
struct ViewObserver {};
struct View {};
struct WebView : View {
  Page* page=nullptr;
  Page* web_contents(){return page;}
  bool IsDrawn(){return true;}
  int width(){return 200;}
  int height(){return 100;}
  int y(){return 10;}
  WebView& bounds(){return *this;}
  int right(){return 200;}
};
}
ARC
struct PageLoadingBadge {
  OBSERVER
  Page* page=nullptr;
  LoadingArc arc_;
  bool visible=false,motion_=false;
  int started_=0,value=-1;
  int64_t navigating_=0;
  bool pane_=false;
  std::u16string message_,name;
  ax::mojom::Role role=ax::mojom::Role::kProgressIndicator;
  void SetName(std::u16string text){name=text;}
  void SetRole(ax::mojom::Role r){role=r;}
  void SetBoundsRect(views::WebView& bounds){assert(host_.GetSource()==&bounds);}
  struct Timer {
    bool running=false;
    bool IsRunning(){return running;}
    void Stop(){running=false;}
    template<class... Args> void Start(Args...){running=true;}
  }tick_;
  auto* web_contents(){return page;}
  void Observe(Page* p){page=p;}
  void SetVisible(bool state){visible=state;}
  bool GetVisible(){return visible;}
  double Elapsed(){return 0;}
  void SetBounds(int x,int y,int,int){assert(x==144&&y==22);}
  void SchedulePaint(){}
  auto& GetViewAccessibility(){return *this;}
  void SetValue(int v){value=v;}
  void RemoveValue(){value=-1;}
  void Attach(views::WebView*);
  void Detach(views::WebView*);
  void Hide();
  void DidStartLoading();
  void DidStopLoading();
  void DidStartNavigation(content::NavigationHandle*);
  void DidFinishNavigation(content::NavigationHandle*);
  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus);
  void Refresh();
  void Tick();
};
METHODS
int main(){
  Page first,second;
  views::WebView web;
  PageLoadingBadge badge;
  badge.host_.view=&web;web.page=&first;badge.Attach(&web);
  assert(badge.visible&&badge.value==40);
  first.estimate=.8;badge.Refresh();assert(badge.tick_.running);
  first.estimate=.12;badge.DidStartLoading();
  assert(badge.arc_.Sweep(0)==.12&&!badge.tick_.running);
  first.estimate=1;badge.Refresh();assert(badge.value==-1&&badge.tick_.running);
  gfx::Animation::reduced=true;badge.Tick();assert(!badge.tick_.running&&badge.visible);
  web.page=&second;badge.Refresh();assert(!badge.visible);
  badge.Detach(&web);assert(!badge.page&&!badge.visible);
  badge.Attach(&web);assert(badge.visible&&badge.value==40);
  second.hidden=true;badge.Refresh();assert(!badge.visible);
  second.hidden=false;second.error=true;badge.Refresh();assert(!badge.visible);
  second.error=false;second.loading=false;badge.Refresh();assert(!badge.visible);
  gfx::Animation::reduced=false;
  // Parallel split and preview. A late completion for the replaced request
  // cannot reapply its percentage or clear another visible page's progress.
  views::WebView split;
  PageLoadingBadge pane;
  pane.pane_=true;
  pane.host_.view=&split;split.page=&first;first.estimate=.67;pane.Attach(&split);
  second.loading=true;second.pending=true;badge.DidStartLoading();
  assert(pane.value==67&&badge.value==-1&&badge.tick_.running);
  content::NavigationHandle old{51},replacement{52},subframe{53,false},same{54,true,true};
  pane.DidStartNavigation(&subframe);pane.DidStartNavigation(&same);
  assert(pane.value==67);
  pane.DidStartNavigation(&old);
  pane.DidStartNavigation(&replacement);
  pane.DidFinishNavigation(&old);
  first.estimate=.88;pane.Refresh();
  assert(pane.navigating_==52&&pane.value==-1&&pane.tick_.running);
  first.estimate=.31;pane.DidFinishNavigation(&replacement);
  assert(pane.value==31&&pane.arc_.Sweep(0)==.31&&!pane.tick_.running);
  second.loading=second.pending=false;badge.DidStopLoading();
  assert(!badge.visible&&!badge.tick_.running&&badge.value==-1&&pane.value==31);
  // Stop before a first commit can leave an initial placeholder. A real
  // committed blank document must never be covered by the empty message.
  first.initial=first.pending=true;
  pane.DidStartNavigation(&replacement);
  assert(pane.visible&&pane.tick_.running&&pane.value==-1);
  first.loading=false;pane.DidStopLoading();
  assert(first.pending&&pane.visible&&pane.name==u"No page loaded."&&pane.value==-1);
  assert(!pane.tick_.running);
  first.loading=true;pane.DidStartLoading();
  assert(pane.visible&&pane.name==u"Loading page"&&pane.tick_.running);
  first.loading=first.pending=false;pane.DidStopLoading();
  assert(pane.visible&&pane.name==u"No page loaded."&&!pane.tick_.running);
  assert(pane.role==ax::mojom::Role::kStaticText);
  first.initial=false;pane.Refresh();
  assert(!pane.visible&&pane.name==u"Loading page"&&pane.message_.empty());
  first.crashed=true;first.loading=true;
  pane.PrimaryMainFrameRenderProcessGone(base::TerminationStatus::kCrash);
  assert(pane.visible&&pane.name==u"This page stopped unexpectedly."&&!pane.tick_.running);
  second.crashed=true;badge.PrimaryMainFrameRenderProcessGone(base::TerminationStatus::kCrash);
  assert(!badge.visible); // previews own their separate error surface
  first.crashed=false;first.estimate=.51;pane.Refresh();
  assert(pane.visible&&pane.value==51&&pane.role==ax::mojom::Role::kProgressIndicator);
  first.hidden=true;pane.Refresh();
  assert(!pane.visible&&pane.value==-1&&!pane.tick_.running);
  first.hidden=false;first.estimate=0;pane.Refresh();assert(pane.tick_.running);
  first.destroyed=true;pane.Refresh();assert(!pane.visible&&!pane.tick_.running);
}
"""
        fixture = fixture.replace("ARC", arc).replace("OBSERVER", observer).replace("METHODS", methods)
        PEERS.BASE.LinksSettingsTests.compile_run(self, fixture)


if __name__ == "__main__":
    unittest.main()
