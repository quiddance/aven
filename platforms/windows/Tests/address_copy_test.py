"""Exercise the current-page and row-specific clipboard routes with controlled native peers."""

import importlib.util
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


def main():
    native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
    actual = "\n".join(
        PEERS.method(native, signature)
        for signature in (
            "bool CopyPinnedPageURL(",
            "void CopyPinnedSidebarLink(",
            "std::optional<GURL> CurrentPinnedCopyURL(",
            "bool PreTranslateCopyURL(const MSG&",
        )
    )
    source = r"""
#include <algorithm>
#include <cassert>
#include <vector>
#include <functional>
#include <optional>
#include <string>
using HWND=int;int foreground=1,writes=0,toasts=0;
constexpr int WM_KEYDOWN=256,WM_KEYUP=257,VK_CONTROL=17,VK_SHIFT=16,VK_MENU=18,VK_LWIN=91,VK_RWIN=92;
struct MSG {HWND hwnd=1;int message=WM_KEYDOWN,wParam='C';long lParam=0;};
short keys[256]{};HWND capture=0;
short GetKeyState(int key){return keys[key];}HWND GetCapture(){return capture;}
bool IsChild(HWND owner,HWND child){return owner==1&&child==3;}
std::u16string clipboard=u"sentinel";
HWND GetForegroundWindow(){return foreground;}
namespace base {std::u16string UTF8ToUTF16(const std::string&s){return {s.begin(),s.end()};}}
namespace ui {
enum class ClipboardBuffer {kCopyPaste};
struct ScopedClipboardWriter {
  explicit ScopedClipboardWriter(ClipboardBuffer){}
  void WriteText(const std::u16string&text){clipboard=text;++writes;}
};
}
enum class PinnedToastSymbol {kLink};
namespace content {enum class Visibility {HIDDEN,OCCLUDED,VISIBLE};}
struct GURL {
  std::string value="https://example.test/path?query=yes#fragment";bool valid=true;
  auto spec()const{return value;}bool is_valid()const{return valid;}
};
struct Page {
  void*delegate=nullptr;bool destroyed=false;content::Visibility visibility=content::Visibility::VISIBLE;GURL url;
  void*GetDelegate(){return delegate;}bool IsBeingDestroyed(){return destroyed;}
  auto GetVisibility(){return visibility;}auto GetVisibleURL(){return url;}
};
bool IsWindowVisible(HWND){return true;}bool IsWindowEnabled(HWND){return true;}
struct WeakFactory {bool alive=true;bool GetWeakPtr(){return alive;}};
struct Owner {
  struct SpacesManagerSnapshot {
    struct Row { std::string id; std::u16string url; };
    struct Column { std::string id; unsigned flags; std::vector<Row> rows; };
    std::vector<Column> columns;
  };
  std::optional<SpacesManagerSnapshot> snapshot;
  const auto& ReadSpacesManager() const { return snapshot; }
  HWND host_=1;bool set_pinned_page_action_copy_=true,pinned_page_actions_bound_=true,shortcut_regular_bound_=false;
  bool primary_ready_=false,regular_child_ready_=false,pinned_close_queued_=false,pinned_retire_failed_=false,command_open_=false;
  bool allowed=true,regular=true,composing=false;Page page;bool has_page=true;WeakFactory weak_factory_;
  Owner(){page.delegate=this;}
  bool CanTraversePageFocus()const{return allowed;}bool IsPinnedRegularOwner()const{return regular;}
  Page*active()const{return has_page?const_cast<Page*>(&page):nullptr;}
  std::function<bool(HWND)>can_use_page_history_=[](HWND){return true;};
  std::function<void(HWND,void*,const wchar_t*,PinnedToastSymbol)>show_pinned_toast_=
      [](HWND,void*,const wchar_t*,PinnedToastSymbol){++toasts;};
  void*PresentationContext(){return nullptr;}
  bool RecentTabsComposition(bool)const{return composing;}
ACTUAL
};
int main(){
  Owner owner;
  assert(owner.CopyPinnedPageURL());assert(writes==1&&toasts==1);
  assert(clipboard==u"https://example.test/path?query=yes#fragment");
  const auto refuse=[](auto change){
    Owner o;change(o);const int count=writes,notices=toasts;
    assert(!o.CopyPinnedPageURL());assert(writes==count&&toasts==notices);
  };
  refuse([](Owner&o){o.set_pinned_page_action_copy_=false;});
  refuse([](Owner&o){o.can_use_page_history_=nullptr;});
  refuse([](Owner&o){o.can_use_page_history_=[](HWND){return false;};});
  refuse([](Owner&o){o.host_=2;});
  refuse([](Owner&o){o.weak_factory_.alive=false;});
  refuse([](Owner&o){o.pinned_page_actions_bound_=false;});
  refuse([](Owner&o){o.primary_ready_=true;});
  refuse([](Owner&o){o.regular_child_ready_=true;});
  refuse([](Owner&o){o.pinned_close_queued_=true;});
  refuse([](Owner&o){o.pinned_retire_failed_=true;});
  refuse([](Owner&o){o.command_open_=true;});
  refuse([](Owner&o){o.allowed=false;});
  refuse([](Owner&o){o.regular=false;});
  refuse([](Owner&o){o.has_page=false;});
  refuse([](Owner&o){o.page.delegate=nullptr;});
  refuse([](Owner&o){o.page.destroyed=true;});
  refuse([](Owner&o){o.page.visibility=content::Visibility::HIDDEN;});
  refuse([](Owner&o){o.page.url.valid=false;});
  owner.page.visibility=content::Visibility::OCCLUDED;
  owner.page.url.value="file:///C:/fixture/page.html#anchor";
  owner.show_pinned_toast_=nullptr;owner.CopyPinnedPageURL();
  assert(writes==2&&toasts==1&&clipboard==u"file:///C:/fixture/page.html#anchor");
  Owner keyboard;
  keys[VK_CONTROL]=keys[VK_SHIFT]=static_cast<short>(0x8000);
  MSG key;
  assert(keyboard.PreTranslateCopyURL(key)&&writes==3&&toasts==2);
  key.lParam=1L<<30;
  assert(keyboard.PreTranslateCopyURL(key)&&writes==3&&toasts==2);
  key.lParam=0;key.hwnd=3;
  assert(keyboard.PreTranslateCopyURL(key)&&writes==4&&toasts==3);
  key.hwnd=7;assert(!keyboard.PreTranslateCopyURL(key));key.hwnd=1;
  key.message=WM_KEYUP;assert(!keyboard.PreTranslateCopyURL(key));key.message=WM_KEYDOWN;
  key.wParam='V';assert(!keyboard.PreTranslateCopyURL(key));key.wParam='C';
  keys[VK_SHIFT]=0;assert(!keyboard.PreTranslateCopyURL(key));keys[VK_SHIFT]=static_cast<short>(0x8000);
  keys[VK_CONTROL]=0;assert(!keyboard.PreTranslateCopyURL(key));keys[VK_CONTROL]=static_cast<short>(0x8000);
  for(int extra:{VK_MENU,VK_LWIN,VK_RWIN}){
    keys[extra]=static_cast<short>(0x8000);assert(!keyboard.PreTranslateCopyURL(key));keys[extra]=0;
  }
  capture=1;assert(!keyboard.PreTranslateCopyURL(key));capture=0;
  keyboard.composing=true;assert(!keyboard.PreTranslateCopyURL(key));keyboard.composing=false;
  keyboard.command_open_=true;assert(!keyboard.PreTranslateCopyURL(key));keyboard.command_open_=false;
  foreground=2;assert(!keyboard.PreTranslateCopyURL(key));foreground=1;
  keyboard.regular=false;assert(!keyboard.PreTranslateCopyURL(key));
  assert(writes==4&&toasts==3);

  Owner sidebar;
  sidebar.CopyPinnedSidebarLink("work","other");
  sidebar.snapshot.emplace();
  auto& columns=sidebar.snapshot->columns;
  columns.push_back({"personal",0,{{"selected",u"https://other-space.test/"}}});
  columns.push_back({"work",0,{{"selected",u"https://selected.test/"},
                                {"other",u"https://row.test/path?query=1#section"},{"empty",u""}}});
  sidebar.CopyPinnedSidebarLink("work","other");
  assert(clipboard==u"https://row.test/path?query=1#section"&&writes==5&&toasts==4);
  sidebar.has_page=false;
  columns[1].rows[1].url=u"https://pin.test/away";
  sidebar.CopyPinnedSidebarLink("work","other");
  assert(clipboard==u"https://pin.test/away"&&writes==6&&toasts==5);
  sidebar.CopyPinnedSidebarLink("missing","other");
  sidebar.CopyPinnedSidebarLink("personal","other");
  sidebar.CopyPinnedSidebarLink("work","");
  sidebar.CopyPinnedSidebarLink("work","empty");
  columns[1].flags=16;
  sidebar.CopyPinnedSidebarLink("work","selected");
  assert(clipboard==u"https://pin.test/away"&&writes==6&&toasts==5);
}
""".replace("ACTUAL", actual)
    with tempfile.TemporaryDirectory(prefix="aven-address-copy-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Address Copy: URL, ownership, shortcuts, sidebar targets and locked or missing rows PASS")


if __name__ == "__main__":
    main()
