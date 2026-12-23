"""Check the pending-profile error presentation with controlled document peers."""

from __future__ import annotations

import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main() -> None:
    desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    header = (ROOT / "platforms/macos/chromium/embedder/aven_error_page.h").read_text()
    start = desktop.index("  void TrackPendingProfileError(")
    guards = desktop[start : desktop.index("#endif", start)].replace(" override", "")
    start = desktop.index("  void DidFinishNavigation(", start)
    commit = desktop[start : desktop.index("#endif", start)].replace("#if BUILDFLAG(IS_WIN)", "")
    start = window.index("  void PresentPendingProfileError(")
    adapter = window[start : window.index("  void ShowRendererProfileWarning()", start)].replace(" override", "")
    peers = r"""
#include <cassert>
#include <iostream>
#include <memory>
#include <optional>
#include <string>
#include <vector>
namespace net {
enum { OK, ERR_ABORTED, ERR_CERT_INVALID, ERR_CLIENT_CERT, ERR_BLOCKED, ERR_TIMEOUT };
bool IsCertificateError(int n){return n==ERR_CERT_INVALID;}
bool IsClientCertificateError(int n){return n==ERR_CLIENT_CERT;}
bool IsRequestBlockedError(int n){return n==ERR_BLOCKED;}
}
namespace base {
using Value=std::string;
std::optional<std::string> WriteJson(Value v){return "\""+v+"\"";}
std::string WideToUTF8(std::wstring w){return {w.begin(),w.end()};}
std::u16string UTF8ToUTF16(std::string s){return {s.begin(),s.end()};}
}
constexpr int ISOLATED_WORLD_ID_CHROME_INTERNAL=7;
namespace content {
struct RenderFrameHost {
  bool error=true,live=true,active=true;
  int generation=1, calls=0;
  std::string script;
  bool IsActive()const{return active;}
  bool IsErrorDocument()const{return error;}
  bool IsRenderFrameLive()const{return live;}
  void ExecuteJavaScriptInIsolatedWorld(std::u16string text,std::nullptr_t,int world){
    assert(world==ISOLATED_WORLD_ID_CHROME_INTERNAL);
    ++calls;script.assign(text.begin(),text.end());
  }
  struct Document {
    RenderFrameHost* frame=nullptr;
    int generation=0;
    RenderFrameHost* AsRenderFrameHostIfValid()const{
      return frame && frame->generation==generation?frame:nullptr;
    }
  };
  Document GetWeakDocumentPtr(){return {this,generation};}
};
struct NavigationHandle {
  RenderFrameHost* frame;
  int id=9, error=net::ERR_TIMEOUT;
  bool same=false,failed=true,post=false,web=true,main=true,committed=true;
  bool IsInPrimaryMainFrame()const{return main;}
  bool HasCommitted()const{return committed;}
  int GetNavigationId()const{return id;}
  bool IsSameDocument()const{return same;}
  bool IsErrorPage()const{return failed;}
  bool IsPost()const{return post;}
  std::string GetRequestMethod()const{return post?"POST":"GET";}
  const auto& GetURL()const{return *this;}
  bool SchemeIsHTTPOrHTTPS()const{return web;}
  int GetNetErrorCode()const{return error;}
  auto* GetRenderFrameHost()const{return frame;}
};
}
struct Page {
  content::RenderFrameHost* frame;
  void* owner;
  bool pending=false;
  auto* GetPrimaryMainFrame()const{return frame;}
  auto* GetDelegate()const{return owner;}
  const auto& GetController()const{return *this;}
  bool GetPendingEntry()const{return pending;}
};
namespace security_interstitials {
struct SecurityInterstitialTabHelper {
  static inline bool blocked=false;
  static auto* FromWebContents(Page*){static SecurityInterstitialTabHelper helper;return &helper;}
  bool HasPendingOrActiveInterstitial()const{return blocked;}
};
}
struct Owner {
  bool accessible=true,bound=true;
  bool IsWorkspacePageAccessible(Page*)const{return accessible;}
  struct Shortcut {std::string command,key;int modifiers;};
  std::optional<std::vector<Shortcut>> BrowserShortcuts(int scope)const{
    assert(!scope);
    if(!bound)return std::nullopt;
    return std::vector<Shortcut>{{"other","a",0},{"reload","q",1}};
  }
  struct Binding {int action;std::u16string key;int modifiers;};
  static std::wstring DesktopShortcutText(Binding b){
    assert(b.key==u"q" && b.modifiers==1);
    return L"Ctrl+Q";
  }
  ADAPTER
};
struct Tab {
  Page* page;
  std::shared_ptr<Owner> desktop_,pending_profile_error_owner_;
  content::RenderFrameHost::Document pending_profile_error_;
  bool pending_web_navigation=true,attempted_pending_load=true,close_committed=false;
  int pending_navigation_id=9,navigation_id=9;
  auto* web_contents()const{return page;}
  GUARDS
  COMMIT
  }
};
int main(){
  using namespace security_interstitials;
  for(int i=0;i<24;++i){
    content::RenderFrameHost frame,other;
    content::NavigationHandle nav{&frame};
    auto owner=std::make_shared<Owner>();
    Page page{&frame,owner.get()};
    Tab tab{&page,owner};
    if(i==1)owner->bound=false;
    if(i==2)tab.pending_web_navigation=false;
    if(i==3)nav.error=net::ERR_CERT_INVALID;
    if(i==4)nav.error=net::ERR_CLIENT_CERT;
    if(i==5)nav.error=net::ERR_BLOCKED;
    if(i==6)nav.error=net::ERR_ABORTED;
    if(i==7)nav.main=false;
    if(i==8)nav.committed=false;
    if(i==9)nav.post=true;
    if(i==10)nav.web=false;
    if(i==11)nav.failed=false;
    if(i==12)nav.id++;
    if(i==13)nav.same=true;
    tab.DidFinishNavigation(&nav);
    if(i==14)++frame.generation;
    if(i==15)++tab.navigation_id;
    if(i==16)owner->accessible=false;
    if(i==17)page.pending=true;
    if(i==18)page.frame=&other;
    if(i==19)page.owner=nullptr;
    if(i==20)frame.error=false;
    if(i==21)tab.close_committed=true;
    if(i==22){tab.desktop_=std::make_shared<Owner>();page.owner=tab.desktop_.get();}
    SecurityInterstitialTabHelper::blocked=i==23;
    tab.DOMContentLoaded(&other);
    tab.DOMContentLoaded(&frame);
    tab.DOMContentLoaded(&frame);
    assert(other.calls==0 && frame.calls==(i<2?1:0));
    assert(tab.pending_navigation_id==9 && tab.pending_web_navigation==(i!=2));
    if(i<2)std::cout<<frame.script<<"\n---\n";
  }
}
"""
    source = (
        peers.replace("ADAPTER", adapter).replace("GUARDS", guards).replace("COMMIT", commit.replace(" override", ""))
    )
    with tempfile.TemporaryDirectory(prefix="aven-pending-profile-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        scripts = subprocess.check_output([str(path / "test")], text=True).split("\n---\n")
    document_script = header.split("<script>", 1)[1].split("</script>", 1)[0]
    fixture = r"""
const assert=require("node:assert/strict"), vm=require("node:vm");
const [bound,unbound,documentScript]=JSON.parse(require("node:fs").readFileSync(0,"utf8"));
for (const [script,label] of [[bound,"Ctrl+Q"],[unbound,"Reselect this tab"]]) {
  const nodes={reload:{style:{},addEventListener(){},after(note){this.hint=note.textContent}},
               code:{},heading:{},explanation:{}};
  const document={
    title:"Other error",getElementById:id=>nodes[id],createElement:name=>({}),
    querySelector:key=>key.endsWith("button#reload")?nodes.reload:nodes.code
  };
  const window={};
  vm.runInNewContext(documentScript,{document,window});
  vm.runInNewContext(script,{document});
  assert.equal(nodes.reload.hint,undefined);
  document.title="Page unavailable — Aven";
  vm.runInNewContext(script,{document});
  window.updateForDnsProbe({errorCode:"DNS_PROBE_FINISHED_NO_INTERNET",reloadButton:{}});
  assert.equal(nodes.heading.textContent,"You’re offline");
  assert.equal(nodes.reload.hidden,false);
  assert.equal(nodes.reload.disabled,true);
  assert.equal(nodes.reload.style.display,"none");
  assert(nodes.reload.hint.includes(label));
}
"""
    subprocess.run(["node", "-e", fixture], input=json.dumps([*scripts[:2], document_script]), text=True, check=True)
    print("Pending profile error document, owner, interstitial exclusions, shortcut and DNS refresh passed")


if __name__ == "__main__":
    main()
