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
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        start = source.index("static bool IsQuickViewTabShortcut(")
        helper = source[start : source.index("\n}", start) + 2]
        method = helper + "\n" + source[source.index("bool PreTranslateBrowserShortcut(const MSG& message)") :]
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
  russian=true;
  for (int scope : {0,1}) {
    owner.route->scope=scope;
    owner.effective={{"find","k",aven::windows::kShortcutControl},{"addSplit","f",aven::windows::kShortcutControl}};
    assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.effects.back()=="find"&&owner.scopes.back()==scope);
    assert(owner.PreTranslateBrowserShortcut(key('F'))&&owner.effects.back()=="addSplit");
    owner.effective={{"copy","c",aven::windows::kShortcutControl},{"paste","v",aven::windows::kShortcutControl}};
    assert(owner.PreTranslateBrowserShortcut(key('C'))&&owner.effects.back()=="copy");
    assert(owner.PreTranslateBrowserShortcut(key('V'))&&owner.effects.back()=="paste");
  }
  russian=false;owner.effective={{"reload","k",aven::windows::kShortcutControl}};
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
  owner.effective.push_back({"nextTab","t",aven::windows::kShortcutControl});
  assert(owner.PreTranslateBrowserShortcut(key('T'))&&owner.effects.back()=="nextTab");
  owner.route->scope=6;
  assert(!owner.PreTranslateBrowserShortcut(key('T')));
  assert(owner.PreTranslateBrowserShortcut(key('K'))&&owner.scopes.back()==1);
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
        self.compile_run(harness, peer)

    def test_regular_and_private_split_shortcut_mapping(self):
        native = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        private = (ROOT / "platforms/windows/chromium/pinned_private_split.h").read_text()
        mapping = private[
            private.index("inline constexpr std::array<PinnedSplitAction") : private.index(
                "inline bool PinnedPrivatePage::ObserveSplit("
            )
        ]
        dispatch = native[
            native.index("bool RunBrowserSplitShortcut(") : native.index("static bool IsQuickViewTabShortcut(")
        ]
        harness = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

enum class PinnedSplitAction { kAddPane, kMoveLeft, kMoveRight, kMoveUp, kMoveDown, kRotate, kDetach };
using Action = PinnedSplitAction;
struct PinnedPrivatePage {
  struct Tab { std::string AsLowercaseString() const { return "private"; } };
  PinnedPrivatePage* tabs_ = this;
  std::optional<Tab> selected_id() { return Tab{}; }
  bool SplitAvailable() { return true; }
  bool GetCapture() { return false; }
  bool RecentTabsComposition() { return composing; }
  bool composing = false;
  std::optional<Action> action;
  int PrepareSplitAction(const char*, int, Action value, const char*) { action = value; return 1; }
  bool CommitSplitAction(int token) { return token == 1; }
  bool RunSplitShortcut(int32_t);
};
ACTUAL_MAPPING
struct ShortcutRouteKey { int scope; };
struct Window {
  PinnedPrivatePage* private_page_;
  std::optional<Action> action;
  int host_ = 1;
  struct State { std::string selected_tab_id = "regular"; };
  State Sidebar() { return {}; }
  bool CanRunPinnedSplit() { return true; }
  bool OpenSplitCommand() { action = Action::kAddPane; return true; }
  int PreparePinnedSplit(int, const char*, int, Action value, const char*) { action = value; return 1; }
  bool CommitPinnedSplit(int, int token) { return token == 1; }
  ACTUAL_DISPATCH
};
int main() {
  PinnedPrivatePage page;
  Window owner{&page, {}};
  struct Case { const char* name; Action expected; };
  for (auto [name, expected] : {
      Case{"addSplit", Action::kAddPane}, Case{"moveSplitLeft", Action::kMoveLeft},
      Case{"moveSplitRight", Action::kMoveRight}, Case{"moveSplitUp", Action::kMoveUp},
      Case{"moveSplitDown", Action::kMoveDown}, Case{"rotateSplits", Action::kRotate},
      Case{"closeSplit", Action::kDetach}}) {
    assert(owner.RunBrowserSplitShortcut({0}, name));
    assert(owner.action == expected && !page.action);
    owner.action.reset();
    assert(owner.RunBrowserSplitShortcut({1}, name));
    assert(!owner.action && page.action == expected);
    page.action.reset();
  }
  assert(!page.RunSplitShortcut(-1) && !page.RunSplitShortcut(7));
  page.composing = true;
  assert(!owner.RunBrowserSplitShortcut({1}, "rotateSplits"));
  assert(!owner.RunBrowserSplitShortcut({0}, "unknown"));
  assert(!owner.RunBrowserSplitShortcut({7}, "closeSplit"));
  assert(!owner.action && !page.action);
}
""".replace("ACTUAL_MAPPING", mapping).replace("ACTUAL_DISPATCH", dispatch)
        self.compile_run(harness)

    def compile_run(self, harness: str, peer: str = "") -> None:
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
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
