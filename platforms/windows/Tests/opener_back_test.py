"""Exercise the actual opener-Back admission and close-consent checks."""

import importlib.util
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


def main():
    desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    actual = "\n".join(
        PEERS.method(desktop, signature).replace("Desktop::", "")
        for signature in (
            "bool Desktop::CanGoBack(",
            "bool Desktop::IsBackOpenerAvailable(",
            "content::WebContents* Desktop::BackOpener(",
            "void Desktop::BackToOpener(",
            "bool Desktop::IsCurrentSelectedClose(",
        )
    )
    source = r"""
#include <cassert>
#include <memory>
#include <optional>
#include <set>
#include <string>
#define BUILDFLAG(x) 1
namespace base {template<class T>struct WeakPtr {
  T*p=nullptr;T*get()const{return p;}T*operator->()const{return p;}
  operator bool()const{return p;}void reset(){p=nullptr;}
};}
namespace content {
struct Document {int*frame=nullptr;int*AsRenderFrameHostIfValid()const{return frame;}};
struct Controller {
  bool history=false,pending=false,committed=true;
  bool CanGoBack(){return history;}
  bool GetLastCommittedEntry(){return committed;}
  bool GetPendingEntry(){return pending;}
};
struct WebContents;
}
struct TabState {
  std::string id="child",space_id="space";
  bool close_committed=false,pending_web_navigation=false,back_close_requested=false;
  base::WeakPtr<content::WebContents>back_opener;
  std::optional<content::Document>selected_close_document;
  static TabState*Get(content::WebContents*);
};
namespace content {
struct WebContents {
  void*owner=nullptr;bool destroyed=false,accessible=true;int frame=1;
  Controller controller;TabState state;
  int profile=1;int GetBrowserContext(){return profile;}
  void*GetDelegate(){return owner;}bool IsBeingDestroyed(){return destroyed;}
  Controller&GetController(){return controller;}
  int*GetPrimaryMainFrame(){return &frame;}
  base::WeakPtr<WebContents>GetWeakPtr(){return {this};}
};
}
TabState*TabState::Get(content::WebContents*p){return &p->state;}
constexpr int AVEN_SELECTED_CLOSE_TAB=1;
struct Workspace {int action=AVEN_SELECTED_CLOSE_TAB;
  bool matches=true;
  bool MatchesOpener(int*,const std::string&tab,const std::string&parent){
    return matches&&tab=="child"&&parent=="parent";
  }
  int SelectedCloseAction(int*,const std::string&,bool,bool){return action;}};
struct Desktop {
  content::WebContents child,opener;
  content::WebContents*active_=&child;
  base::WeakPtr<content::WebContents>retiring_profile_page_;
  std::unique_ptr<Workspace>swift_workspace_=std::make_unique<Workspace>();
  std::unique_ptr<int>regular_window_;
  std::set<content::WebContents*>tab_closes_;
  bool foreground=true,command=false,ready=true,close_accepted=true;
  int closes=0;
  struct Factory{bool GetWeakPtr(){return true;}}weak_;
  Desktop(){opener.state.id="parent";child.owner=opener.owner=this;child.state.back_opener={&opener};}
  bool InActiveSpace(content::WebContents*p)const{return p->owner==this&&p->state.space_id=="space";}
  bool IsWorkspacePageAccessible(content::WebContents*p)const{return p->accessible;}
  bool CanTraversePageFocus()const{return ready&&tab_closes_.empty();}
  bool RegularWindowHasForeground()const{return foreground;}
  bool IsCommandBarOpen()const{return command;}
  void RequestTabClose(content::WebContents*p,bool selected){
    ++closes;assert(selected&&p==active_&&p->state.back_close_requested);
    if(close_accepted){tab_closes_.insert(p);p->state.selected_close_document=content::Document{p->GetPrimaryMainFrame()};}
  }
  ACTUAL
};
int main(){
  Desktop d;assert(d.CanGoBack(&d.child));
  d.child.controller.history=true;assert(d.CanGoBack(&d.child));
  assert(!d.BackOpener(&d.child));d.BackToOpener();assert(d.closes==0);
  d.child.controller.history=false;d.BackToOpener();
  assert(d.closes==1&&d.IsCurrentSelectedClose(&d.child));
  d.opener.destroyed=true;assert(!d.IsCurrentSelectedClose(&d.child));
  d.opener.destroyed=false;d.child.controller.pending=true;
  assert(!d.IsCurrentSelectedClose(&d.child));d.child.controller.pending=false;
  d.child.state.selected_close_document=content::Document{};
  assert(!d.IsCurrentSelectedClose(&d.child));
  const auto refused=[](auto change){Desktop x;change(x);
    assert(!x.CanGoBack(&x.child));x.BackToOpener();assert(x.closes==0);};
  refused([](auto&x){x.child.state.back_opener.reset();});
  refused([](auto&x){x.child.state.back_opener={&x.child};});
  refused([](auto&x){x.opener.destroyed=true;});
  refused([](auto&x){x.opener.profile=2;});
  refused([](auto&x){x.swift_workspace_->matches=false;});
  refused([](auto&x){x.opener.state.id="replacement";});
  Desktop moved;moved.BackToOpener();moved.swift_workspace_->matches=false;
  assert(!moved.IsCurrentSelectedClose(&moved.child));
  refused([](auto&x){x.opener.owner=nullptr;});
  refused([](auto&x){x.opener.state.space_id="other";});
  refused([](auto&x){x.opener.accessible=false;});
  refused([](auto&x){x.opener.state.close_committed=true;});
  refused([](auto&x){x.tab_closes_.insert(&x.opener);});
  refused([](auto&x){x.retiring_profile_page_={&x.opener};});
  refused([](auto&x){x.child.controller.committed=false;});
  refused([](auto&x){x.child.controller.pending=true;});
  refused([](auto&x){x.child.state.close_committed=true;});
  refused([](auto&x){x.child.state.pending_web_navigation=true;});
  refused([](auto&x){x.swift_workspace_->action=0;});
  refused([](auto&x){x.active_=&x.opener;});
  Desktop canceled;canceled.close_accepted=false;canceled.BackToOpener();
  assert(canceled.closes==1&&!canceled.child.state.back_close_requested);
  Desktop blocked;blocked.foreground=false;blocked.BackToOpener();assert(blocked.closes==0);
  blocked.foreground=true;blocked.command=true;blocked.BackToOpener();assert(blocked.closes==0);
  // Regular navigation history remains usable without an opener.
  Desktop normal;normal.child.state.back_opener.reset();normal.child.controller.history=true;
  assert(normal.CanGoBack(&normal.child));
}
""".replace("ACTUAL", actual)

    window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    mouse = PEERS.method(window, "class OpenerMouseBack final")
    source += r"""
#include <utility>
#include <functional>
namespace blink {
namespace mojom {
enum class InputEventResultState {kConsumed,kNotConsumed,kIgnored,kNoConsumerExists,kUnknown};
enum class InputEventResultSource {kMainThread};
}
struct WebInputEvent {
  enum class Type {kMouseUp,kMouseDown};
  Type type=Type::kMouseUp;
  int timestamp=5;
  Type GetType()const{return type;}
  int TimeStamp()const{return timestamp;}
};
struct WebPointerProperties {enum class Button{kBack,kForward};};
struct WebMouseEvent:WebInputEvent{
  WebPointerProperties::Button button=WebPointerProperties::Button::kBack;
};
}
namespace base {
using TimeTicks=int;
struct OnceClosure {
  std::function<void()> callback;
  void Reset(){callback={};}
  operator bool()const{return bool(callback);}
  void Run(){callback();}
};
template<class S,class O>struct ScopedMultiSourceObservation{
  O*observer;
  std::set<S*>sources;
  bool IsObservingSource(S*s){return sources.contains(s);}
  void AddObservation(S*s){assert(sources.insert(s).second);}
  void RemoveObservation(S*s){assert(sources.erase(s));}
  void RemoveAllObservations(){sources.clear();}
};
}
namespace content {
struct RenderWidgetHost{
  struct InputEventObserver{
    virtual void OnInputEventAck(const RenderWidgetHost&,blink::mojom::InputEventResultSource,
          blink::mojom::InputEventResultState,const blink::WebInputEvent&)=0;
  };
};
struct RenderWidgetHostObserver{virtual void RenderWidgetHostDestroyed(RenderWidgetHost*)=0;};
struct RenderFrameHost;
struct WeakDocumentPtr{
  RenderFrameHost*frame=nullptr;
  RenderFrameHost*AsRenderFrameHostIfValid()const{return frame;}
};
struct RenderFrameHost{
  RenderWidgetHost widget;
  WeakDocumentPtr GetWeakDocumentPtr(){return {this};}
  RenderWidgetHost*GetRenderWidgetHost(){return &widget;}
  template<class F>void ForEachRenderFrameHost(F f){f(this);f(this);}
};
struct MousePage{
  RenderFrameHost frame,other;
  RenderFrameHost*current=&frame;
  base::WeakPtr<MousePage>GetWeakPtr(){return {this};}
  RenderFrameHost*GetPrimaryMainFrame(){return current;}
};
}
ACTUAL_MOUSE;
int TestMouse(){
  OpenerMouseBack mouse;
  content::MousePage page,other;
  int count=0;
  auto release=[&](content::MousePage&p){mouse.Release(p,5,{[&]{count++;}});};
  using State=blink::mojom::InputEventResultState;
  blink::WebMouseEvent event;
  auto ack=[&](State result){
    static_cast<content::RenderWidgetHost::InputEventObserver&>(mouse).OnInputEventAck(
      page.frame.widget,blink::mojom::InputEventResultSource::kMainThread,result,event);
  };
  release(page);ack(State::kNotConsumed);assert(!count);
  mouse.Press(page);release(other);ack(State::kNotConsumed);assert(!count);
  mouse.Press(page);page.current=&page.other;release(page);ack(State::kNotConsumed);assert(!count);
  for(auto result:{State::kConsumed,State::kUnknown,State::kIgnored,State::kNoConsumerExists}){
    mouse.Press(page);release(page);ack(result);ack(State::kNotConsumed);assert(!count);
  }
  mouse.Press(page);release(page);event.timestamp=4;ack(State::kNotConsumed);assert(!count);
  event.timestamp=5;event.button=blink::WebPointerProperties::Button::kForward;
  ack(State::kNotConsumed);assert(!count);
  event.button=blink::WebPointerProperties::Button::kBack;
  ack(State::kNotConsumed);ack(State::kNotConsumed);assert(count==1);
  mouse.Press(page);release(page);mouse.Reset();ack(State::kNotConsumed);assert(count==1);
  return 0;
}
""".replace("ACTUAL_MOUSE", mouse.replace("content::WebContents", "content::MousePage"))
    source = source.replace("int main(){", "int TestMouse();\nint main(){TestMouse();")
    with tempfile.TemporaryDirectory(prefix="aven-opener-back-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Opener Back: history precedence, exact owner/Space, stale target and close-consent guards PASS")


if __name__ == "__main__":
    main()
