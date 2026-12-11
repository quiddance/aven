"""Exercise actual Windows credential origin, lifetime and consent guards."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body

ROOT = Path(__file__).resolve().parents[3]


def main(source: Path | None = None) -> None:
    text = (source or ROOT / "platforms/windows/chromium/password_prompt.h").read_text()
    methods = "\n".join(
        body(text, signature)
        for signature in [
            "static bool AllowsCredentials(",
            "bool Current() const",
            "bool CanSave() const",
            "void Shown()",
            "void Respond(bool save)",
        ]
    )
    harness = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <string>
namespace base { struct TimeTicks { static inline int now=1000; static int Now(){return now;} }; int Milliseconds(int v){return v;} }
struct URL { std::string text="https://fixture/"; auto spec() const {return text;} };
namespace url { struct Origin { std::string text="https://fixture/"; static Origin Create(URL u){return {u.text};} URL GetURL() const{return {text};} bool opaque() const{return text.empty();} std::string scheme() const{return text.substr(0,text.find(':'));} bool operator==(const Origin&) const=default; }; }
struct Frame { bool live=true,error=false;url::Origin origin; bool IsRenderFrameLive(){return live;}bool IsErrorDocument(){return error;}auto GetLastCommittedOrigin(){return origin;} };
struct Profile {bool regular=true,otr=false;static Profile* FromBrowserContext(Profile* p){return p;}bool IsRegularProfile()const{return regular;}bool IsOffTheRecord()const{return otr;}};
struct Controller {bool pending=false;bool GetPendingEntry(){return pending;}};
namespace content {struct WebContents {bool registered=true,destroying=false,crashed=false,secure=true;Frame* frame;Profile* profile;Controller controller;Frame* GetPrimaryMainFrame(){return frame;}Profile* GetBrowserContext(){return profile;}bool IsBeingDestroyed(){return destroying;}bool IsCrashed(){return crashed;}auto& GetController(){return controller;} };}
namespace security_state {constexpr int SECURE=1;}
namespace chrome_security_state {int GetSecurityLevel(content::WebContents* p){return p->secure?1:0;}}
struct Document {Frame* frame; Frame* AsRenderFrameHostIfValid()const{return frame;}};
namespace password_manager {struct PasswordForm {enum class Store{kProfileStore,kAccountStore};};}
struct Form { bool blocked=false;URL url;struct Credentials{std::string signon_realm="https://fixture/";} pending;password_manager::PasswordForm::Store store=password_manager::PasswordForm::Store::kProfileStore;int* saves;std::function<void()> retire;bool IsBlocklisted(){return blocked;}auto GetURL(){return url;}auto& GetPendingCredentials(){return pending;}auto GetPasswordStoreForSaving(Credentials&){return store;}void Save(){++*saves;if(retire)retire();}};
struct ChromePasswordManagerClient {static inline bool exists=true,enabled=true;static ChromePasswordManagerClient* FromWebContents(content::WebContents*){static ChromePasswordManagerClient c;return exists?&c:nullptr;}bool IsSavingAndFillingEnabled(url::Origin){return enabled;}};
struct Prompt {
 std::shared_ptr<content::WebContents> page_;std::unique_ptr<Form> form_;Document document_{};url::Origin origin_;bool shown_=false;int shown_at_=0;
 static bool Get(content::WebContents* p){return p && p->registered;}
 void Reset(){form_.reset();shown_=false;}
 METHODS
};
int main(){
 for(int scenario=0;scenario<25;++scenario){
  base::TimeTicks::now=1000;ChromePasswordManagerClient::enabled=true;ChromePasswordManagerClient::exists=true;
  Profile profile;Frame frame,other;int saves=0;auto page=std::make_shared<content::WebContents>();page->frame=&frame;page->profile=&profile;
  auto p=std::make_unique<Prompt>();p->page_=page;p->document_={&frame};p->form_=std::make_unique<Form>();p->form_->saves=&saves;
  assert(p->Current());p->Shown();assert(!p->CanSave());p->Respond(true);assert(saves==0);base::TimeTicks::now+=500;assert(p->CanSave());
  if(scenario==1)page->registered=false;
  if(scenario==2)page->profile=nullptr;
  if(scenario==3)profile.regular=false;
  if(scenario==4)profile.otr=true;
  if(scenario==5)page->destroying=true;
  if(scenario==6)page->crashed=true;
  if(scenario==7)frame.live=false;
  if(scenario==8)frame.error=true;
  if(scenario==9)p->origin_.text="";
  if(scenario==10)p->origin_.text="http://fixture/";
  if(scenario==11)frame.origin.text="https://other/";
  if(scenario==12)page->secure=false;
  if(scenario==13)p->document_.frame=nullptr;
  if(scenario==14)page->frame=&other;
  if(scenario==15)page->controller.pending=true;
  if(scenario==16)p->form_->blocked=true;
  if(scenario==17)p->form_->url.text="https://other/";
  if(scenario==18)p->form_->pending.signon_realm="https://other/";
  if(scenario==19)p->form_->store=password_manager::PasswordForm::Store::kAccountStore;
  if(scenario==20)ChromePasswordManagerClient::enabled=false;
  if(scenario==21)ChromePasswordManagerClient::exists=false;
  if(scenario==22)p->shown_=false;
  if(scenario==23)--base::TimeTicks::now;
  if(scenario==24)p->form_->retire=[&]{p.reset();};
  p->Respond(true);assert(saves==((scenario==0||scenario==24)?1:0));
  if(scenario==24)assert(!p);
  if(p){p->Respond(true);assert(saves==(scenario==0?1:0));}
 }
 Profile profile;Frame frame;int saves=0;Prompt p;p.page_=std::make_shared<content::WebContents>();p.page_->profile=&profile;p.page_->frame=&frame;p.document_={&frame};p.form_=std::make_unique<Form>();p.form_->saves=&saves;p.Shown();p.Respond(false);assert(saves==0&&!p.form_);
}
""".replace("METHODS", methods)
    with tempfile.TemporaryDirectory(prefix="aven-password-prompt-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Password guards: HTTPS/top-origin/profile/store, stale document, consent timing and reentrant save PASS")


if __name__ == "__main__":
    main()
