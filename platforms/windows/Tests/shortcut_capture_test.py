"""Exercise actual native capture/admission methods using controlled peers.

This compiles Aven's methods, not the Windows/WinUI message pump or SDK. Core
normalization/conflicts/storage are checked separately by the Swift suite.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from platforms.windows.Tests.shortcut_keys_test import WINDOWS_PEER

ROOT = Path(__file__).resolve().parents[3]


class ShortcutCaptureTest(unittest.TestCase):
    def test_capture_focus_cancel_repeat_conflict_and_retired_owner(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/shortcut_native.h").read_text()
        methods = source[source.index("bool AdmitShortcutSettings(") : source.index("void RefreshShortcutLabels(")]
        windows = (
            WINDOWS_PEER
            + r"""
using HWND=void*;using DWORD=unsigned long;
inline HWND host_handle=reinterpret_cast<HWND>(11),settings_handle=reinterpret_cast<HWND>(22),
foreground=settings_handle,capture=nullptr;
inline bool visible=true,enabled=true;
constexpr int GW_OWNER=4,MB_OK=0,WM_KEYDOWN=256,WM_KEYUP=257,WM_SYSKEYDOWN=260,WM_SYSKEYUP=261,
WM_LBUTTONDOWN=513,WM_RBUTTONDOWN=516,WM_MBUTTONDOWN=519,WM_XBUTTONDOWN=523,
WM_NCLBUTTONDOWN=161,WM_POINTERDOWN=582,WM_NCPOINTERDOWN=578,WM_IME_STARTCOMPOSITION=269,WM_IME_COMPOSITION=271;
inline DWORD GetCurrentThreadId(){return 7;}inline DWORD GetCurrentProcessId(){return 9;}
inline DWORD GetWindowThreadProcessId(HWND,DWORD* process){if(process)*process=9;return 7;}
inline HWND GetWindow(HWND,int){return host_handle;}
inline HWND GetForegroundWindow(){return foreground;}inline HWND GetCapture(){return capture;}
inline bool IsWindowVisible(HWND){return visible;}inline bool IsWindowEnabled(HWND){return enabled;}
inline bool IsChild(HWND parent,HWND child){return parent==settings_handle&&child==reinterpret_cast<HWND>(33);}
inline unsigned beeps=0;inline void MessageBeep(int){++beeps;}
"""
        )
        harness = r"""
#include <cstring>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include "ACTUAL_KEYS"
namespace windows=aven::windows;
namespace base {
inline std::string UTF16ToUTF8(const std::u16string& text){return {text.begin(),text.end()};}
inline std::wstring UTF8ToWide(const std::string& text){return {text.begin(),text.end()};}
template<class T> struct WeakPtr {
  T* pointer=nullptr;std::weak_ptr<int> life;
  T* get()const{return life.expired()?nullptr:pointer;}
  T* operator->()const{assert(get());return get();}
  explicit operator bool()const{return get()!=nullptr;}
  void reset(){pointer=nullptr;life.reset();}
};
}
struct FakeApi {
  std::function<bool(HWND,void*,HWND,bool)> admit_shortcuts;
  std::function<bool(HWND,void*,HWND,const char*,bool,const wchar_t*)> record_state;
};
class WindowsWindow {
 public:
  struct ShortcutRecordingSession {HWND settings=nullptr;std::string command,token;};
  struct Binding {std::string key;uint64_t modifiers;};
  std::shared_ptr<int> life=std::make_shared<int>(0);
  struct Factory {WindowsWindow* owner;base::WeakPtr<WindowsWindow> GetWeakPtr(){return {owner,owner->life};}} weak_factory_{this};
  HWND host_=host_handle;FakeApi api;FakeApi* pinned_settings_shortcut_icon_=&api;
  std::optional<ShortcutRecordingSession> shortcut_recording_;
  bool editable=true,refuse=false,reject_start=false,retire_on_save=false,retire_on_admit=false;
  unsigned writes=0,starts=0,stops=0;std::string saved_command,saved_key;std::wstring last_error;
  static inline unsigned revision=1;
  static inline std::function<void()> policy_hook;
  static base::WeakPtr<WindowsWindow>& ShortcutRecorderOwner(){static base::WeakPtr<WindowsWindow> owner;return owner;}
  static void ShortcutPolicyChanged(){++revision;if(policy_hook)policy_hook();}
  int refreshes=0; void RefreshAllShortcutRoutes() {++refreshes;}
  bool CanUsePinnedSettings()const{return true;}bool SupportsBrowserShortcuts()const{return true;}
  void* PinnedSettingsContext(){return this;}
  std::optional<Binding> NormalizeBrowserShortcut(const std::string& key,uint64_t modifiers)const {
    assert(life);return modifiers?std::optional<Binding>({key,modifiers}):std::nullopt;
  }
  bool SetBrowserShortcut(const std::string& token,int,const std::string& command,const std::string& key,uint64_t,std::string* error){
    assert(life);assert(token=="token");
    if(retire_on_save){life.reset();return true;}
    if(refuse){*error="Already assigned to New Tab";return false;}
    ++writes;saved_command=command;saved_key=key;return true;
  }
  WindowsWindow(){
    api.admit_shortcuts=[this](HWND owner,void* context,HWND settings,bool write){assert(life);if(retire_on_admit)life.reset();return owner==host_&&context==this&&settings==settings_handle&&(!write||editable);};
    api.record_state=[this](HWND,void*,HWND,const char*,bool active,const wchar_t* error){
      assert(life);last_error=error;if(active)++starts;else ++stops;return !active||!reject_start;
    };
  }
ACTUAL_METHODS
};
MSG key(unsigned value,unsigned message=WM_KEYDOWN,intptr_t flags=0){return {value,flags,message,settings_handle};}
int main(){
  WindowsWindow owner;
  assert(owner.BeginShortcutRecording(settings_handle,"token","newDocument"));
  assert(WindowsWindow::ShortcutRecorderOwner().get()==&owner);
  assert(WindowsWindow::PreTranslateShortcutRecording(key(VK_CONTROL)));assert(owner.writes==0&&owner.shortcut_recording_);
  keyboard[VK_CONTROL]=0;
  assert(WindowsWindow::PreTranslateShortcutRecording(key('A')));assert(beeps==1&&owner.shortcut_recording_);
  assert(WindowsWindow::PreTranslateShortcutRecording(key(VK_ESCAPE)));assert(!owner.shortcut_recording_&&owner.writes==0);
  assert(owner.BeginShortcutRecording(settings_handle,"token","newDocument"));
  MSG click{0,0,WM_LBUTTONDOWN,settings_handle};assert(!WindowsWindow::PreTranslateShortcutRecording(click));assert(!owner.shortcut_recording_);
  assert(owner.BeginShortcutRecording(settings_handle,"token","newDocument"));
  foreground=reinterpret_cast<HWND>(99);assert(!WindowsWindow::PreTranslateShortcutRecording(key('K')));assert(!owner.shortcut_recording_);
  foreground=settings_handle;keyboard[VK_CONTROL]=0x80;unicode_value=L'k';
  assert(owner.BeginShortcutRecording(settings_handle,"token","newDocument"));
  assert(WindowsWindow::PreTranslateShortcutRecording(key('K',WM_KEYDOWN,1L<<30)));assert(owner.writes==0&&owner.shortcut_recording_);
  assert(WindowsWindow::PreTranslateShortcutRecording(key('K')));assert(owner.writes==1&&owner.saved_command=="newDocument"&&owner.saved_key=="k"&&!owner.shortcut_recording_);
  assert(owner.refreshes==1);
  owner.refuse=true;assert(owner.BeginShortcutRecording(settings_handle,"token","reload"));
  assert(WindowsWindow::PreTranslateShortcutRecording(key('K')));assert(owner.writes==1&&!owner.shortcut_recording_&&!owner.last_error.empty());
  assert(owner.refreshes==1);
  owner.reject_start=true;assert(!owner.BeginShortcutRecording(settings_handle,"token","reload"));assert(!owner.shortcut_recording_);
  owner.reject_start=false;owner.editable=false;assert(!owner.BeginShortcutRecording(settings_handle,"token","reload"));owner.editable=true;
  WindowsWindow retired;assert(retired.BeginShortcutRecording(settings_handle,"token","reload"));retired.retire_on_save=true;
  assert(WindowsWindow::PreTranslateShortcutRecording(key('K')));assert(!WindowsWindow::ShortcutRecorderOwner());
  WindowsWindow during_policy;
  WindowsWindow::policy_hook=[&]{during_policy.life.reset();};
  assert(!during_policy.BeginShortcutRecording(settings_handle,"token","reload"));assert(during_policy.starts==0);
  WindowsWindow::policy_hook={};
  WindowsWindow at_admission;at_admission.retire_on_admit=true;
  assert(!at_admission.BeginShortcutRecording(settings_handle,"token","reload")&&at_admission.starts==0);
}
""".replace("ACTUAL_KEYS", str(ROOT / "platforms/windows/chromium/shortcut_keys.h")).replace("ACTUAL_METHODS", methods)
        with tempfile.TemporaryDirectory(prefix="aven-shortcut-capture-") as temporary:
            path = Path(temporary)
            (path / "windows.h").write_text(windows)
            (path / "test.cc").write_text(harness)
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-I",
                    str(path),
                    str(path / "test.cc"),
                    "-o",
                    str(path / "test"),
                ],
                check=True,
            )
            subprocess.run([str(path / "test")], check=True)


if __name__ == "__main__":
    unittest.main()
