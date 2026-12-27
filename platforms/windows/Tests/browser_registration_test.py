"""Exercise Aven's actual registration and Settings action with controlled OS peers.

Registry writes and ShellExecute are observed here; the disposable Windows
check separately verifies actual registration and Default Apps presentation.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


class BrowserRegistrationTest(unittest.TestCase):
    def test_registration_paths_write_failures_owner_retirement_and_settings_handoff(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        source = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        start = source.index("  bool OpenPinnedDefaultApps(HWND")
        method = source[start : source.index("  template <typename Context>", start)]
        peer = r"""
#pragma once
#include <cassert>
#include <cstdint>
#include <string>
#include <tuple>
#include <vector>
using HWND=void*;using INT_PTR=intptr_t;
using DWORD=unsigned;
constexpr int TRUE=1,CSTR_EQUAL=2;
int CompareStringOrdinal(const wchar_t* a,int n,const wchar_t* b,int m,int ignore){
  assert(ignore);return std::wstring(a,n)==std::wstring(b,m)?CSTR_EQUAL:0;
}
DWORD GetModuleFileNameW(void*,wchar_t*,DWORD){return 0;}
constexpr uintptr_t HKEY_CURRENT_USER=1;
constexpr int KEY_SET_VALUE=2,ERROR_SUCCESS=0,SW_SHOWNORMAL=1;
struct Write {std::wstring key,name,value;};
inline std::vector<Write> writes;
inline bool fail_create=false,fail_write=false,retired=false,fail_path=false;
inline unsigned creates=0;
inline HWND foreground=reinterpret_cast<HWND>(1);
inline std::wstring opened;
inline INT_PTR shell_result=33;
inline HWND GetForegroundWindow(){return foreground;}
inline void* ShellExecuteW(HWND owner,const wchar_t* verb,const wchar_t* uri,
                          const wchar_t* args,const wchar_t* directory,int show){
  assert(owner==foreground&&std::wstring(verb)==L"open"&&!args&&!directory&&show==SW_SHOWNORMAL);
  opened=uri;return reinterpret_cast<void*>(shell_result);
}
namespace base {
class FilePath {
 std::wstring path_;
 public:
 FilePath()=default;explicit FilePath(std::wstring path):path_(std::move(path)){}
 const std::wstring& value()const{return path_;}
 bool IsAbsolute()const{return path_.size()>2&&path_[1]==L':'&&path_[2]==L'\\';}
 FilePath DirName()const{return FilePath(path_.substr(0,path_.find_last_of(L'\\')));}
 FilePath Append(const wchar_t* name)const{return FilePath(path_+L"\\"+name);}
 bool IsParent(const FilePath& other)const{return other.path_.starts_with(path_+L"\\");}
 bool operator==(const FilePath&)const=default;
};
constexpr int FILE_EXE=1;
struct PathService {static bool Get(int key,FilePath* out){
 assert(key==FILE_EXE);*out=FilePath(L"C:\\Aven App\\chrome.exe");return !fail_path;
}};
namespace win {
class RegKey {
 std::wstring key_;
 public:
 int Create(uintptr_t hive,const wchar_t* key,int rights){
  assert(hive==HKEY_CURRENT_USER&&rights==KEY_SET_VALUE);++creates;key_=key;return fail_create?5:0;
 }
 int WriteValue(const wchar_t* name,const wchar_t* value){
  if(fail_write)return 5;writes.push_back({key_,name,value});return 0;
 }
};
}
}
struct Profiles {base::FilePath user_data_dir(){return base::FilePath(L"C:\\Browser Data");}};
struct Browser {Profiles profiles;Profiles* profile_manager(){return &profiles;}};
inline Browser browser;
inline Browser* g_browser_process=&browser;
struct Weak {explicit operator bool()const{return !retired;}};
struct Factory {Weak GetWeakPtr(){return {};}};
"""
        harness = r"""
#include "PEER"
#include "ACTUAL"
using aven::RegisterAvenBrowser;
class Window {
 public:
 Factory weak_factory_;bool admitted=true;
 enum class SetupPage { kWelcome, kDefaultBrowser };
 HWND setup_window_=nullptr;
 bool primary_ready_=false;
 SetupPage setup_page_=SetupPage::kWelcome;
 bool OwnsPinnedGeneralSettings(HWND)const{return admitted;}
ACTUAL_METHOD
};
void report(void* sink,const wchar_t* text){*static_cast<std::wstring*>(sink)=text;}
void reset(){writes.clear();opened.clear();creates=0;fail_create=fail_write=retired=fail_path=false;
 foreground=reinterpret_cast<HWND>(1);shell_result=33;}
int main(){
 const base::FilePath exe(L"C:\\Aven App\\chrome.exe"),data(L"C:\\Browser Data");
 if (aven::kWindowsNightly) {
   reset();
   assert(!RegisterAvenBrowser(exe,data));
   Window owner;std::wstring error;
   assert(!owner.OpenPinnedDefaultApps(foreground,&error,report));
   assert(error.find(L"Nightly")!=std::wstring::npos);
   assert(creates==0 && writes.empty() && opened.empty());
   return 0;
 }
 assert(RegisterAvenBrowser(exe,data));assert(writes.size()==12);
 unsigned protocols=0,commands=0;
 for(const auto& row:writes){
  assert(row.key.find(L"UserChoice")==std::wstring::npos);
  assert(row.key!=L"Software\\Classes\\http"&&row.key!=L"Software\\Classes\\https");
  if(row.key.ends_with(L"URLAssociations")){assert(row.value==L"AvenURL"&&(row.name==L"http"||row.name==L"https"));++protocols;}
  if(row.key.ends_with(L"shell\\open\\command")){
   assert(row.value==L"\"C:\\Aven App\\chrome.exe\" --aven-desktop --aven-desktop-swift --aven-winui-island --user-data-dir=\"C:\\Browser Data\" -- \"%1\"");++commands;
  }
 }
 assert(protocols==2&&commands==1);
 reset();assert(RegisterAvenBrowser(base::FilePath(L"C:\\Installed Aven\\Aven.exe"),data));
 bool id=false,run=false;
 for(const auto& row:writes){
   if(row.name==L"AppUserModelID") id=row.key==L"Software\\Classes\\AvenURL"&&row.value==L"Quiddance.Aven";
   if(row.key.ends_with(L"shell\\open\\command"))
     run=row.value==L"\"C:\\Installed Aven\\Aven.exe\" --aven-desktop --aven-desktop-swift --aven-winui-island --user-data-dir=\"C:\\Browser Data\" -- \"%1\"";
 }
 assert(id&&run);
 for(const auto& bad:{L"relative",L"C:\\Aven App",L"C:\\Aven App\\Data",L"C:\\bad\"path"}){
  reset();assert(!RegisterAvenBrowser(exe,base::FilePath(bad)));assert(creates==0&&writes.empty());
 }
 reset();assert(!RegisterAvenBrowser(base::FilePath(L"relative"),data));assert(creates==0);
 reset();fail_create=true;assert(!RegisterAvenBrowser(exe,data));assert(writes.empty());
 reset();fail_write=true;assert(!RegisterAvenBrowser(exe,data));assert(writes.empty());
 Window owner;std::wstring error;const HWND settings=reinterpret_cast<HWND>(1);
 reset();owner.admitted=false;assert(!owner.OpenPinnedDefaultApps(settings,&error,report));assert(creates==0&&opened.empty());owner.admitted=true;
 reset();foreground=nullptr;assert(!owner.OpenPinnedDefaultApps(settings,&error,report));assert(creates==0&&opened.empty());
 reset();fail_path=true;assert(!owner.OpenPinnedDefaultApps(settings,&error,report));assert(creates==0&&opened.empty()&&!error.empty());
 reset();fail_write=true;assert(!owner.OpenPinnedDefaultApps(settings,&error,report));assert(opened.empty());
 reset();retired=true;assert(!owner.OpenPinnedDefaultApps(settings,&error,report));assert(opened.empty());
 reset();shell_result=31;error.clear();assert(!owner.OpenPinnedDefaultApps(settings,&error,report));assert(!error.empty());
 reset();assert(owner.OpenPinnedDefaultApps(settings,&error,report));
 assert(opened==L"ms-settings:defaultapps?registeredAppUser=Aven");
 reset();owner.setup_window_=settings;
 assert(!owner.OpenPinnedDefaultApps(settings,&error,report)&&creates==0);
 owner.primary_ready_=true;
 assert(!owner.OpenPinnedDefaultApps(settings,&error,report)&&creates==0);
 owner.setup_page_=Window::SetupPage::kDefaultBrowser;
 foreground=nullptr;
 assert(!owner.OpenPinnedDefaultApps(settings,&error,report)&&creates==0);
 reset();assert(owner.OpenPinnedDefaultApps(settings,&error,report));
 assert(opened==L"ms-settings:defaultapps?registeredAppUser=Aven");
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-registration-") as tmp:
            root = Path(tmp)
            (root / "peer.h").write_text(peer)
            for header in ("windows.h", "base/files/file_path.h", "base/win/registry.h"):
                path = root / header
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('#include "peer.h"\n')
            test = root / "test.cc"
            client = ROOT / "platforms/windows/chromium"
            for channel in (client, client / "nightly"):
                for name in ("installed_browser.h", "installed_browser_path.h", "browser_registration.h"):
                    shutil.copyfile(client / name, root / name)
                shutil.copyfile(channel / "installed_channel.h", root / "installed_channel.h")
                test.write_text(
                    harness.replace("PEER", str(root / "peer.h"))
                    .replace("ACTUAL_METHOD", method)
                    .replace("ACTUAL", str(root / "browser_registration.h"))
                )
                binary = root / "test"
                subprocess.run([compiler, "-std=c++20", "-I", str(root), str(test), "-o", str(binary)], check=True)
                subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    unittest.main()
