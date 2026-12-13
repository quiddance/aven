"""Actual qualified activation queue with deterministic window/timer peers."""

import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


class PinnedExternalActivationTests(unittest.TestCase):
    def test_owned_regular_tab_dispatch(self):
        source = r"""
#include <cassert>
#include <deque>
#include <functional>
#include <memory>
#include <string>
#include <vector>
#define FROM_HERE 0
struct GURL {
  std::string value;
  bool is_valid() const { return !value.empty(); }
  bool SchemeIsHTTPOrHTTPS() const {
    return value.starts_with("https://") || value.starts_with("http://");
  }
};
namespace base {
template<class T> struct WeakPtr {
  T* p=nullptr;
  T* get() const { return p && p->alive ? p : nullptr; }
  T* operator->() const { return get(); }
  explicit operator bool() const { return get(); }
  void reset() { p=nullptr; }
};
template<class T> struct WeakFactory { T* p; WeakPtr<T> GetWeakPtr() { return {p}; } };
inline int Milliseconds(int value) { return value; }
template<class T> auto BindOnce(void(T::*method)(),WeakPtr<T> p) {
  return [method,p] { if(p)(p.get()->*method)(); };
}
struct OneShotTimer {
  std::function<void()> pending;
  int delay=-1;
  bool IsRunning() const { return bool(pending); }
  template<class F> void Start(int,int ms,F f) { pending=f;delay=ms; }
  void Fire() { auto f=std::move(pending);pending={};if(f)f(); }
};
}
struct Desktop {
  bool alive=true,registered=true,closing=false,ready=true,active=false;
  bool allow_activation=true,accept=true;
  int activations=0,warnings=0;
  std::vector<std::string> urls;
  bool WindowClosePending() const { return closing; }
  bool OwnsExternalActivation() const { return active; }
  bool CanReceiveExternalLinks() const { return ready && !closing; }
  void ActivateExternalLink() { ++activations;active=allow_activation; }
  bool RegularWindowHasForeground() const { return active; }
  bool Submit(const GURL& url,bool new_tab) { assert(new_tab);if(accept)urls.push_back(url.value);return accept; }
  void ShowRegularWindowWarning(const char16_t*,const char16_t*) { ++warnings; }
};
struct DesktopParts {
  bool alive=true,quitting=false;
  base::WeakFactory<DesktopParts> weak_{this};
  std::vector<base::WeakPtr<Desktop>> windows;
  auto Windows() const { return windows; }
  bool RetainRegisteredWindow(Desktop* owner) { return owner && owner->registered; }
  bool ApplicationQuitPending() const { return quitting; }
#include "platforms/windows/chromium/pinned_external_activation_parts.h"
};
int main() {
  Desktop a,b;
  DesktopParts p;p.windows={{&a},{&b}};
  p.QueueExternal({"file:///private"});p.QueueExternal({"javascript:alert(1)"});
  assert(p.external_links_.empty());
  p.QueueExternal({"https://example.test/one"});
  p.QueueExternal({"http://example.test/two"});
  assert(!p.external_retry_.IsRunning() && a.urls.empty());
  p.external_ready_=true;b.active=true;p.WakeExternal();
  assert(p.external_retry_.delay==0);p.external_retry_.Fire();
  assert(p.external_retry_.IsRunning() && p.external_retry_.delay==0);
  assert(a.urls.empty() && b.urls.size()==1 && b.activations==1);
  p.external_retry_.Fire();assert(b.urls.size()==2 && p.external_links_.empty());
  assert(!p.external_retry_.IsRunning());
  b.ready=false;p.QueueExternal({"https://example.test/blocked"});p.external_retry_.Fire();
  assert(p.external_assigned_ && b.urls.size()==2 && p.external_retry_.delay==100);
  a.active=true;b.active=false;b.ready=true;b.allow_activation=false;
  p.external_retry_.Fire();p.external_retry_.Fire();
  assert(a.urls.empty() && b.activations==3 && b.urls.size()==2);
  b.active=true;p.external_retry_.Fire();assert(b.urls.size()==3);
  a.active=false;b.accept=false;p.QueueExternal({"https://example.test/refused"});
  b.allow_activation=true;p.external_retry_.Fire();assert(b.warnings==1 && b.urls.size()==3);
  p.quitting=true;p.QueueExternal({"https://example.test/quit"});p.external_retry_.Fire();
  assert(!p.external_assigned_ && b.warnings==1);
  p.quitting=false;b.ready=false;p.external_retry_.Fire();
  b.alive=false;p.external_retry_.Fire();
  assert(p.external_links_.empty() && a.urls.empty());
  p.QueueExternal({"https://example.test/next"});p.external_retry_.Fire();
  assert(a.urls.size()==1);
}
"""
        compiler = shutil.which("clang++")
        self.assertIsNotNone(compiler)
        with tempfile.TemporaryDirectory(prefix="aven-external-activation-") as temporary:
            fixture = Path(temporary) / "fixture.cc"
            fixture.write_text(source)
            executable = Path(temporary) / "fixture"
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-fsanitize=address,undefined",
                    f"-I{ROOT}",
                    str(fixture),
                    "-o",
                    str(executable),
                ],
                check=True,
            )
            subprocess.run([str(executable)], check=True)
