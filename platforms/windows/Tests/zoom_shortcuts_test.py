"""Exercise the actual fixed Windows zoom route, including owner revalidation."""

import importlib.util
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


def main():
    window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    actual = PEERS.method(window, "bool PreTranslateZoom(const MSG&")
    source = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <string>
using HWND=int;
constexpr int WM_KEYDOWN=256,VK_CONTROL=17,VK_SHIFT=16,VK_MENU=18,
  VK_LWIN=91,VK_RWIN=92,VK_OEM_PLUS=187,VK_ADD=107,VK_OEM_MINUS=189,
  VK_SUBTRACT=109,VK_NUMPAD0=96;
struct MSG {int message=WM_KEYDOWN,wParam=VK_OEM_PLUS,hwnd=1;};
int keys[256]={},foreground=1,capture=0;
int GetKeyState(int k){return keys[k];}int GetCapture(){return capture;}
bool IsChild(HWND owner,HWND child){return owner==1&&child==2;}
bool IsWindowEnabled(HWND){return true;}HWND GetForegroundWindow(){return foreground;}
template<class T>struct Weak {T*p;T*get()const{return p;}T*operator->()const{return p;}
  operator bool()const{return p;}};
struct Frame;
struct Document {Frame*p;Frame*AsRenderFrameHostIfValid()const{return p;}};
struct Frame {bool live=true;bool IsRenderFrameLive(){return live;}
  Document GetWeakDocumentPtr(){return {this};}};
struct Page {Frame frame;Frame*GetPrimaryMainFrame(){return &frame;}
  Weak<Page>GetWeakPtr(){return {this};}};
namespace content {enum PageZoom {PAGE_ZOOM_IN,PAGE_ZOOM_OUT,PAGE_ZOOM_RESET};}
namespace javascript_dialogs {struct AppModalDialogQueue {bool modal=false;
  static AppModalDialogQueue*GetInstance(){static AppModalDialogQueue q;return &q;}
  bool HasActiveDialog(){return modal;}};}
namespace zoom {
int calls=0;Page*target=nullptr;content::PageZoom last=content::PAGE_ZOOM_RESET;
struct ZoomController {enum {ZOOM_MODE_DEFAULT,ZOOM_MODE_ISOLATED,ZOOM_MODE_DISABLED};
  static inline int mode=ZOOM_MODE_DEFAULT;static inline bool exists=true;
  static ZoomController*CreateForWebContents(Page*){static ZoomController c;exists=true;return &c;}
  static ZoomController*FromWebContents(Page*p){return exists?CreateForWebContents(p):nullptr;}
  int zoom_mode(){return mode;}void SetShowsNotificationBubble(bool b){assert(!b);}};
struct PageZoom {static void Zoom(Page*p,content::PageZoom action){++calls;target=p;last=action;}};
}
namespace windows {
Page* pdf=nullptr;
std::string command;
bool ActivePdf(Page* page){return page==pdf;}
bool PerformShortcutPageAction(Page& page,const char* action){
  assert(&page==pdf);command=action;return true;
}
}
struct Window {
  bool pdf_available=true;
  bool SelectedPdf(){return pdf_available&&selected==windows::pdf;}
  HWND host_=1;bool shortcut_regular_bound_=false,command_open_=false;
  bool composing=false,space=true,regular=true,available=true,focusable=true,mounted=true;
  Page page,other;Page*selected=&page;int updates=0;
  std::function<bool(HWND)>can_use_page_history_=[](HWND){return true;};
  struct Factory {bool GetWeakPtr(){return true;}}weak_factory_;
  Page*active(){return selected;}bool RecentTabsComposition(bool){return composing;}
  bool InActiveSpace(Page*){return space;}bool IsPinnedRegularOwner(){return regular;}
  bool RegularBrowsingContainerAvailable(){return available;}
  bool CanTraversePageFocus(){return focusable;}bool RegularPageMounted(Page*){return mounted;}
  void UpdatePinnedPageActions(){++updates;}
  ACTUAL
};
void reset(){for(auto&k:keys)k=0;keys[VK_CONTROL]=0x8000;foreground=1;capture=0;
  zoom::calls=0;zoom::ZoomController::mode=0;
  javascript_dialogs::AppModalDialogQueue::GetInstance()->modal=false;}
int main(){
  for(int key:{VK_OEM_PLUS,VK_ADD,VK_OEM_MINUS,VK_SUBTRACT,'0'+0,VK_NUMPAD0}){
    reset();Window w;MSG m;m.wParam=key;assert(w.PreTranslateZoom(m));
    assert(zoom::calls==1&&zoom::target==&w.page&&w.updates==1);
    assert(zoom::last==((key==VK_OEM_PLUS||key==VK_ADD)?content::PAGE_ZOOM_IN:
      (key==VK_OEM_MINUS||key==VK_SUBTRACT)?content::PAGE_ZOOM_OUT:content::PAGE_ZOOM_RESET));
  }
  reset();Window w;MSG m;keys[VK_SHIFT]=0x8000;assert(!w.PreTranslateZoom(m));
  m.wParam=VK_OEM_MINUS;assert(!w.PreTranslateZoom(m));m.wParam='0';assert(!w.PreTranslateZoom(m));
  for(int key:{VK_MENU,VK_LWIN,VK_RWIN}){reset();Window x;keys[key]=0x8000;
    assert(!x.PreTranslateZoom(MSG{}));assert(!zoom::calls);}
  const auto refused=[](auto change){reset();Window x;MSG m;change(x,m);
    assert(!x.PreTranslateZoom(m));assert(!zoom::calls);};
  refused([](auto&,auto&){keys[VK_CONTROL]=0;});
  refused([](auto&,auto&m){m.message=257;});
  refused([](auto&,auto&m){m.wParam='A';});
  refused([](auto&,auto&m){m.hwnd=3;});
  refused([](auto&,auto&){foreground=3;});
  refused([](auto&,auto&){capture=1;});
  refused([](auto&x,auto&){x.composing=true;});
  refused([](auto&x,auto&){x.shortcut_regular_bound_=true;});
  refused([](auto&x,auto&){x.space=false;});
  refused([](auto&x,auto&){x.regular=false;});
  refused([](auto&x,auto&){x.available=false;});
  refused([](auto&x,auto&){x.focusable=false;});
  refused([](auto&x,auto&){x.mounted=false;});
  refused([](auto&x,auto&){x.command_open_=true;});
  refused([](auto&x,auto&){x.page.frame.live=false;});
  refused([](auto&x,auto&){x.can_use_page_history_=nullptr;});
  refused([](auto&x,auto&){x.can_use_page_history_=[](HWND){return false;};});
  refused([](auto&x,auto&){x.can_use_page_history_=[&x](HWND){x.selected=&x.other;return true;};});
  refused([](auto&x,auto&){x.can_use_page_history_=[&x](HWND){x.host_=3;return true;};});
  refused([](auto&,auto&){javascript_dialogs::AppModalDialogQueue::GetInstance()->modal=true;});
  refused([](auto&,auto&){zoom::ZoomController::mode=2;});
  reset();Window x;zoom::ZoomController::exists=false;assert(x.PreTranslateZoom(MSG{}));
  reset();zoom::ZoomController::mode=1;assert(x.PreTranslateZoom(MSG{}));
  MSG child;child.hwnd=2;assert(x.PreTranslateZoom(child));
  reset();Window pdf;windows::pdf=&pdf.other;pdf.selected=&pdf.other;
  MSG key;assert(pdf.PreTranslateZoom(key));assert(windows::command=="zoomIn");
  key.wParam=VK_OEM_MINUS;assert(pdf.PreTranslateZoom(key));assert(windows::command=="zoomOut");
  key.wParam='0';assert(pdf.PreTranslateZoom(key));assert(windows::command=="resetZoom");
  pdf.pdf_available=false;windows::command.clear();
  assert(!pdf.PreTranslateZoom(key)&&windows::command.empty()&&!zoom::calls);
  pdf.selected=&pdf.page;assert(pdf.PreTranslateZoom(key)&&zoom::target==&pdf.page);
}
""".replace("ACTUAL", actual)
    with tempfile.TemporaryDirectory(prefix="aven-zoom-shortcuts-") as tmp:
        path = Path(tmp) / "test.cc"
        path.write_text(source)
        executable = Path(tmp) / "test"
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path), "-o", str(executable)],
            check=True,
        )
        subprocess.run([str(executable)], check=True)
    print("Actual-source Windows zoom chord/owner tests passed")


if __name__ == "__main__":
    main()
