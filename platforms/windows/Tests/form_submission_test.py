"""Check Autofill callback ownership before the local consent dialog opens."""

import subprocess
import tempfile
from pathlib import Path

from platforms.windows.Tests.application_quit_test import body


def main() -> None:
    source = (Path(__file__).parents[1] / "chromium/window.cc").read_text()
    methods = "\n".join(
        body(source, signature)
        for signature in (
            "void FormSubmission::DidStartNavigation(",
            "void FormSubmission::DidFinishNavigation(",
            "bool FormSubmission::Current() const",
        )
    )
    harness = r"""
#include <cassert>
struct Frame {
 Frame* GetWeakDocumentPtr(){return this;}
};
struct Document {
 Frame* frame=nullptr;
 Frame* AsRenderFrameHostIfValid() const {return frame;}
 void operator=(Frame* f){frame=f;}
};
struct Owner {int window=1; int generation=1; bool operator==(const Owner&)const=default;};
struct Page {
 Frame* frame;
 Owner owner{};
 Frame* GetPrimaryMainFrame(){return frame;}
};
namespace WindowsWindow {
struct Result {Owner key;};
Result TrustTarget(Page* p){return {p->owner};}
}
namespace content {
struct NavigationHandle {
 bool form=true, committed=true, error=false, main=true, same=false;
 int initiator=1,url=1;
 int GetInitiatorOrigin(){return initiator;}
 bool IsInPrimaryMainFrame(){return main;}
 bool IsSameDocument(){return same;}
 bool IsFormSubmission(){return form;}
 bool HasCommitted(){return committed;}
 bool IsErrorPage(){return error;}
 int GetURL(){return url;}
};
}
struct Origin {
 operator int()const{return 1;}
 bool IsSameOriginWith(int url)const{return url==1;}
};
struct FormSubmission {
 Page* page;
 Origin origin{};
 Document document_{};
 Owner owner_{};
 bool invalid_=false, started_=false, committed_=false;
 Page* web_contents()const{return page;}
 void DidStartNavigation(content::NavigationHandle*);
 void DidFinishNavigation(content::NavigationHandle*);
 bool Current()const;
};
METHODS
int main(){
 for(int i=0;i<11;++i){
  Frame source,target;
  Page page{&source};
  FormSubmission pending{&page};
  pending.document_=&source;
  assert(pending.Current());
  content::NavigationHandle nav;
  if(i==1)nav.url=2;
  if(i==2)nav.initiator=2;
  if(i==3)nav.form=false;
  if(i==4)nav.error=true;
  if(i==5)nav.committed=false;
  pending.DidStartNavigation(&nav);
  if(i==6)pending.DidStartNavigation(&nav);
  page.frame=&target;
  pending.DidFinishNavigation(&nav);
  if(i==7)page.owner.generation++;
  if(i==8)page.frame=&source;
  if(i==9)pending.page=nullptr;
  if(i==10)pending.DidFinishNavigation(&nav);
  assert(pending.Current()==(i==0));
 }
}
""".replace("METHODS", methods)
    with tempfile.TemporaryDirectory(prefix="aven-form-") as directory:
        exe = Path(directory) / "test"
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", "-x", "c++", "-", "-o", exe],
            input=harness,
            text=True,
            check=True,
        )
        subprocess.run([exe], check=True)
    print("Local form ownership and submission guards PASS")


if __name__ == "__main__":
    main()
