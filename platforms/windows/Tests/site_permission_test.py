"""Exercise the actual Windows permission decision/lifetime guards."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source: Path | None = None) -> None:
    source = source or ROOT / "platforms/windows/chromium/site_permission.h"
    text = source.read_text()
    methods = "\n".join(
        body(text, signature)
        for signature in [
            "bool Current() const",
            "bool AllowsOnce() const",
            "bool CanDecide() const",
            "void Shown()",
            "void Respond(int decision)",
        ]
    )
    harness = r"""
#include <cassert>
#include <memory>
#include <optional>
#include <variant>
#include <vector>
namespace base { struct TimeTicks { static int Now() { return now; } static inline int now = 0; }; int Milliseconds(int n) { return n; } }
namespace url { struct Origin { static int Create(int n) { return n; } }; }
enum class ContentSettingsType { NORMAL, GEOLOCATION_WITH_OPTIONS };
struct GeolocationPromptOptions { int accuracy; };
using PromptOptions = std::variant<std::monostate, GeolocationPromptOptions>;
struct Frame {
 int origin = 1; bool active = true; Frame* parent = nullptr;
 int GetLastCommittedOrigin() { return origin; }
 bool IsActive() { return active; }
 Frame* GetMainFrame() { return parent ? parent : this; }
};
struct Document { Frame* frame; Frame* AsRenderFrameHostIfValid() const { return frame; } };
struct Page { Frame* frame; Frame* GetPrimaryMainFrame() { return frame; } };
struct Request { int type = 1; int request_type() { return type; } ContentSettingsType GetContentSettingsType() { return type == 3 ? ContentSettingsType::GEOLOCATION_WITH_OPTIONS : ContentSettingsType::NORMAL; } };
namespace permissions {
std::optional<int> RequestTypeToContentSettingsType(int n) { return n < 0 ? std::nullopt : std::make_optional(n); }
struct PermissionUtil { static bool DoesSupportTemporaryGrants(int n) { return n == 1 || n == 3; } };
}
struct Prompt;
struct Delegate {
 Prompt* current = nullptr; int origin = 1, response = -1, calls = 0, shown = 0, dismiss_on_close = 0, decided = 0, accuracy = -1;
 std::vector<std::unique_ptr<Request>> requests;
 std::unique_ptr<Prompt>* retire = nullptr;
 Prompt* GetCurrentPrompt() { return current; }
 auto& Requests() { return requests; }
 int GetEmbeddingOrigin() { return origin; }
 int GetInitialGeolocationAccuracySelection() { return 42; }
 void SetPromptShown() { ++shown; }
 void SetDismissOnTabClose() { ++dismiss_on_close; }
 void SetDecisionTime() { ++decided; }
 void Reply(int, const PromptOptions&);
 void Accept(const PromptOptions& p) { Reply(1,p); }
 void AcceptThisTime(const PromptOptions& p) { Reply(2,p); }
 void Deny(const PromptOptions& p) { Reply(3,p); }
 void Dismiss(const PromptOptions& p) { Reply(0,p); }
};
struct Prompt {
 Page* page_ = nullptr; Document document_{}, requester_{}; bool state_ = true; std::shared_ptr<Delegate> delegate_;
 bool answered_ = false, shown_ = false; int shown_at_ = 0;
 METHODS
};
void Delegate::Reply(int value, const PromptOptions& p) {
 response=value; ++calls;
 if(auto* g=std::get_if<GeolocationPromptOptions>(&p)) accuracy=g->accuracy;
 if(retire) retire->reset();
}
int main() {
 for(int scenario=0;scenario<16;++scenario) {
  base::TimeTicks::now=1000;
  Frame frame,other; Page page{&frame}; auto d=std::make_shared<Delegate>();d->requests.push_back(std::make_unique<Request>());
  auto p=std::make_unique<Prompt>();p->page_=&page;p->document_={&frame};p->delegate_=d;d->current=p.get();
  p->requester_={&other};
  assert(!p->Current());
  other.parent=&frame;
  assert(p->Current());
  other.active=false;
  assert(!p->Current());
  other.active=true;
  p->requester_.frame=nullptr;
  assert(!p->Current());
  p->requester_={&frame};
  assert(p->Current()); p->Shown();assert(d->shown==1 && d->dismiss_on_close==1);
  assert(!p->CanDecide());p->Respond(1);assert(d->calls==0);
  base::TimeTicks::now+=500;assert(p->CanDecide());
  if(scenario==1)p->page_=nullptr;
  if(scenario==2)p->document_.frame=nullptr;
  if(scenario==3)p->state_=false;
  if(scenario==4)p->delegate_.reset();
  if(scenario==5)d->current=nullptr;
  if(scenario==6)d->requests.clear();
  if(scenario==7)page.frame=&other;
  if(scenario==8)d->origin=2;
  if(scenario==9)p->shown_=false;
  if(scenario==10)p->answered_=true;
  if(scenario==11)d->requests.front()->type=0;
  if(scenario==12)d->requests.front()->type=-1;
  if(scenario==13)d->requests.front()->type=3;
  if(scenario==14)d->retire=&p;
  if(scenario==15)base::TimeTicks::now-=1;
  p->Respond(2);
  const bool accepted=scenario==0||scenario==13||scenario==14;
  assert(d->calls==(accepted?1:0));
  if(scenario==13)assert(d->accuracy==42);
  if(scenario==14)assert(!p);
  if(p && accepted){p->Respond(1);p->Respond(0);assert(d->calls==1);}
 }
 for(int decision : {0,1,3,4,-1}) {
  Frame frame;Page page{&frame};auto d=std::make_shared<Delegate>();d->requests.push_back(std::make_unique<Request>());
  Prompt p;p.page_=&page;p.document_={&frame};p.requester_={&frame};p.delegate_=d;d->current=&p;p.Shown();base::TimeTicks::now+=500;
  p.Respond(decision);assert(d->calls==((decision>=0&&decision<=3)?1:0));if(d->calls)assert(d->response==decision);
 }
}
""".replace("METHODS", methods)
    with tempfile.TemporaryDirectory(prefix="aven-site-permission-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print(
        "Permission guards: stale document/delegate/origin, timing, once, single response and synchronous retirement PASS"
    )


if __name__ == "__main__":
    main()
