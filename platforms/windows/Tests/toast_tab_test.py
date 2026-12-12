"""Exercise the real toast activation boundary with controlled window peers."""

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
    desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
    action = PEERS.method(native, "static void ActivateToastTab(")
    selection = PEERS.method(desktop, "bool Desktop::SelectCreatedTab(").replace("Desktop::", "")
    source = r"""
#include <cassert>
#include <functional>
#include <string>
struct WindowsWindow {
  bool alive=true, foreground=true, other=false, editable=true;
  std::string active_space_id_="space", selected, existing="created";
  int host_=1;
  std::function<bool(int)>can_use_page_history_=[](int){return true;};
  template<class T>static T*CallbackWindow(void*p){
    auto*w=static_cast<T*>(p);return w&&w->alive?w:nullptr;
  }
  bool RegularWindowHasForeground(){return foreground;}
  struct State {std::string space_id;};
  State Sidebar(){return {active_space_id_};}
  bool FinishPinnedSpaceEdit(){return editable;}
  bool TabInOtherWindow(const std::string&){return other;}
  bool SelectRegularTab(const std::string&tab){
    if(tab!=existing)return false;selected=tab;return true;
  }
  SELECTION
  ACTION
};
int main(){
  WindowsWindow w;
  w.ActivateToastTab(&w,"space","created");assert(w.selected=="created");
  const auto refused=[](auto change){WindowsWindow x;change(x);
    x.ActivateToastTab(&x,"space","created");assert(x.selected.empty());};
  refused([](auto&x){x.alive=false;});
  refused([](auto&x){x.foreground=false;});
  refused([](auto&x){x.active_space_id_="another-space";});
  refused([](auto&x){x.other=true;});
  refused([](auto&x){x.existing="later-tab";});
  refused([](auto&x){x.editable=false;});
  refused([](auto&x){x.can_use_page_history_=nullptr;});
  refused([](auto&x){x.can_use_page_history_=[](int){return false;};});
  WindowsWindow x;
  x.ActivateToastTab(nullptr,"space","created");
  x.ActivateToastTab(&x,nullptr,"created");
  x.ActivateToastTab(&x,"space",nullptr);
  x.ActivateToastTab(&x,"space","");assert(x.selected.empty());
}
""".replace("SELECTION", selection).replace("ACTION", action)
    with tempfile.TemporaryDirectory(prefix="aven-toast-tab-") as directory:
        path = Path(directory)
        (path / "test.cc").write_text(source)
        subprocess.run(
            ["clang++", "-std=c++20", "-fsanitize=address,undefined", str(path / "test.cc"), "-o", str(path / "test")],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Toast tab: exact target, closed/moved tab, owner, Space and input refusals PASS")


if __name__ == "__main__":
    main()
