"""Actual Links owning headers/method branches against explicit controlled peers.

These disposable host checks access no browser profile and are not a Windows
build, real HWND, compositor, OS registration, input or accessibility proof.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def method(text, signature):
    start = text.index(signature)
    end = text.index("\n  }", start) + 4
    return text[start:end]


class LinksSettingsTests(unittest.TestCase):
    def compile_run(self, source, headers=None, libraries=()):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        with tempfile.TemporaryDirectory(prefix="aven-links-check-") as temporary:
            stage = Path(temporary)
            for name, text in (headers or {}).items():
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(text)
            fixture = stage / "fixture.cc"
            fixture.write_text(source)
            executable = stage / "fixture"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-fno-omit-frame-pointer",
                    f"-I{stage}",
                    f"-I{ROOT}",
                    str(fixture),
                    *libraries,
                    "-o",
                    str(executable),
                ],
                check=True,
            )
            subprocess.run([executable], check=True)

    def test_glance_preference_does_not_require_the_full_links_editor(self):
        headers = {
            "aven_desktop/" + name: (ROOT / "platforms/desktop/prototype" / name).read_text()
            for name in ("aven_core_bridge.h", "settings_links_core_bridge.h")
        }
        headers["base/memory/raw_ptr.h"] = "template<class T> using raw_ptr = T*;\n"
        self.compile_run(
            r"""
#include "platforms/desktop/chromium/links_settings_core.h"
#include <cassert>
int main() {
  int32_t global = 0;
  aven::LinksSettingsCore core;
  core.workspace = &global;
  core.visit = [](void* source, void* sink, AvenCoreLinksSettingsVisitor visit) {
    visit(sink, *static_cast<int32_t*>(source), 0, 1, 0, 6);
    return int32_t{1};
  };
  core.dispose = [](char*) {};
  assert(!aven::ReadLinksSettings(core));
  core.set = [](void*, int32_t, int32_t, int32_t, char**) { return int32_t{0}; };
  assert(core.preferences_available() && !core.complete());
  auto saved = aven::ReadLinksSettings(core);
  assert(saved && !saved->flags[AVEN_LINKS_GLOBAL_GLANCE]);
  assert(saved->flags[AVEN_LINKS_EXTERNAL_GLANCE]);
  global = 1;
  assert(aven::ReadLinksSettings(core)->flags[AVEN_LINKS_GLOBAL_GLANCE]);
  global = 2;
  assert(!aven::ReadLinksSettings(core));
  core.workspace = nullptr;
  assert(!core.preferences_available() && !aven::ReadLinksSettings(core));
}
""",
            headers,
        )

    def test_actual_hotkey_registration_and_house_keepalive_boundaries(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        desktop = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        lease = method(native, "  void SyncLinksKeepAlive(")
        closed = method(desktop, "  void WindowClosed() {")
        failure = method(native, "  void GlobalGlanceRegistrationFailed(")
        refresh = method(native, "  void RefreshLinksEffects(")
        layout = method(native, "  void RefreshLinksLayout(")
        publish = method(native, "  void PublishLinksSettings(")
        refresh_bound = method(native, "  void RefreshBoundLinksSettings(")
        full_read = method(native, "  bool ReadPinnedLinks(")
        compact_read = method(native, "  bool ReadGlanceShortcut(")
        windows = r"""
#pragma once
#include <cstdint>
#include <cwchar>
#include <cassert>
using UINT=unsigned; using DWORD=unsigned long; using BOOL=int; using WORD=unsigned short;
using WPARAM=uintptr_t; using LPARAM=intptr_t; using LRESULT=intptr_t; using LONG_PTR=intptr_t;
using HINSTANCE=void*; using HMENU=void*;
struct Window { LONG_PTR data=0; }; using HWND=Window*;
#define CALLBACK
#define LOWORD(x) (static_cast<WORD>(static_cast<uintptr_t>(x)&65535))
#define HIWORD(x) (static_cast<WORD>((static_cast<uintptr_t>(x)>>16)&65535))
constexpr UINT MOD_NOREPEAT=0x4000, WM_NCCREATE=0x81, WM_NCDESTROY=0x82, WM_HOTKEY=0x312;
constexpr int GWLP_USERDATA=-21; inline HWND HWND_MESSAGE=reinterpret_cast<HWND>(-3);
constexpr DWORD ERROR_CLASS_ALREADY_EXISTS=1410, ERROR_HOTKEY_NOT_REGISTERED=1419;
using WNDPROC=LRESULT(*)(HWND,UINT,WPARAM,LPARAM);
struct WNDCLASSW { WNDPROC lpfnWndProc=nullptr; HINSTANCE hInstance=nullptr; const wchar_t* lpszClassName=nullptr; };
struct CREATESTRUCTW { void* lpCreateParams; };
inline WNDCLASSW registered_class; inline Window owned_window; inline DWORD error=0;
inline unsigned registers=0, unregisters=0; inline bool fail_register=false, fail_unregister=false, os_registered=false;
inline unsigned windows_created=0;
inline UINT current_modifiers=0,current_key=0;
using HKL = int;
inline HKL layout = 1;
inline HKL GetKeyboardLayout(int) { return layout; }
inline int current_id = 0;
inline LONG_PTR GetWindowLongPtrW(HWND w,int) { return w->data; }
inline LONG_PTR SetWindowLongPtrW(HWND w,int,LONG_PTR value) { w->data=value; return 0; }
inline LRESULT DefWindowProcW(HWND,UINT,WPARAM,LPARAM) { return 1; }
inline HINSTANCE GetModuleHandleW(const wchar_t*) { return reinterpret_cast<void*>(1); }
inline unsigned short RegisterClassW(const WNDCLASSW* type) { registered_class=*type; return 1; }
inline DWORD GetLastError() { return error; }
inline BOOL GetClassInfoW(HINSTANCE,const wchar_t*,WNDCLASSW* type) { *type=registered_class; return 1; }
inline HWND CreateWindowExW(DWORD,const wchar_t*,const wchar_t*,DWORD,int,int,int,int,HWND,HMENU,HINSTANCE,void* value) {
  ++windows_created;
  CREATESTRUCTW create{value}; registered_class.lpfnWndProc(&owned_window,WM_NCCREATE,0,reinterpret_cast<LPARAM>(&create)); return &owned_window;
}
inline BOOL DestroyWindow(HWND window) { registered_class.lpfnWndProc(window,WM_NCDESTROY,0,0); return 1; }
inline BOOL RegisterHotKey(HWND,int id,UINT modifiers,UINT key) {
  assert((modifiers & MOD_NOREPEAT) && !os_registered && id >= 0 && id <= 0xbfff);
  ++registers;
  if(fail_register)return 0;
  os_registered=true;current_id=id;current_modifiers=modifiers&~MOD_NOREPEAT;current_key=key;
  return 1;
}
inline BOOL UnregisterHotKey(HWND,int id) {
  assert(os_registered && id==current_id);
  ++unregisters;
  if(fail_unregister){error=5;return 0;}
  os_registered=false;
  return 1;
}
inline void Press(UINT key,UINT modifiers,int id=current_id) {
  registered_class.lpfnWndProc(&owned_window,WM_HOTKEY,id,static_cast<LPARAM>((key<<16)|modifiers));
}
"""
        callback = r"""
#pragma once
#include <functional>
#include <utility>
namespace base {
template<class> class RepeatingCallback;
template<class R,class... A> class RepeatingCallback<R(A...)> {
 public: RepeatingCallback()=default; template<class F> RepeatingCallback(F f):f_(std::move(f)){}
 R Run(A... args) const { return f_(args...); }
 private: std::function<R(A...)> f_;
};
}
"""
        source = (
            r"""
#include "platforms/windows/chromium/global_glance_hotkey.h"
namespace aven {
"""
            + native[
                native.index("GlobalGlanceHotKey::GlobalGlanceHotKey(") : native.index(
                    "\n}", native.index("GlobalGlanceHotKey::~GlobalGlanceHotKey(")
                )
                + 2
            ]
            + r"""
}
#include <array>
#include <cassert>
#include <deque>
#include <memory>
#include <string>
#include <vector>
#define BUILDFLAG(x) 1
using aven::GlobalGlanceHotKey;
unsigned keepalives=0;
enum class KeepAliveOrigin { BROWSER }; enum class KeepAliveRestartOption { DISABLED };
struct ScopedKeepAlive { ScopedKeepAlive(KeepAliveOrigin,KeepAliveRestartOption){++keepalives;} ~ScopedKeepAlive(){--keepalives;} };
struct Values { std::array<bool,4> flags{}; int archive_hours=6; };
struct LinksSettingsDisplay {
  bool global_glance,modifier_glance,external_glance,pinned_quick_view;
  int archive_hours;
  bool can_open_glance,can_use_global;
  const wchar_t* shortcut_label;
  const wchar_t* status;
};
enum class LinksSettingsAction {kRead};
using LinksSettingsSnapshot=void(*)(void*,const LinksSettingsDisplay&);
using GlanceShortcutSnapshot=void(*)(void*,bool,bool,const wchar_t*,const wchar_t*);
struct Binding { int id; std::u16string key; uint64_t modifiers; };
namespace base { std::u16string UTF8ToUTF16(std::u16string key){return key;} }
std::wstring DesktopShortcutText(Binding binding) {
  return std::wstring(binding.key.begin(),binding.key.end());
}
struct Core { void* workspace; int(*set)(void*,int,int,int,char**); void(*dispose)(char*); };
constexpr int AVEN_LINKS_GLOBAL_GLANCE=0,AVEN_WORKSPACE_OK=0;
bool global_preference=true, refuse=false; unsigned writes=0;
std::optional<Values> ReadLinksSettings(const Core&) { Values v;v.flags[0]=global_preference;return v; }
struct WindowsWindow {
  std::unique_ptr<GlobalGlanceHotKey> links_hotkey_;
  std::unique_ptr<ScopedKeepAlive> links_keep_alive_;
  std::wstring links_status_; unsigned notifications=0,publications=0;
  HKL links_layout_=0;
  bool links_unsupported_status_=false;
  bool links_recording_=false;
  uint64_t links_shortcut_generation_=0, policy=7;
  bool links_syncing_=false, recording=false, quitting=false;
  WindowsWindow* primary=this;
  WindowsWindow* ApplicationPrimaryOwner()const {return primary;}
  bool ShortcutRecording()const{return primary->recording;}
  uint64_t ShortcutGeneration()const{return primary->policy;}
  std::optional<Binding> GlobalGlanceBinding()const{
    return Binding{0,ShortcutGeneration()==7?u"N":u"Y",3};
  }
  bool ApplicationQuitPending(){return quitting;}
  std::optional<GlobalGlanceHotKey::Chord> GlobalGlanceChord()const{
    if(layout==3)return std::nullopt;
    return GlobalGlanceHotKey::Chord{layout==1 && ShortcutGeneration()==7 ? 78u : 89u,3,ShortcutGeneration()};
  }
  bool full_core=true, pinned_glance_bound_=true, pinned_glance_ui_=true;
  bool pinned_glance_factory_=true, pinned_traffic_=true;
  bool SupportsGlobalGlanceShortcut()const{return true;}
  bool SupportsPinnedGlance()const{return true;}
  bool SupportsBrowserShortcuts()const{return true;}
  bool AdmitLinksSettings(HWND,LinksSettingsAction)const{return full_core;}
  std::optional<Core> GetLinksSettingsCore()const{
    return full_core?GetLinksPreferencesCore():std::nullopt;
  }
  std::optional<Core> GetLinksPreferencesCore()const {
    return Core{nullptr,+[](void*,int,int expected,int value,char**){++writes;if(refuse||global_preference!=bool(expected))return 1;global_preference=value;return 0;},+[](char*){}};
  }
  void NotifyOtherWindowOfWorkspaceChange(){++notifications;}
  struct Editor {
    bool available=false, enabled=false;
    std::wstring status,label;
    int reads=0;
    static void display(void* sink,bool enabled,bool available,const wchar_t* key,const wchar_t* text){
      auto* editor=static_cast<Editor*>(sink);
      ++editor->reads;
      editor->available=available;
      editor->enabled=enabled;
      editor->status=text;
      editor->label=key;
    }
    void refresh(HWND hwnd, WindowsWindow* owner){
      if(this==owner->pinned_settings_links_) {
        assert(owner->ReadPinnedLinks(hwnd,this,[](void* sink,const LinksSettingsDisplay& value){
          display(sink,value.global_glance,value.can_use_global,value.shortcut_label,value.status);
        }));
      } else {
        assert(owner->ReadGlanceShortcut(this,display));
      }
    }
  } *pinned_settings_links_=nullptr, *glance_launcher_settings_api_=nullptr;
  HWND host_=&owned_window;
  WindowsWindow* PinnedSettingsContext(){return this;}
  struct Owner {
    WindowsWindow* window;
    explicit operator bool()const{return window;}
    WindowsWindow* get()const{return window;}
  };
  std::vector<Owner> owners;
  auto RegularWindowOwners(){++publications;return owners;}
"""
            + lease
            + "\n"
            + publish
            + "\n"
            + refresh_bound
            + "\n"
            + full_read
            + "\n"
            + compact_read
            + "\n"
            + failure
            + "\n"
            + refresh
            + "\n"
            + layout
            + r"""
};
struct Parts {
  std::shared_ptr<WindowsWindow> window_;
  std::unique_ptr<ScopedKeepAlive> keep_alive_;
  std::unique_ptr<int> restore_close_primary_,windowless_external_;
  std::vector<int> regular_windows_; std::deque<int> external_links_; bool primary_closed_=false;
  unsigned wakes=0;void WakeExternal(){++wakes;}
"""
            + closed
            + r"""
};
int main() {
  auto owner=std::make_shared<WindowsWindow>(); unsigned pressed=0; uint64_t generation=0;
  owner->links_hotkey_=std::make_unique<GlobalGlanceHotKey>([&](uint64_t value){++pressed;generation=value;},[&](const wchar_t* text){owner->GlobalGlanceRegistrationFailed(text);});
  auto& hotkey=*owner->links_hotkey_;
  assert(hotkey.Sync(std::nullopt)&&registers==0);
  assert(hotkey.Sync(GlobalGlanceHotKey::Chord{78,3,1})&&registers==1);
  assert(hotkey.Matches(GlobalGlanceHotKey::Chord{78,3,1}));
  assert(!hotkey.Matches(GlobalGlanceHotKey::Chord{78,3,2}));
  assert(!hotkey.Matches(GlobalGlanceHotKey::Chord{79,3,1}));
  assert(!hotkey.Matches(std::nullopt));
  assert(hotkey.Sync(GlobalGlanceHotKey::Chord{78,3,1})&&registers==1);
  Press(78,3); assert(pressed==1&&generation==1); Press(79,3); assert(pressed==1);
  owner->SyncLinksKeepAlive(true,false,false); assert(keepalives==1);
  Parts parts;parts.window_=owner;parts.keep_alive_=std::make_unique<ScopedKeepAlive>(KeepAliveOrigin::BROWSER,KeepAliveRestartOption::DISABLED);
  assert(keepalives==2);parts.WindowClosed();assert(parts.window_==owner&&parts.primary_closed_&&keepalives==1&&parts.wakes==1);
  assert(hotkey.Sync(std::nullopt));owner->SyncLinksKeepAlive(true,true,false);assert(keepalives==1);
  Press(78,3);assert(pressed==1);
  owner->SyncLinksKeepAlive(true,false,true);assert(keepalives==0);
  assert(hotkey.Sync(GlobalGlanceHotKey::Chord{79,3,2}));owner->SyncLinksKeepAlive(true,false,false);assert(keepalives==1);
  Press(79,3);assert(pressed==2&&generation==2);
  assert(hotkey.Sync(std::nullopt));fail_register=true;
  assert(!hotkey.Sync(GlobalGlanceHotKey::Chord{80,3,3}));assert(!global_preference&&writes==1);
  owner->SyncLinksKeepAlive(false,false,false);assert(keepalives==0);
  fail_register=false;global_preference=true;refuse=true;
  owner->GlobalGlanceRegistrationFailed(L"Conflict");assert(global_preference&&writes==2&&owner->links_status_.find(L"could not save")!=std::wstring::npos);
  refuse=false;assert(hotkey.Sync(GlobalGlanceHotKey::Chord{80,3,4}));
  fail_unregister=true;assert(!hotkey.Sync(std::nullopt));assert(!hotkey.registered()&&!hotkey.released());
  Press(80,3);assert(pressed==2);fail_unregister=false;assert(hotkey.Sync(std::nullopt)&&hotkey.released());
  // A conflict at startup turns the switch off. The next explicit retry can
  // restore the same key even after a failure to persist the off state.
  global_preference=true;
  fail_register=true;
  owner->RefreshLinksEffects();
  assert(!global_preference && !owner->links_status_.empty() && !keepalives);
  const auto attempts=registers;
  owner->RefreshLinksEffects();
  assert(registers==attempts && !owner->links_status_.empty());
  global_preference=true;
  refuse=true;
  owner->RefreshLinksEffects();
  assert(global_preference && !os_registered && owner->links_status_.find(L"could not save")!=std::wstring::npos);
  fail_register=refuse=false;
  const auto publications=owner->publications;
  owner->RefreshLinksEffects();
  assert(os_registered && owner->links_status_.empty() && owner->publications==publications+1);
  assert(keepalives==1 && current_key==78);
  const int old_id=current_id;
  owner->recording=true;owner->RefreshLinksEffects();
  assert(!os_registered && keepalives==1);
  owner->recording=false;owner->RefreshLinksEffects();
  Press(78,3,old_id);assert(pressed==2);
  Press(78,3);assert(pressed==3 && generation==7);
  layout=2;owner->RefreshLinksLayout();
  assert(os_registered && current_key==89 && keepalives==1);
  const auto unchanged=registers;
  owner->RefreshLinksLayout();assert(registers==unchanged);
  Press(78,3);assert(pressed==3);
  Press(89,3);assert(pressed==4);
  layout=1;fail_register=true;owner->RefreshLinksLayout();
  assert(!os_registered && !global_preference && !keepalives && !owner->links_status_.empty());
  fail_register=false;global_preference=true;owner->RefreshLinksEffects();
  owner->links_status_=L"Profile is locked";
  owner->RefreshLinksEffects();assert(!owner->links_status_.empty());
  global_preference=false;fail_unregister=true;owner->RefreshLinksEffects();
  assert(!hotkey.registered() && !hotkey.released() && !keepalives);
  fail_unregister=false;owner->RefreshLinksEffects();
  assert(hotkey.released() && owner->links_status_.empty());
  // Both editors stay open while another layout needs an extra modifier.
  WindowsWindow secondary;
  secondary.primary=owner.get();
  WindowsWindow::Editor full,launcher,unbound;
  owner->pinned_settings_links_=&full;
  owner->glance_launcher_settings_api_=&unbound;
  secondary.full_core=false;
  secondary.pinned_settings_links_=&unbound;
  secondary.glance_launcher_settings_api_=&launcher;
  owner->owners={{owner.get()},{&secondary}};
  for(bool refuse_off:{false,true}){
    global_preference=true;refuse=refuse_off;layout=1;
    owner->RefreshLinksEffects();owner->PublishLinksSettings();
    assert(os_registered && full.available && launcher.available);
    layout=3;owner->RefreshLinksLayout();
    assert(!hotkey.registered() && !os_registered && !keepalives);
    for(auto* editor:{&full,&launcher})
      assert(!editor->available && editor->enabled==refuse_off && !editor->status.empty());
    const auto before=registers, saved=writes;
    layout=1;owner->RefreshLinksLayout();
    for(auto* editor:{&full,&launcher})
      assert(editor->available && editor->enabled==refuse_off && editor->status.empty());
    assert(global_preference==refuse_off && writes==saved);
    assert(registers==before+refuse_off && os_registered==refuse_off && keepalives==refuse_off);
    refuse=false;global_preference=false;owner->RefreshLinksEffects();
  }
  const auto off_attempts=registers;
  layout=3;owner->RefreshLinksLayout();
  assert(!full.available && !launcher.available);
  layout=1;owner->RefreshLinksLayout();
  assert(full.available && launcher.available && !os_registered && registers==off_attempts);
  for(bool* blocked:{&owner->recording,&owner->quitting}){
    global_preference=true;refuse=true;owner->RefreshLinksEffects();
    layout=3;owner->RefreshLinksLayout();
    const auto before=registers;
    *blocked=true;layout=1;owner->RefreshLinksLayout();
    assert(global_preference && !os_registered && registers==before);
    *blocked=false;owner->RefreshLinksEffects();
    assert(os_registered && registers==before+1);
    refuse=false;global_preference=false;owner->RefreshLinksEffects();
  }
  for(bool enabled:{false,true}){
    global_preference=enabled;owner->RefreshLinksEffects();
    owner->recording=true;owner->RefreshLinksEffects();
    for(auto* editor:{&full,&launcher})
      assert(editor->status==L"The global shortcut is paused while recording a shortcut.");
    layout=2;owner->RefreshLinksLayout();
    assert(!os_registered && full.status.find(L"paused")!=std::wstring::npos);
    owner->recording=false;owner->RefreshLinksEffects();
    assert(os_registered==enabled && full.status.empty() && launcher.status.empty());
    const auto reads=full.reads;
    owner->RefreshLinksEffects();
    assert(full.reads==reads && launcher.reads==reads);
    layout=1;owner->RefreshLinksLayout();
  }
  global_preference=false;owner->RefreshLinksEffects();
  ++owner->policy;owner->RefreshLinksEffects();
  assert(full.label==L"Y" && launcher.label==L"Y" && !os_registered);
  for(bool refuse_off:{false,true}){
    global_preference=true;refuse=refuse_off;owner->RefreshLinksEffects();
    fail_unregister=true;owner->recording=true;owner->RefreshLinksEffects();
    assert(!hotkey.registered() && !hotkey.released());
    for(auto* editor:{&full,&launcher})
      assert(editor->status.find(L"could not release")!=std::wstring::npos);
    layout=2;owner->RefreshLinksLayout();
    assert(!hotkey.released() && full.status.find(L"could not release")!=std::wstring::npos);
    fail_unregister=false;owner->RefreshLinksEffects();
    assert(hotkey.released() && !os_registered);
    for(auto* editor:{&full,&launcher})
      assert(editor->status.find(L"paused")!=std::wstring::npos);
    owner->recording=false;owner->RefreshLinksEffects();
    assert(os_registered==refuse_off && full.status.empty() && launcher.status.empty());
    global_preference=refuse=false;layout=1;owner->RefreshLinksEffects();
  }
  assert(!unbound.reads && full.reads==launcher.reads && full.reads>0);
  // The bounded application ID range rolls over only on a fresh message target.
  const auto original_windows=windows_created;
  for(uint64_t i=1;i<=0xbfff;++i)
    assert(hotkey.Sync(GlobalGlanceHotKey::Chord{78,3,i}));
  assert(windows_created==original_windows+1);
  Press(78,3);assert(pressed==5 && generation==0xbfff);
  owner->links_hotkey_.reset();owner->SyncLinksKeepAlive(false,false,true);assert(keepalives==0);
  assert(!os_registered);
}
"""
        )
        self.compile_run(source, {"windows.h": windows, "base/functional/callback.h": callback})

    def test_global_conflict_is_announced_once_and_removed_on_recovery(self):
        ui = (ROOT / "platforms/windows/WinUI/LinksSettings.h").read_text()
        self.compile_run(
            r"""
#include <array>
#include <cassert>
#include <cstdint>
#include <memory>
#include <string>
#include "platforms/windows/WinUI/GlanceArchiveChoices.h"
using namespace aven::winui;
struct LinksSettingsDisplay {
  bool global_glance=false, modifier_glance=false, external_glance=false, pinned_quick_view=false;
  int archive_hours=6;
  bool can_open_glance=true, can_use_global=true;
  const wchar_t* shortcut_label=L"Ctrl+Alt+N";
  const wchar_t* status=L"Conflict";
};
struct View {
  std::shared_ptr<int> lifetime_=std::make_shared<int>(1);
  std::weak_ptr<int> owner_=lifetime_;
  struct Reader {
    LinksSettingsDisplay current;
    bool read(int,int,void* sink,void(*visit)(void*,const LinksSettingsDisplay&)){
      visit(sink,current);
      return true;
    }
  } callbacks_;
  int context_=0,settings_=1,hours_=0;
  std::array<bool,4> values_{};
  std::wstring local_error_,status_text_,shortcut_;
  bool calling_=false,readable_=false,can_open_=false,can_global_=false;
  void Render() {}
"""
            + method(ui, "  bool Refresh()")
            + r"""
};
int main(){
  View view;
  view.local_error_=L"Conflict";
  assert(view.Refresh() && view.can_open_ && !view.values_[0] && view.can_global_);
  assert(view.shortcut_==L"Ctrl+Alt+N" && view.status_text_==L"Conflict" && view.local_error_.empty());
  auto& current=view.callbacks_.current;
  current.status=L""; current.global_glance=true;
  assert(view.Refresh() && view.values_[0] && view.can_open_);
  assert(view.status_text_.empty() && view.local_error_.empty());
  view.local_error_=L"Another setting failed";
  assert(view.Refresh() && !view.local_error_.empty());
}
"""
        )

    def test_waiting_hover_cannot_open_or_promote_after_preference_change(self):
        native = (ROOT / "platforms/windows/chromium/pinned_link_hover_preview.h").read_text()
        prepared = method(native, "  void Prepared(")
        load = prepared[prepared.index("    content::NavigationController::LoadURLParams load(") :]
        self.compile_run(
            r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include "platforms/windows/chromium/link_hover_policy.h"
using namespace aven;
namespace base {
int now=0;
struct TimeTicks { static int Now(){return now;} };
int Milliseconds(int value){return value;}
int BindOnce(auto...){return 0;}
}
#define FROM_HERE 0
constexpr int VK_LBUTTON=1,VK_MBUTTON=2,VK_RBUTTON=3;
using HWND=int;
constexpr int VK_ESCAPE=27,WM_KEYDOWN=10,WM_SYSKEYDOWN=11;
struct MSG { HWND hwnd; int message,wParam; };
bool IsChild(HWND parent,HWND child){return parent==1 && child==2;}
struct POINT { int x=0,y=0; };
POINT cursor{11,16};
bool GetCursorPos(POINT* point){*point=cursor;return true;}
int buttons=0,capture=0,releases=0;
int GetAsyncKeyState(int key){return key==VK_LBUTTON?buttons:0;}
HWND GetCapture(){return capture;}
std::function<void()> on_release;
bool ReleaseCapture(){
  assert(capture==2 && !buttons);
  ++releases;
  capture=0;
  if(on_release) on_release();
  return true;
}
namespace gfx {
struct PointF {
  float px=0,py=0;
  float x()const{return px;}
  float y()const{return py;}
};
}
namespace blink {
struct WebPointerProperties {enum class Button {kLeft,kRight};};
struct WebInputEvent {enum class Type {kMouseUp,kMouseDown,kMouseMove};};
struct WebMouseEvent {
  WebInputEvent::Type type;
  WebPointerProperties::Button button=WebPointerProperties::Button::kLeft;
  int flags=1;
  gfx::PointF point{};
  auto PositionInScreen()const{return point;}
  auto GetType()const{return type;}
  int GetModifiers()const{return flags;}
};
}
namespace ui { constexpr int PAGE_TRANSITION_LINK=1; }
namespace url { struct Origin {}; }
namespace content {
struct NavigationController {
  struct LoadURLParams {
    explicit LoadURLParams(auto url){assert(url.id==1);}
    int transition_type=0;
    url::Origin initiator_origin;
  };
  int loads=0;
  void LoadURLWithParams(LoadURLParams){++loads;}
};
struct Frame {
  Frame* GetWeakDocumentPtr(){return this;}
};
struct WebContents : std::enable_shared_from_this<WebContents> {
  Frame frame;
  NavigationController controller;
  auto& GetController(){return controller;}
  bool muted=true;
  void SetDelegate(void*){}
  void SetAudioMuted(bool value){muted=value;}
  auto GetWeakPtr(){return shared_from_this();}
  Frame* GetPrimaryMainFrame(){return &frame;}
  bool IsBeingDestroyed(){return false;}
  bool IsCrashed(){return false;}
};
}
struct GURL {
  int id;
  bool operator==(const GURL&)const=default;
  bool is_empty()const{return !id;}
  bool SchemeIsHTTPOrHTTPS()const{return true;}
  bool has_username()const{return false;}
  bool has_password()const{return false;}
  int spec()const{return id;}
};
struct PinnedLinkHoverPreview {
  std::shared_ptr<content::WebContents> source_;
  struct Document {
    content::Frame* frame=nullptr;
    auto AsRenderFrameHostIfValid()const{return frame;}
    void operator=(content::Frame* f){frame=f;}
  } document_;
  struct {
    struct {std::optional<int> value=1; auto Run()const{return value;}} modifier;
    struct {bool value=true; bool Run()const{return value;}} shift_click;
    struct {
      bool visible=true;
      bool Run(content::WebContents*,bool)const{return visible && (!capture || capture==2);}
    } admit;
    struct {
      std::string profile="own";
      std::string Run(GURL,std::string,bool)const{return profile;}
    } resolve;
    struct {int calls=0; void Run(std::string,int){++calls;}} prepare;
    struct {
      std::unique_ptr<content::WebContents> adopted;
      void Run(GURL url,std::string profile,POINT anchor,std::unique_ptr<content::WebContents> web) {
        assert(url.id==1 && profile=="own" && anchor.x==11 && anchor.y==16 && !capture);
        assert(web && !adopted && !web->muted && web->controller.loads==1);
        adopted=std::move(web);
      }
    } promote;
  } callbacks_;
  bool owner_hooked_=true,observed_shift_click_=false,preparing_=false,alt_menu_pending_=false;
  std::optional<int> observed_modifier_,dwell_;
  GURL url_{},target_url_{};
  std::string profile_id_;
  std::set<std::pair<int,std::string>> redirects_;
  int generation_=0,owner_=1;
  POINT anchor_{},pointer_{};
  std::optional<POINT> press_;
  gfx::PointF press_dip_;
  bool swallowed_press_=false,redirect_pending_=false;
  std::unique_ptr<content::WebContents> page_;
  double Scale()const{return 1;}
  unsigned Modifiers(int flags)const{return flags;}
  void Observe(void*){}
  void ClearZoom(content::WebContents*){}
  void ReleaseLinkHoverPage(content::WebContents& page){assert(page.muted);}
  struct Web { void SetWebContents(void*){} } *web_=nullptr;
  std::optional<int> ax_,input_,widget_;
  struct {bool window=false;} key_;
  struct {void Start(int,int,PinnedLinkHoverPreview*,void(PinnedLinkHoverPreview::*)()){}} timer_;
  struct {int GetWeakPtr(){return 1;}} weak_;
  void Prepared(){}
  void Reset(bool=false){
    press_.reset();page_.reset();profile_id_.clear();
    ++generation_;dwell_.reset();source_.reset();key_.window=false;preparing_=false;
  }
  unsigned modifiers=2;
  unsigned ActualModifiers(){return modifiers;}
  bool OpenCard(){key_.window=true; return true;}
  void EnterFrame(){}
  void LoadPreparedPage() {
"""
            + load
            + "\n"
            + "\n".join(
                method(native, signature)
                for signature in (
                    "  void LinkChanged(",
                    "  bool Current(",
                    "  bool CanExpand(",
                    "  bool WithinPress(",
                    "  bool CanPromote(",
                    "  bool Mouse(",
                    "  std::unique_ptr<content::WebContents> ReleasePage(",
                    "  void ObserveInput(",
                    "  void Tick(",
                )
            )
            + r"""
};
int main(){
  auto page=std::make_shared<content::WebContents>();
  for (bool before_open:{true,false}) for (bool shift:{true,false}) {
    PinnedLinkHoverPreview preview;
    base::now=0;preview.LinkChanged(page.get(),GURL{1});
    assert(preview.Current() && preview.dwell_ && preview.CanExpand(3));
    if(!before_open) {
      base::now=405;preview.Tick();
      assert(preview.key_.window && preview.preparing_ && preview.callbacks_.prepare.calls==1);
    }
    if(shift) preview.callbacks_.shift_click.value=false;
    else preview.callbacks_.modifier.value=2;
    assert(!preview.Current());
    base::now=410;preview.Tick();
    assert(!preview.key_.window && !preview.source_ && !preview.dwell_);
    assert(preview.callbacks_.prepare.calls==!before_open);
  }

  // Changing the target restarts dwell. A foreign Escape cannot cancel it.
  PinnedLinkHoverPreview waiting;
  base::now=0;waiting.LinkChanged(page.get(),GURL{1});
  base::now=399;waiting.LinkChanged(page.get(),GURL{2});
  base::now=400;waiting.Tick();
  assert(!waiting.key_.window);
  waiting.ObserveInput({3,WM_KEYDOWN,VK_ESCAPE});
  assert(waiting.Current());
  waiting.ObserveInput({1,WM_KEYDOWN,VK_ESCAPE});
  base::now=900;waiting.Tick();
  assert(!waiting.source_ && !waiting.callbacks_.prepare.calls);

  using Type=blink::WebInputEvent::Type;
  using Button=blink::WebPointerProperties::Button;
  const blink::WebMouseEvent down{Type::kMouseDown},up{Type::kMouseUp};
  enum Scenario { NoCapture, Captured, RightUp, Escape, Drag, AwayBack, NewURL, Navigation,
                  Modal, Locked, Redirect, StillDown, ForeignCapture, Reentry, NewCapture };
  for(auto scenario:{NoCapture,Captured,RightUp,Escape,Drag,AwayBack,NewURL,Navigation,Modal,
                     Locked,Redirect,StillDown,ForeignCapture,Reentry,NewCapture}){
    PinnedLinkHoverPreview hover;
    base::now=0;cursor={11,16};buttons=capture=releases=0;on_release={};
    hover.LinkChanged(page.get(),GURL{1});
    base::now=399;hover.Tick();
    assert(!hover.key_.window);
    base::now=400;hover.Tick();
    assert(hover.key_.window && hover.callbacks_.prepare.calls==1);
    hover.page_=std::make_unique<content::WebContents>();
    hover.LoadPreparedPage();
    auto* original=hover.page_.get();
    hover.preparing_=false;
    hover.modifiers=0;hover.Tick();
    hover.ObserveInput({2,WM_KEYDOWN,65});
    assert(hover.key_.window && hover.Mouse(page.get(),down));
    switch(scenario) {
      case NoCapture:
        cursor.x+=1;
        assert(hover.Mouse(page.get(),{Type::kMouseMove,Button::kLeft,1,{1,0}}));
        base::now+=25;hover.Tick();
        cursor.x+=1;
        assert(hover.Mouse(page.get(),{Type::kMouseMove,Button::kLeft,1,{2,0}}));
        base::now+=25;hover.Tick();
        break;
      case Captured: capture=2;break;
      case RightUp: assert(!hover.Mouse(page.get(),{Type::kMouseUp,Button::kRight}));break;
      case Escape:
        hover.ObserveInput({2,WM_KEYDOWN,VK_ESCAPE});
        hover.modifiers=2;base::now+=500;hover.Tick();
        assert(!hover.source_ && !hover.dwell_ && !hover.key_.window);
        break;
      case Drag:
        // The queued excursion matters even if the OS cursor has already returned.
        assert(hover.Mouse(page.get(),{Type::kMouseMove,Button::kLeft,1,{2,1}}));
        break;
      case AwayBack:
        cursor.x+=3;base::now+=25;hover.Tick();
        cursor.x-=3;base::now+=25;hover.Tick();
        break;
      case NewURL: hover.LinkChanged(page.get(),GURL{2});break;
      case Navigation: hover.document_.frame=nullptr;break;
      case Modal: hover.callbacks_.admit.visible=false;break;
      case Locked: hover.callbacks_.resolve.profile.clear();break;
      case Redirect: hover.redirect_pending_=true;break;
      case StillDown: capture=2;buttons=0x8000;break;
      case ForeignCapture: capture=7;break;
      case Reentry: capture=2;on_release=[&]{hover.LinkChanged(page.get(),GURL{2});};break;
      case NewCapture: capture=2;on_release=[]{capture=3;};break;
    }
    assert(!hover.callbacks_.promote.adopted);
    assert(hover.Mouse(page.get(),up));
    assert(!hover.Mouse(page.get(),up));
    if(scenario==Captured || scenario==NoCapture)
      assert(hover.callbacks_.promote.adopted.get()==original);
    else
      assert(!hover.callbacks_.promote.adopted);
    assert(releases==(scenario==Captured || scenario==Reentry || scenario==NewCapture));
    assert(hover.callbacks_.prepare.calls==1);
    if(scenario==Reentry) assert(hover.target_url_.id==2 && hover.source_);
  }
}
"""
        )

    def test_actual_owned_page_navigation_tail_loads_or_resumes_the_same_page_once(self):
        native = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = native.index("content::WebContents* WindowsWindow::PinnedGlanceController::OpenLink(")
        end = native.index("\nbool WindowsWindow::PinnedGlanceController::OpenFromGlance(", start)
        owning = native[start:end]
        self.assertIn("Initialize(request.url, nullptr, std::move(created), false)", owning)
        self.assertIn("!origin->MatchesModifierGlance(request, true)", owning)
        tail = owning[owning.index("  const auto page = self->page_->GetWeakPtr();") : owning.rindex("\n}")]
        source = (
            r"""
#include <cassert>
#include <functional>
#include <memory>
#include <tuple>
#include <utility>
#include <vector>
#include <optional>
#include <string>
#define FROM_HERE 0
namespace base {
template<class T> struct WeakPtr { T* value=nullptr;std::weak_ptr<bool> alive;
  T* get()const{auto flag=alive.lock();return flag&&*flag?value:nullptr;}
  explicit operator bool()const{return get();}T* operator->()const{return get();}
};
inline std::vector<std::function<void()>> tasks;
struct SingleThreadTaskRunner {static SingleThreadTaskRunner* GetCurrentDefault(){static SingleThreadTaskRunner runner;return &runner;}
 template<class F>void PostTask(int,F f){tasks.emplace_back(std::move(f));}
};
template<class F,class...A>auto BindOnce(F f,A...a){return [f,arguments=std::make_tuple(std::move(a)...)]()mutable{std::apply(f,std::move(arguments));};}
}
namespace content {
struct NavigationHandle{};
struct OpenURLParams{int marker=1;};
struct NavigationController {
 struct LoadURLParams{int marker;int frame_tree_node_id=0;std::optional<int> initiator_origin;int source_site_instance=0;std::string extra_headers;
 explicit LoadURLParams(const OpenURLParams& p):marker(p.marker),source_site_instance(1),extra_headers("source headers"){}
 explicit LoadURLParams(int url):marker(url){}
 };
 unsigned loads=0;int marker=0;NavigationHandle navigation;
 NavigationHandle* LoadURLWithParams(const LoadURLParams& p){assert(p.frame_tree_node_id==0);
 if(p.marker==99)assert(p.initiator_origin&&p.source_site_instance==0&&p.extra_headers.empty());
 ++loads;marker=p.marker;return &navigation;}
};
struct WebContents {
 std::shared_ptr<bool> alive=std::make_shared<bool>(true);NavigationController controller;unsigned resumes=0;
 ~WebContents(){*alive=false;}base::WeakPtr<WebContents> GetWeakPtr(){return {this,alive};}
 NavigationController& GetController(){return controller;}void ResumeLoadingCreatedWebContents(){++resumes;}
};
}
struct Callback {std::function<void(content::NavigationHandle&)> f;explicit operator bool()const{return !!f;}
 void Run(content::NavigationHandle& navigation){std::exchange(f,{})(navigation);}
};
struct Controller:std::enable_shared_from_this<Controller>{
 using PinnedGlanceController=Controller;
 enum class Phase{kLive,kRetired};Phase phase_=Phase::kLive;bool current=true,accessible=true;
 std::unique_ptr<content::WebContents> page_=std::make_unique<content::WebContents>();
 static inline std::shared_ptr<Controller> registered;
 int ContextToken()const{return 1;}static std::shared_ptr<Controller> Pin(int){return registered;}
 bool Current()const{return current;}bool AccessAllowed()const{return accessible;}
 static content::WebContents* Transfer(std::shared_ptr<Controller> self,bool resume,const content::OpenURLParams* params,Callback callback,bool reassigned=false){
 struct Request{struct Source{std::string profile_id="same";}source;std::string profile="same";int url=99;}request;
 if(reassigned)request.source.profile_id="other";
"""
            + tail
            + r"""
 }
};
int main(){
 using Controller=Controller;content::OpenURLParams params{42};unsigned callbacks=0;
 auto fresh=std::make_shared<Controller>();Controller::registered=fresh;auto* original=fresh->page_.get();
 assert(Controller::Transfer(fresh,false,&params,Callback{[&](auto&){++callbacks;}})==original);
 assert(original->controller.loads==1&&original->controller.marker==42&&original->resumes==0&&callbacks==1&&base::tasks.empty());
 auto assigned=std::make_shared<Controller>();Controller::registered=assigned;original=assigned->page_.get();
 assert(Controller::Transfer(assigned,false,&params,{},true)==original);assert(original->controller.loads==1&&original->controller.marker==99);
 auto created=std::make_shared<Controller>();Controller::registered=created;original=created->page_.get();
 assert(Controller::Transfer(created,true,nullptr,{})==original);
 assert(original->controller.loads==0&&original->resumes==0&&base::tasks.size()==1);
 auto run=std::move(base::tasks.back());base::tasks.clear();run();assert(original->resumes==1&&original->controller.loads==0);
 Controller::Transfer(created,true,nullptr,{});created->accessible=false;
 run=std::move(base::tasks.back());base::tasks.clear();run();assert(original->resumes==1);
 created->accessible=true;Controller::Transfer(created,true,nullptr,{});Controller::registered.reset();created.reset();
 run=std::move(base::tasks.back());base::tasks.clear();run();
}
"""
        )
        self.compile_run(source)

    def test_glance_archive_picker_uses_supported_unique_intervals(self):
        self.compile_run(
            r"""
#include "platforms/windows/WinUI/GlanceArchiveChoices.h"
#include <cassert>
#include <string_view>
int main() {
  using namespace aven::winui;
  constexpr int hours[] = {0, 1, 6, 12, 24, 168, 720};
  constexpr std::wstring_view labels[] = {L"Never", L"1 hour", L"6 hours", L"12 hours", L"24 hours", L"7 days", L"30 days"};
  static_assert(std::size(kGlanceArchiveChoices) == std::size(hours));
  for (int index = 0; index < 7; ++index) {
    assert(GlanceArchiveIndex(hours[index]) == index);
    assert(kGlanceArchiveChoices[index].label == labels[index]);
  }
  assert(GlanceArchiveIndex(-1) == -1 && GlanceArchiveIndex(5) == -1);
}
"""
        )

    def test_glance_timer_renews_reading_time_and_only_closes_idle_background_pages(self):
        window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        begin = window.index("void WindowsWindow::PinnedGlanceController::ArchiveInactiveAll()")
        end = window.index("void WindowsWindow::PinnedGlanceController::RequestClose(", begin)
        self.compile_run(
            r"""
#include <cassert>
#include <map>
#include <memory>
#include <vector>
using HWND = int;
constexpr int GW_OWNER = 4;
HWND foreground = 0, popupOwner = 0;
HWND GetForegroundWindow() { return foreground; }
HWND GetWindow(HWND, int) { return popupOwner; }
bool quitting = false;
bool ApplicationQuitPending() { return quitting; }
struct Action {
  int calls = 0;
  bool value = true;
  bool Run() { ++calls; return value; }
  explicit operator bool() const { return true; }
};
struct Session { Action can_archive, archive, touch; };
class WindowsWindow {
 public:
  struct PinnedGlanceController {
    enum class Phase { kLive, kClosing };
    Phase phase_ = Phase::kLive;
    bool quiet = true, loaded = true, access_parked_ = false;
    int hwnd = 0, closes = 0;
    std::unique_ptr<Session> session_ = std::make_unique<Session>();
    static auto& Registry() {
      static std::map<int, std::shared_ptr<PinnedGlanceController>> entries;
      return entries;
    }
    static auto Pin(int id) { return Registry().at(id); }
    int ContextToken() { return hwnd; }
    HWND Window() { return hwnd; }
    bool Current() { return true; }
    bool AccessAllowed() { return true; }
    bool ArchiveDocumentSafe() { return quiet; }
    bool ReadyDocument() { return loaded; }
    void RequestClose(bool archive) { assert(archive); ++closes; phase_ = Phase::kClosing; }
    static void ArchiveInactiveAll();
  };
};
#include "archive_tick.inc"
int main() {
  using Glance = WindowsWindow::PinnedGlanceController;
  auto& pages = Glance::Registry();
  for (int id = 1; id <= 7; ++id) {
    pages[id] = std::make_shared<Glance>();
    pages[id]->hwnd = id;
  }
  foreground = 1;
  pages[2]->quiet = false;
  pages[3]->loaded = false;
  pages[4]->access_parked_ = true;
  pages[5]->session_->can_archive.value = false;
  pages[6]->phase_ = Glance::Phase::kClosing;
  quitting = true;
  Glance::ArchiveInactiveAll();
  assert(!pages[7]->closes);
  quitting = false;
  Glance::ArchiveInactiveAll();
  foreground = 8;
  popupOwner = 1;
  Glance::ArchiveInactiveAll();
  assert(pages[1]->session_->touch.calls == 2);
  assert(pages[1]->session_->can_archive.calls == 0);
  for (int id = 1; id <= 6; ++id) assert(!pages[id]->closes);
  assert(pages[7]->closes == 1);
}
""",
            {"archive_tick.inc": window[begin:end]},
        )

    def test_actual_media_observer_refuses_active_unknown_unload_and_capture_pages(self):
        common = r"""
#pragma once
#include <compare>
namespace content {
using GlobalRenderFrameHostId=int;
struct MediaPlayerId { int frame_routing_id=1,id=1; auto operator<=>(const MediaPlayerId&)const=default; };
struct WebContents;
struct RenderFrameHost { int id=1;WebContents* owner=nullptr;int GetGlobalId()const{return id;}static RenderFrameHost* FromID(int); };
inline RenderFrameHost frame;
inline RenderFrameHost* RenderFrameHost::FromID(int id){return id==frame.id?&frame:nullptr;}
// Chromium seeds a blank page with a history entry before the first load.
struct NavigationController { bool initial=true;bool IsInitialBlankNavigation()const{return initial;} };
struct WebContents {
 NavigationController controller;bool destroyed=false,audible=false,captured=false,video=false,document=false,unload=false;
 NavigationController& GetController(){return controller;}
 bool IsBeingDestroyed()const{return destroyed;} bool IsCurrentlyAudible()const{return audible;} bool IsBeingCaptured()const{return captured;}
 bool HasPictureInPictureVideo()const{return video;} bool HasPictureInPictureDocument()const{return document;} bool NeedToFireBeforeUnloadOrUnloadEvents()const{return unload;}
 static WebContents* FromRenderFrameHost(RenderFrameHost* host){return host->owner;}
};
class WebContentsObserver {
 public:struct MediaPlayerInfo{};enum class MediaStoppedReason{Stopped};
 explicit WebContentsObserver(WebContents* page):page_(page){} virtual ~WebContentsObserver()=default;
 WebContents* web_contents()const{return page_;}
 virtual void MediaStartedPlaying(const MediaPlayerInfo&,const MediaPlayerId&){}
 virtual void MediaStoppedPlaying(const MediaPlayerInfo&,const MediaPlayerId&,MediaStoppedReason){}
 virtual void MediaDestroyed(const MediaPlayerId&){}
 virtual void OnFrameIsCapturingMediaStreamChanged(RenderFrameHost*,bool){}
 virtual void RenderFrameDeleted(RenderFrameHost*){}
 private:WebContents* page_;
};
class PeerConnectionTrackerHostObserver {
 public:
 virtual ~PeerConnectionTrackerHostObserver()=default;
 virtual void OnPeerConnectionUpdated(int,int,const std::string&,const std::string&){}
 virtual void OnPeerConnectionRemoved(int,int){}
};
}
"""
        wrappers = {
            f"content/public/browser/{name}.h": '#include "common.h"\n'
            for name in [
                "media_player_id",
                "peer_connection_tracker_host_observer",
                "navigation_controller",
                "render_frame_host",
                "web_contents",
                "web_contents_observer",
            ]
        }
        wrappers["common.h"] = common
        window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = window.index("GlanceArchiveActivity::GlanceArchiveActivity(")
        end = window.index("GlobalGlanceHotKey::GlobalGlanceHotKey(", start)
        wrappers["activity.inc"] = window[start:end]
        self.compile_run(
            r"""
#include <string>
#include "platforms/windows/chromium/glance_archive_activity.h"
namespace aven {
#include "activity.inc"
}
#include <cassert>
int main(){
 content::WebContents page;content::frame.owner=&page;aven::GlanceArchiveActivity activity(&page);
 auto* events=static_cast<content::WebContentsObserver*>(&activity);
 assert(activity.Quiet());page.audible=true;assert(!activity.Quiet());page.audible=false;
 for(bool* flag:{&page.captured,&page.video,&page.document,&page.unload,&page.destroyed}){*flag=true;assert(!activity.Quiet());*flag=false;}
 events->MediaStartedPlaying({},{});assert(!activity.Quiet());events->MediaStoppedPlaying({},{},content::WebContentsObserver::MediaStoppedReason::Stopped);assert(activity.Quiet());
 auto* peers=static_cast<content::PeerConnectionTrackerHostObserver*>(&activity);
 peers->OnPeerConnectionUpdated(2,3,"connectionstatechange","connected");assert(activity.Quiet());
 peers->OnPeerConnectionUpdated(1,3,"connectionstatechange","connected");assert(!activity.Quiet());peers->OnPeerConnectionRemoved(1,3);assert(activity.Quiet());
 events->OnFrameIsCapturingMediaStreamChanged(&content::frame,true);assert(!activity.Quiet());events->RenderFrameDeleted(&content::frame);assert(activity.Quiet());
 content::WebContents adopted;adopted.controller.initial=false;aven::GlanceArchiveActivity unknown(&adopted);assert(!unknown.Quiet());
}
""",
            wrappers,
        )

    def test_actual_postclose_archive_branch_saves_before_close_and_keeps_refusals(self):
        text = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        begin = text.index("void WindowsWindow::PinnedGlanceController::RequestClose(bool archive)")
        start = text.index("            if (!self || !self->Current()", begin)
        end = text.index("            self->page_->ClosePage();", start) + len("            self->page_->ClosePage();")
        branch = text[start:end]
        cancel_start = text.index("void WindowsWindow::PinnedGlanceController::CancelClose()")
        cancel_end = text.index("\nvoid WindowsWindow::PinnedGlanceController::FinishClose()", cancel_start)
        cancel = text[cancel_start:cancel_end]
        self.compile_run(
            r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
struct Frame{};struct WeakDocument{Frame* frame=nullptr;Frame* AsRenderFrameHostIfValid()const{return frame;}};
struct Page;
struct WeakPage{Page* value=nullptr;Page* get()const{return value;}};
struct Entry{int id=1;std::string url="https://owned.test/";int GetUniqueID()const{return id;}const std::string& GetURL()const{return url;}};
struct Navigation{Entry entry;bool pending=false,reload=false;Entry* GetLastCommittedEntry(){return &entry;}void* GetPendingEntry(){return pending?this:nullptr;}bool NeedsReload()const{return reload;}};
struct Page{Frame frame;Navigation navigation;std::string url="https://owned.test/",title="Owned",draft="kept draft";bool crashed=false,loading=false,completed=true;unsigned closed=0;
 Frame* GetPrimaryMainFrame(){return &frame;}Navigation& GetController(){return navigation;}
 const std::string& GetLastCommittedURL()const{return url;}const std::string& GetTitle()const{return title;}
 bool IsCrashed()const{return crashed;}bool IsLoading()const{return loading;}bool IsDocumentOnLoadCompletedInPrimaryMainFrame()const{return completed;}
 void ClosePage(){++closed;}
};
struct Session{
 bool refuse=false;unsigned commits=0,cancels=0;
 struct Archive{Session* owner;std::u16string Run(const std::string&,const std::string&,const std::string&){++owner->commits;return owner->refuse?u"Save refused":u"";}}archive{this};
 struct Finish{Session* owner;bool Run(const std::string&,bool closed){assert(!closed);++owner->cancels;return true;}}finish_close{this};
};
class WindowsWindow{public:class PinnedGlanceController{
 public:enum class Phase{kLive,kClosing};
 struct Document{WeakPage page;WeakDocument document;std::string url,title;int navigation;};
 std::unique_ptr<Page> page_=std::make_unique<Page>();std::unique_ptr<Session> session_=std::make_unique<Session>();
 std::optional<Document> close_document_;bool current=true,allowed=true,access_parked_=false,quiet=true,archive_requested_=true;
 Phase phase_=Phase::kClosing;std::string close_token_="token";std::u16string error_;unsigned refresh=0;
 PinnedGlanceController(){close_document_=Document{{page_.get()},{&page_->frame},page_->url,page_->title,1};}
 bool Current()const{return current;}bool AccessAllowed()const{return allowed;}bool ArchiveDocumentSafe()const{return quiet;}
 void Report(std::u16string error){error_=std::move(error);}void QueueRefresh(){++refresh;}
 void CancelClose();
};};
"""
            + cancel
            + r"""
using Controller=WindowsWindow::PinnedGlanceController;
void Pending(std::shared_ptr<Controller> self){using Phase=Controller::Phase;
"""
            + branch
            + r"""
}
int main(){
 auto good=std::make_shared<Controller>();Pending(good);assert(good->session_->commits==1&&good->page_->closed==1&&!good->archive_requested_);
 auto failed=std::make_shared<Controller>();failed->session_->refuse=true;Pending(failed);assert(failed->session_->commits==1&&failed->session_->cancels==1&&failed->page_->closed==0&&failed->page_->draft=="kept draft"&&failed->phase_==Controller::Phase::kLive);
 for(int scenario=0;scenario<8;++scenario){auto stale=std::make_shared<Controller>();Frame changed;
  if(scenario==0)stale->close_document_->document.frame=&changed;
  if(scenario==1)stale->page_->navigation.entry.id=2;
  if(scenario==2)stale->page_->url="https://changed.test/";
  if(scenario==3)stale->page_->title="Changed";
  if(scenario==4)stale->page_->loading=true;
  if(scenario==5)stale->page_->navigation.pending=true;
  if(scenario==6)stale->quiet=false;
  if(scenario==7)stale->allowed=false;
  Pending(stale);assert(stale->session_->commits==0&&stale->session_->cancels==1&&stale->page_->closed==0&&stale->page_->draft=="kept draft");
 }
 auto manual=std::make_shared<Controller>();manual->archive_requested_=false;Pending(manual);assert(manual->session_->commits==0&&manual->page_->closed==1);
 Pending(nullptr);
}
"""
        )


if __name__ == "__main__":
    unittest.main()
