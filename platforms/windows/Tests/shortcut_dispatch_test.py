"""Compile the actual scoped dispatch loop against controlled admission peers.

This checks dispatch ordering, scope, IME, repeat and legacy-alias behavior. It
is not a Windows message-pump, Chromium page effect or WinUI admission test.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from platforms.windows.Tests.shortcut_keys_test import WINDOWS_PEER

ROOT = Path(__file__).resolve().parents[3]


class ShortcutDispatchTest(unittest.TestCase):
    def test_scoped_effective_binding_ime_repeat_refusal_and_default_retirement(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        method = source[source.index("bool PreTranslateBrowserShortcut(const MSG& message)") :]
        quick_view = source[
            source.index("static bool IsQuickViewTabShortcut") : source.index("bool RunQuickViewTabShortcut")
        ]
        method = quick_view + method
        view = (ROOT / "platforms/windows/WinUI/AvenView.h").read_text()
        admission = view[view.index("bool CanBrowserShortcut(") : view.index("bool PerformBrowserShortcut(")]
        peer = (
            WINDOWS_PEER
            + r"""
using HWND=void*;
constexpr unsigned WM_KEYDOWN=256,WM_SYSKEYDOWN=260,WM_KILLFOCUS=8,WM_ACTIVATE=6,
WM_IME_STARTCOMPOSITION=269,WM_IME_ENDCOMPOSITION=270,WA_INACTIVE=0;
inline unsigned LOWORD(uintptr_t value){return value&65535;}
inline bool IsChild(HWND parent,HWND child){return parent&&child==reinterpret_cast<HWND>(3);}
"""
        )
        harness = r"""
#include <memory>
#include <ranges>
#include <optional>
#include <string>
#include <vector>
#include "ACTUAL_KEYS"
namespace windows=aven::windows;
namespace base {inline std::u16string UTF8ToUTF16(const std::string& text){return {text.begin(),text.end()};}}
struct SidebarHost {
  struct Controls {
    bool folder=false,tab=false;
    bool FolderEditing() const{return folder;}
    bool InlineTabRenameActive() const{return tab;}
    bool presented() const{return false;}
    bool composing() const{return false;}
    bool open() const{return false;}
    bool SpacesFormPresented() const{return false;}
    bool IsLoaded() const{return true;}
  } spaces_,root_,find_bar_,command_bar_,library_,recent_tabs_;
  bool browser_shortcut_routing_=true,application_quit_key_=false;
  bool unload_prompt_presented_=false,naming_presented_=false;
  int native_=1;
  static int GetForegroundWindow(){return 1;}
  static bool IsWindowVisible(int){return true;}
  static bool IsWindowEnabled(int){return true;}
  static bool GetCapture(){return false;}
  static bool ShortcutHasTextFocus(const Controls&){return false;}
  static bool ShortcutMenuOpen(const Controls&){return false;}
  static bool HasCompetingCommandSurface(){return false;}
  static bool IsShortcutEditing(std::string_view command){return command=="copy";}
ACTUAL_ADMISSION
};
struct Route {HWND window=reinterpret_cast<HWND>(1);int32_t scope=0;};
struct Binding {std::string command,key;uint64_t modifiers;};
class WindowsWindow {
 public:
  std::shared_ptr<int> life=std::make_shared<int>(0);
  struct Weak {std::weak_ptr<int> life;explicit operator bool()const{return !life.expired();}};
  struct Factory {WindowsWindow* owner;Weak GetWeakPtr(){return {owner->life};}} weak_factory_{this};
  bool pinned_recent_=false,shortcut_composing_=false,composition=false,admitted=true,retire=false;
  std::optional<Route> route=Route{};
  std::vector<Binding> effective{{"reload","k",aven::windows::kShortcutControl}},
      defaults{{"reload","r",aven::windows::kShortcutControl}};
  std::vector<int32_t> scopes;
  std::vector<std::string> effects;
  std::optional<Route> CurrentShortcutRoute(){return route;}
  bool RecentTabsComposition(bool)const{return composition;}
  std::optional<std::vector<Binding>> BrowserShortcuts(int32_t scope){
    scopes.push_back(scope);if(retire){life.reset();return std::nullopt;}
    return scope<4?effective:defaults;
  }
  static bool MatchesDesktopShortcut(const std::u16string& key,uint64_t modifiers,const MSG& message){
    return aven::windows::ShortcutVirtualKey(key,modifiers)==message.wParam&&
        aven::windows::ShortcutModifiers()==modifiers;
  }
  static bool IsBrowserShortcutEditing(const std::string& command){return command=="copy";}
  bool RunBrowserShortcut(Route,const std::string& command){
    if(!admitted)return false;effects.push_back(command);return true;
  }
ACTUAL_METHOD
};
MSG key(unsigned code,unsigned message=WM_KEYDOWN,intptr_t flags=0){return {code,flags,message,reinterpret_cast<HWND>(1)};}
int main(){
  SidebarHost host;
  assert(host.CanBrowserShortcut("dismissFeature"));
  for(bool folder:{true,false}){
    host.spaces_={folder,!folder};
    assert(!host.CanBrowserShortcut("dismissFeature"));
    assert(!host.CanBrowserShortcut("closeTab"));
    assert(host.CanBrowserShortcut("copy"));
  }
  WindowsWindow owner;keyboard[VK_CONTROL]=0x80;
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects==std::vector<std::string>{"reload"});
  assert(owner.PreTranslateBrowserShortcut(key('R'))&&owner.effects.size()==1);
  assert(!owner.PreTranslateBrowserShortcut(key('Q'))&&owner.effects.size()==1);
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.size()==1);
  owner.effective={{"copy","c",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('C',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="copy");
  owner.effective={{"zoomIn","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K',WM_KEYDOWN,1L<<30))&&owner.effects.back()=="zoomIn");
  owner.route->scope=1;owner.effective={{"reload","k",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
  owner.route->scope=4;assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==0);
  const auto count=owner.effects.size();owner.admitted=false;
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);
  owner.admitted=true;owner.composition=true;
  assert(!owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);owner.composition=false;
  assert(!owner.PreTranslateBrowserShortcut(key(0,WM_IME_STARTCOMPOSITION))&&owner.shortcut_composing_);
  assert(!owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.size()==count);
  assert(!owner.PreTranslateBrowserShortcut(key(0,WM_KILLFOCUS))&&!owner.shortcut_composing_);
  assert(owner.PreTranslateBrowserShortcut(key('K')));
  keyboard[VK_RMENU]=0x80;assert(!owner.PreTranslateBrowserShortcut(key('K')));keyboard[VK_RMENU]=0;
  owner.pinned_recent_=true;assert(!owner.PreTranslateBrowserShortcut(key('K')));owner.pinned_recent_=false;
  auto sibling=key('K');sibling.hwnd=reinterpret_cast<HWND>(9);
  assert(!owner.PreTranslateBrowserShortcut(sibling));
  owner.route->scope=7;owner.effective={{"quit","k",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  owner.defaults={{"quit","q",aven::windows::kShortcutControl},{"reload","r",aven::windows::kShortcutControl}};
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="quit"&&owner.scopes.back()==0);
  assert(!owner.PreTranslateBrowserShortcut(key('R'))); // Other QV commands retain their existing controller route.
  assert(owner.PreTranslateBrowserShortcut(key('Q'))); // Retire only Quit's superseded default.
  owner.route->scope=6;assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
  owner.route->scope=0;keyboard[VK_CONTROL]=0;
  owner.effective={{"dismissFeature","\x1b",0}};
  owner.defaults=owner.effective;owner.admitted=false;
  assert(!owner.PreTranslateBrowserShortcut(key(VK_ESCAPE))); // Native menu/dialog owns cancellation.
  owner.admitted=true;assert(owner.PreTranslateBrowserShortcut(key(VK_ESCAPE)));
  owner.effective.clear();assert(!owner.PreTranslateBrowserShortcut(key(VK_ESCAPE)));
  keyboard[VK_CONTROL]=0x80;
  owner.route.reset();assert(!owner.PreTranslateBrowserShortcut(key('K')));
  WindowsWindow retired;retired.retire=true;
  assert(!retired.PreTranslateBrowserShortcut(key('K'))&&retired.effects.empty());
}
""".replace("ACTUAL_KEYS", str(ROOT / "platforms/windows/chromium/shortcut_keys.h")).replace("ACTUAL_METHOD", method)
        harness = harness.replace("ACTUAL_ADMISSION", admission)
        with tempfile.TemporaryDirectory(prefix="aven-shortcut-dispatch-") as temporary:
            folder = Path(temporary)
            (folder / "windows.h").write_text(peer)
            (folder / "test.cc").write_text(harness)
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-I",
                    str(folder),
                    str(folder / "test.cc"),
                    "-o",
                    str(folder / "test"),
                ],
                check=True,
            )
            subprocess.run([str(folder / "test")], check=True)


if __name__ == "__main__":
    unittest.main()
