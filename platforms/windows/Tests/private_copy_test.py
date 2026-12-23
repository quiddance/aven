"""Exercise private selected-page copying against the actual native methods."""

import importlib.util
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


def main():
    native = (ROOT / "platforms/windows/chromium/pinned_private_page.h").read_text()
    actual = "\n".join(
        PEERS.method(native, signature)
        for signature in ("bool CopyURL()", "base::WeakPtr<content::WebContents> BrowserShortcutPage() const")
    )
    source = r"""
#include <cassert>
#include <string>
namespace base {
template<class T> using WeakPtr=T*;
std::u16string UTF8ToUTF16(const std::string&s){return {s.begin(),s.end()};}
}
std::u16string clipboard=u"sentinel";int writes=0;
namespace ui {
enum class ClipboardBuffer{kCopyPaste};
struct ScopedClipboardWriter{
  explicit ScopedClipboardWriter(ClipboardBuffer){}
  void WriteText(const std::u16string&s){clipboard=s;++writes;}
};
}
struct Profile{bool otr=true;bool IsOffTheRecord()const{return otr;}};
struct URL{
  bool operator==(const URL&)const=default;
  bool valid=true;std::string text="https://private.test/path?q=secret#anchor";
  bool is_valid()const{return valid;}const std::string&spec()const{return text;}
};
namespace content {
enum class Visibility{VISIBLE,OCCLUDED,HIDDEN};
struct WebContents{
  void*delegate=nullptr;Profile*profile=nullptr;bool destroyed=false,crashed=false;URL url;
  Visibility visibility=Visibility::VISIBLE;
  void*GetDelegate(){return delegate;}Profile*GetBrowserContext(){return profile;}
  bool IsBeingDestroyed(){return destroyed;}bool IsCrashed(){return crashed;}
  Visibility GetVisibility(){return visibility;}WebContents*GetWeakPtr(){return this;}
  bool pending=false,mismatch=false;
  URL GetVisibleURL(){return url;}
  URL GetLastCommittedURL(){auto current=url;if(mismatch)current.text="stale";return current;}
  WebContents& GetController(){return *this;}bool GetPendingEntry(){return pending;}
};
}
struct Owner{
  Profile storage;Profile*profile_=&storage;content::WebContents first,second;
  content::WebContents*selected=&first;bool accepts=true,command_open_=false;
  Owner(){first.delegate=second.delegate=this;first.profile=second.profile=profile_;}
  content::WebContents*CurrentPage()const{return selected;}
  bool CanAcceptTabInput()const{return accepts;}
ACTUAL
};
int main(){
  Owner owner;assert(owner.CopyURL());assert(writes==1);
  assert(clipboard==u"https://private.test/path?q=secret#anchor");
  owner.second.url.text="https://private.test/second";owner.selected=&owner.second;
  assert(owner.CopyURL());assert(writes==2&&clipboard==u"https://private.test/second");
  auto refuse=[](auto change){Owner o;change(o);const int count=writes;const auto text=clipboard;
    assert(!o.CopyURL());assert(writes==count&&clipboard==text);};
  refuse([](Owner&o){o.accepts=false;});
  refuse([](Owner&o){o.command_open_=true;});
  refuse([](Owner&o){o.storage.otr=false;});
  refuse([](Owner&o){o.selected=nullptr;});
  refuse([](Owner&o){o.first.delegate=nullptr;});
  refuse([](Owner&o){o.first.profile=nullptr;});
  refuse([](Owner&o){o.first.destroyed=true;});
  refuse([](Owner&o){o.first.crashed=true;});
  refuse([](Owner&o){o.first.visibility=content::Visibility::HIDDEN;});
  refuse([](Owner&o){o.first.visibility=content::Visibility::OCCLUDED;});
  refuse([](Owner&o){o.first.url.valid=false;});
  refuse([](Owner&o){o.first.pending=true;});
  refuse([](Owner&o){o.first.mismatch=true;});
}
""".replace("ACTUAL", actual)
    with tempfile.TemporaryDirectory(prefix="aven-private-copy-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Private Copy: selected URL, owner/profile/visibility/command refusal and clipboard preservation PASS")


if __name__ == "__main__":
    main()
