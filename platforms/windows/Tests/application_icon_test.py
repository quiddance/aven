"""Compile Aven's actual icon helper against controlled window/API peers.

No Windows window, shell registration or browser profile is used. This verifies
our ownership/rollback logic, not the Windows SDK implementation or taskbar UI.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


class ApplicationIconTest(unittest.TestCase):
    def test_owned_windows_temporary_handles_missing_assets_and_partial_failure(self):
        compiler = os.environ.get("CXX") or shutil.which("clang++")
        self.assertIsNotNone(compiler)
        windows = r"""
#pragma once
#include <algorithm>
#include <cstdint>
#include <filesystem>
#include <string>
using DWORD = unsigned long;
using HICON = void*;
constexpr int MAX_PATH=260, IMAGE_ICON=1, LR_LOADFROMFILE=16;
inline std::wstring executable;
inline DWORD current_thread=42;
inline int loaded=0, destroyed=0;
inline bool bad_image=false;
inline DWORD GetCurrentThreadId() { return current_thread; }
inline DWORD GetModuleFileNameW(void*, wchar_t* out, DWORD size) {
  if(executable.size()>=size)return size;
  std::copy(executable.begin(),executable.end(),out);out[executable.size()]=0;
  return executable.size();
}
template<class C> HICON LoadImageW(void*,const C*,int,int,int,int) {
  if(bad_image)return nullptr;
  ++loaded;return reinterpret_cast<HICON>(uintptr_t(loaded));
}
inline void DestroyIcon(HICON icon) {
  if(!icon)std::abort();++destroyed;
}
"""
        appwindow = r"""
#pragma once
#include <functional>
#include <memory>
#include <stdexcept>
#include <vector>
namespace winrt::Microsoft::UI::Windowing {
struct WindowId { uint64_t Value; };
struct State {
  uint64_t id;
  std::filesystem::path icon,taskbar;
  unsigned icon_calls=0,taskbar_calls=0;
  bool fail_taskbar=false;
  std::function<void()> destroying;
};
class AppWindow {
 public:
  AppWindow()=default;
  explicit AppWindow(uint64_t id):state_(std::make_shared<State>()) {state_->id=id;}
  explicit operator bool() const {return bool(state_);}
  WindowId Id() const {return {state_->id};}
  template<class C> void SetIcon(const C* path) const {
    state_->icon=path;++state_->icon_calls;
  }
  template<class C> void SetTaskbarIcon(const C* path) const {
    ++state_->taskbar_calls;
    if(state_->fail_taskbar) {state_->fail_taskbar=false;throw std::runtime_error("refused");}
    state_->taskbar=path;
  }
  template<class F> void Destroying(F callback) const {
    state_->destroying=[callback]{callback(0,0);};
  }
  bool operator==(const AppWindow& other) const {return state_==other.state_;}
  const std::shared_ptr<State>& state() const {return state_;}
 private: std::shared_ptr<State> state_;
};
}
"""
        metadata = r"""
#pragma once
namespace winrt::Windows::Foundation::Metadata {
struct ApiInformation {
  static bool IsMethodPresent(const wchar_t*,const wchar_t*) {return true;}
};
}
"""
        harness = r"""
#include <cassert>
#include <fstream>
#include "ACTUAL_HEADER"
using namespace aven::winui;
using winrt::Microsoft::UI::Windowing::AppWindow;
int main(int argc,char** argv) {
  assert(argc==2);
  const auto root=std::filesystem::path(argv[1]);
  executable=(root/"Aven.exe").wstring();
  std::filesystem::create_directories(root/"AvenIcons");
  for(const auto name:{"ivory","cobalt","midnight","ember"})
    std::ofstream(root/"AvenIcons"/(std::string(name)+".ico"))<<"controlled";
  assert(!IsApplicationIcon("../foreign"));
  assert(!ValidateApplicationIcon("missing"));
  assert(ValidateApplicationIcon("ivory"));assert(loaded==1&&destroyed==1);
  bad_image=true;assert(!ValidateApplicationIcon("ivory"));
  assert(loaded==1&&destroyed==1);bad_image=false;
  std::vector<std::string> observed;
  auto retired=ObserveApplicationIcon([](auto){assert(false);});
  retired.reset();
  auto closing=ObserveApplicationIcon([](auto){throw std::runtime_error("closing");});
  auto about=ObserveApplicationIcon([&](auto name){
    assert(name==ApplicationIcons().selected);
    observed.emplace_back(name);
  });
  assert(ApplicationIcons().artwork.size()==2);
  AppWindow first(1),second(2);
  SetAppIcon(first);SetAppIcon(second);
  assert(ApplicationIcons().windows.size()==2);
  assert(ApplyApplicationIcon("cobalt"));
  assert(ApplicationIcons().selected=="cobalt");
  assert(first.state()->icon.filename()=="cobalt.ico");
  assert(second.state()->taskbar.filename()=="cobalt.ico");
  const auto first_calls=first.state()->icon_calls;
  current_thread=99;assert(!ApplyApplicationIcon("ember"));
  assert(first.state()->icon_calls==first_calls);current_thread=42;
  std::filesystem::remove(root/"AvenIcons/ember.ico");
  assert(!ApplyApplicationIcon("ember"));
  assert(first.state()->icon_calls==first_calls);
  second.state()->fail_taskbar=true;
  assert(!ApplyApplicationIcon("midnight"));
  assert(ApplicationIcons().selected=="cobalt");
  assert(first.state()->icon.filename()=="cobalt.ico");
  assert(first.state()->taskbar.filename()=="cobalt.ico");
  assert(second.state()->icon.filename()=="cobalt.ico");
  assert(second.state()->taskbar.filename()=="cobalt.ico");
  assert(observed==std::vector<std::string>{"cobalt"});
  first.state()->destroying();assert(ApplicationIcons().windows.size()==1);
  const auto closed_calls=first.state()->icon_calls;
  assert(ApplyApplicationIcon("ivory"));
  assert(first.state()->icon_calls==closed_calls);
  assert(second.state()->icon.filename()=="ivory.ico");
  AppWindow later(3);SetAppIcon(later);
  assert(later.state()->taskbar.filename()=="ivory.ico");
  assert((observed==std::vector<std::string>{"cobalt","ivory"}));
  about.reset();
  assert(ApplyApplicationIcon("cobalt")&&observed.size()==2);
  assert(loaded==destroyed);
}
""".replace("ACTUAL_HEADER", str(ROOT / "platforms/windows/WinUI/AppIcon.h"))
        with tempfile.TemporaryDirectory(prefix="aven-icon-helper-") as directory:
            path = Path(directory)
            for name, text in {
                "windows.h": windows,
                "winrt/Microsoft.UI.Windowing.h": appwindow,
                "winrt/Windows.Foundation.Metadata.h": metadata,
            }.items():
                header = path / name
                header.parent.mkdir(parents=True, exist_ok=True)
                header.write_text(text)
            source = path / "test.cc"
            source.write_text(harness)
            binary = path / "test"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    "-I",
                    str(path),
                    str(source),
                    "-o",
                    str(binary),
                ],
                check=True,
            )
            subprocess.run([str(binary), str(path / "application")], check=True)


if __name__ == "__main__":
    unittest.main()
