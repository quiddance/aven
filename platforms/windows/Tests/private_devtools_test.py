"""Exercise the private inspector's actual frontend isolation and retirement."""

import re
import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.glance_links_test import method

ROOT = Path(__file__).resolve().parents[3]


def main():
    source = (ROOT / "platforms/windows/chromium/private_devtools.h").read_text()
    source = re.sub(r"//[^\n]*", "", source)
    actual = method(source, "class PrivateDevToolsProfile final") + ";\n"
    actual += method(source, "inline PrivateDevToolsProfile::PrivateDevToolsProfile(")
    actual += method(source, "inline PrivateDevToolsProfile::~PrivateDevToolsProfile(")
    actual += method(source, "inline bool OpenPrivateDevTools(")
    harness = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <tuple>
#include <utility>
#include <vector>
#define FROM_HERE 0
namespace base {
template<class T> struct WeakPtr {
 T* p=nullptr; T* get() const{return p;} T* operator->() const{return p;}
 explicit operator bool() const{return p!=nullptr;}
};
struct SupportsUserData { struct Data {virtual ~Data()=default;}; };
template<class F,class... A> auto BindOnce(F f,A&&... a) {
 auto data=std::make_shared<std::tuple<F,std::decay_t<A>...>>(f,std::forward<A>(a)...);
 return [data]{std::apply([](auto& fn,auto&... args){std::invoke(fn,std::move(args)...);},*data);};
}
struct SingleThreadTaskRunner {
 std::vector<std::function<void()>> tasks;
 static SingleThreadTaskRunner* GetCurrentDefault(){static SingleThreadTaskRunner r;return &r;}
 void PostTask(int,std::function<void()> f){tasks.push_back(std::move(f));}
 void Run(){auto copy=std::exchange(tasks,{});for(auto& f:copy)f();}
};
}
struct Profile {
 bool otr=false,destroyed=false; Profile* parent=this; int creates=0;
 std::vector<std::unique_ptr<Profile>> children;
 struct OTRProfileID {static int CreateUniqueForDevTools(){return 1;}};
 static Profile* FromBrowserContext(Profile* p){return p;}
 bool IsOffTheRecord(){return otr;} Profile* GetOriginalProfile(){return parent;}
 base::WeakPtr<Profile> GetWeakPtr(){return {this};}
 Profile* GetOffTheRecordProfile(int id,bool create){
  assert(id==1&&create);++creates;auto child=std::make_unique<Profile>();
  child->otr=true;child->parent=this;children.push_back(std::move(child));return children.back().get();
 }
};
enum class ProfileKeepAliveOrigin{kDevToolsWindow};
int keeps=0;bool allow_keep=true;
struct ScopedProfileKeepAlive {
 ScopedProfileKeepAlive(){++keeps;} ~ScopedProfileKeepAlive(){--keeps;}
 static std::unique_ptr<ScopedProfileKeepAlive> TryAcquire(Profile* p,ProfileKeepAliveOrigin){
  assert(p&&!p->otr);return allow_keep?std::make_unique<ScopedProfileKeepAlive>():nullptr;
 }
};
struct ProfileDestroyer {static void DestroyOTRProfileWhenAppropriate(Profile* p){assert(p&&p->otr);p->destroyed=true;}};
namespace content {
struct WebContents {
 Profile* profile;std::unique_ptr<base::SupportsUserData::Data> data;
 explicit WebContents(Profile* p):profile(p){}
 Profile* GetBrowserContext(){return profile;} base::WeakPtr<WebContents> GetWeakPtr(){return {this};}
 void SetUserData(const int*,std::unique_ptr<base::SupportsUserData::Data> value){data=std::move(value);}
};
struct DevToolsAgentHost {
 WebContents* page;
 static std::shared_ptr<DevToolsAgentHost> GetOrCreateForTab(WebContents* p){return std::make_shared<DevToolsAgentHost>(DevToolsAgentHost{p});}
};
}
struct DevToolsToggleAction{};
enum class DevToolsOpenedByAction{kMainMenuOrMainShortcut};
struct DevToolsWindow {
 inline static std::unique_ptr<content::WebContents> frontend;
 inline static content::WebContents* target=nullptr;
 inline static bool fail=false;inline static int opens=0;
 static DevToolsWindow* Current(){static DevToolsWindow w;return frontend?&w:nullptr;}
 static DevToolsWindow* GetInstanceForInspectedWebContents(content::WebContents* p){return target==p?Current():nullptr;}
 static void OpenDevToolsWindowWithBundledFrontend(std::shared_ptr<content::DevToolsAgentHost> agent,Profile* p,DevToolsOpenedByAction){
  if(!fail){target=agent->page;frontend=std::make_unique<content::WebContents>(p);}
 }
 static DevToolsWindow* FindDevToolsWindow(content::DevToolsAgentHost* agent){return GetInstanceForInspectedWebContents(agent->page);}
 base::WeakPtr<content::WebContents> GetDevToolsWebContents(){return {frontend.get()};}
 static void OpenDevToolsWindow(content::WebContents* p,const DevToolsToggleAction&,DevToolsOpenedByAction){assert(p==target&&frontend);++opens;}
};
inline constexpr int kPrivateDevToolsProfile=0;
ACTUAL
int main(){
 auto* runner=base::SingleThreadTaskRunner::GetCurrentDefault();
 Profile parent,priv;priv.otr=true;priv.parent=&parent;
 content::WebContents page(&priv),regular(&parent);
 assert(!OpenPrivateDevTools(regular,{}));assert(parent.creates==0);
 allow_keep=false;assert(!OpenPrivateDevTools(page,{}));assert(parent.creates==0);
 allow_keep=true;assert(OpenPrivateDevTools(page,{}));assert(keeps==1&&parent.creates==1);
 auto* context=DevToolsWindow::frontend->profile;
 assert(context!=&priv&&context!=&parent&&context->otr&&context->parent==&parent);
 assert(OpenPrivateDevTools(page,{}));assert(parent.creates==1&&DevToolsWindow::opens==2);
 DevToolsWindow::frontend.reset();assert(!context->destroyed&&keeps==1);
 runner->Run();assert(context->destroyed&&keeps==0&&!priv.destroyed&&!parent.destroyed);
 DevToolsWindow::fail=true;assert(!OpenPrivateDevTools(page,{}));assert(parent.creates==2&&keeps==1);
 runner->Run();assert(parent.children.back()->destroyed&&keeps==0&&!priv.destroyed);
}
""".replace("ACTUAL", actual)
    with tempfile.TemporaryDirectory(prefix="aven-private-devtools-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(harness)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Private DevTools: isolated OTR frontend, reuse, deferred cleanup and failed-open retirement PASS")


if __name__ == "__main__":
    main()
