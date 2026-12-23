"""Compile both Windows page delegates with a deferred native picker."""

import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WINDOWS = ROOT / "platforms/windows/chromium"


def delegate(filename):
    source = (WINDOWS / filename).read_text()
    if filename == "pinned_private_page.h":
        method = re.search(
            r"^inline void PinnedPrivatePage::RunFileChooser\(.*?^\}", source, flags=re.MULTILINE | re.DOTALL
        )
        return method.group().replace("PinnedPrivatePage::", "")
    method = re.search(r"^  void RunFileChooser\(.*?^  \}", source, flags=re.MULTILINE | re.DOTALL)
    return method.group().replace(" override", "")


def header(path):
    return re.sub(r"^#include .*?$", "", path.read_text(), flags=re.MULTILINE)


def native_owner_guard():
    # Exercise the Win32 guard added on top of the private Save As patch.
    patch = (WINDOWS / "pinned_file_input.patch").read_text()
    current = "\n".join(line[1:] for line in patch.splitlines() if line.startswith(("+", " ")))
    start = current.index("    DWORD owner_process = 0;")
    end = current.index("      base::SingleThreadTaskRunner::", start)
    return current[start:end]


class WebFileInputTests(unittest.TestCase):
    def test_original_frame_window_and_listener(self):
        program = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <utility>

struct Window {
  Window* parent = nullptr;
  bool enabled = true, visible = true, minimized = false;
};
using HWND = Window*;
HWND foreground;
int GA_ROOT;
HWND GetParent(HWND w) { return w->parent; }
HWND GetAncestor(HWND w, int) { return w->parent; }
using DWORD = unsigned;
int GetCurrentProcessId() { return 2; }
int GetWindowThreadProcessId(HWND, DWORD* process) {
  if (process) *process = GetCurrentProcessId();
  return 1;
}
int GetCurrentThreadId() { return 1; }
bool IsWindowVisible(HWND w) { return w->visible; }
bool IsWindowEnabled(HWND w) { return w->enabled; }
bool IsIconic(HWND w) { return w->minimized; }
HWND GetForegroundWindow() { return foreground; }
bool running = false;
bool IsRunningDialogForOwner(HWND) { return running; }
enum Type { SELECT_OPEN_FILE, SELECT_OPEN_MULTI_FILE, SELECT_SAVEAS_FILE, SELECT_UPLOAD_FOLDER };
bool CanBegin(HWND native_owner_, HWND owner, bool open_files_, Type type) {
  NATIVE_GUARD
    return false;
  }
  return true;
}
template<class T> using scoped_refptr = std::shared_ptr<T>;
namespace base {
template<class T> struct WeakPtr {
  T* ptr;
  T* get() const { return ptr; }
  T* operator->() const { return ptr; }
  operator bool() const { return ptr; }
};
template<class T> struct Factory {
  T* ptr;
  WeakPtr<T> GetWeakPtr() { return {ptr}; }
};
template<class T> struct RepeatingCallback : std::function<T> {
  using std::function<T>::function;
  auto Run(auto arg) const { return (*this)(arg); }
};
template<class R, class... A, class... B>
auto BindRepeating(R(*fn)(A...), B... values) {
  return RepeatingCallback<R(bool)>(std::bind_front(fn, std::move(values)...));
}
template<class F, class... B> auto BindRepeating(F fn, B... values) {
  return std::bind_front(fn, std::move(values)...);
}
}
namespace views {
struct Widget {
  HWND hwnd;
  bool closed = false;
  bool IsClosed() { return closed; }
  bool IsVisible() { return hwnd->visible; }
  base::WeakPtr<Widget> GetWeakPtr() { return {this}; }
};
HWND HWNDForWidget(Widget* w) { return w->hwnd; }
}
namespace javascript_dialogs {
struct AppModalDialogQueue {
  static inline bool busy;
  static AppModalDialogQueue* GetInstance() { static AppModalDialogQueue q; return &q; }
  bool HasActiveDialog() { return busy; }
};
}
namespace blink::mojom {
struct FileChooserParams {
  enum class Mode { kOpen, kOpenMultiple, kUploadFolder, kOpenDirectory, kSave };
  Mode mode = Mode::kOpen;
  const char* accept = "image/*";
};
}
struct Profile {
  bool live = true;
  bool IsOffTheRecord() { return true; }
  bool ShutdownStarted() { return !live; }
};
namespace content {
enum class Visibility { VISIBLE, HIDDEN, OCCLUDED };
struct WebContents;
struct RenderFrameHost;
struct WeakDocumentPtr {
  RenderFrameHost* frame;
  int document;
  RenderFrameHost* AsRenderFrameHostIfValid();
};
struct RenderFrameHost {
  WebContents* page;
  int document = 1;
  bool active = true, live = true;
  bool IsActive() { return active; }
  bool IsRenderFrameLive() { return live; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this, document}; }
};
RenderFrameHost* WeakDocumentPtr::AsRenderFrameHostIfValid() {
  return frame->document == document ? frame : nullptr;
}
struct WebContents {
  HWND viewport;
  void* delegate;
  Profile* profile;
  Visibility visibility = Visibility::VISIBLE;
  bool destroyed = false, crashed = false;
  static WebContents* FromRenderFrameHost(RenderFrameHost* f) { return f->page; }
  base::WeakPtr<WebContents> GetWeakPtr() { return {this}; }
  bool IsBeingDestroyed() { return destroyed; }
  bool IsCrashed() { return crashed; }
  Visibility GetVisibility() { return visibility; }
  WebContents* GetNativeView() { return this; }
  bool IsVisible() { return true; }
  WebContents* GetHost() { return this; }
  HWND GetAcceleratedWidget() { return viewport; }
  void* GetDelegate() { return delegate; }
  Profile* GetBrowserContext() { return profile; }
};
struct FileSelectListener {
  int cancelled = 0, selected = 0;
  void FileSelectionCanceled() { ++cancelled; }
};
}
using Params = blink::mojom::FileChooserParams;
using Page = content::WebContents;
using Frame = content::RenderFrameHost;
struct FileSelectHelper {
  static inline Frame* frame;
  static inline const Params* params;
  static inline scoped_refptr<content::FileSelectListener> pending;
  static inline base::RepeatingCallback<HWND(bool)> check;
  static void RunFileChooser(Frame* f, scoped_refptr<content::FileSelectListener> sink,
                             const Params& p, base::RepeatingCallback<HWND(bool)> valid) {
    assert(!pending);
    pending = std::move(sink);
    frame = f;
    params = &p;
    check = std::move(valid);
  }
  static void Finish(bool select) {
    auto sink = std::move(pending);
    if (select && check.Run(true)) ++sink->selected;
    else sink->FileSelectionCanceled();
    check = nullptr;
  }
};
SHARED
ADAPTER
namespace aven {
PinnedFileInput::PinnedFileInput() = default;
PinnedFileInput::~PinnedFileInput() = default;
struct Desktop { static bool ApplicationQuitPending() { return false; } };
struct Fade { bool ready() { return true; } };
struct WindowsWindow : Desktop {
  HWND host_;
  std::shared_ptr<views::Widget> renderer_;
  Page* page;
  PinnedFileInput file_input_;
  base::Factory<WindowsWindow> weak_factory_{this};
  bool command_open_ = false, pinned_library_ = false, locked = false;
  struct { bool open = false; } native_spaces_;
  Fade library_page_fade_;
  Page* active() { return page; }
  bool RegularPageMounted(Page* p) { return p->delegate == this; }
  bool IsWorkspacePageAccessible(Page*) { return !locked; }
  bool (*can_use_page_history_)(HWND) = [](HWND) { return true; };
  REGULAR
};
struct PrivateWindowKey {
  HWND window;
  int generation;
  bool operator==(const PrivateWindowKey&) const = default;
};
struct PinnedPrivatePage {
  PrivateWindowKey key_;
  std::shared_ptr<views::Widget> widget_;
  Page* page;
  Profile* profile_;
  PinnedFileInput file_input_;
  base::Factory<PinnedPrivatePage> weak_{this};
  bool close_requested_ = false, close_pending_ = false, dialog_ = false, command_open_ = false,
       recent_presented_ = false, page_library_ = false, page_visible_ = true,
       tabs_presentation_failed_ = false, tabs_close_dispatched_ = false;
  Fade library_page_fade_;
  struct Tabs { bool busy() { return false; } bool closing() { return false; } } tabs, *tabs_ = &tabs;
  bool IsOwnedWindow() { return true; }
  Page* CurrentPage() { return page; }
  auto web_contents() { return page; }
  bool IsDrawn() { return true; }
  PinnedPrivatePage* web_ = this;
  PRIVATE
};
}
int main() {
  using Picker = FileSelectHelper;
  using Mode = Params::Mode;
  Window root, child{&root}, foreign;
  foreground = &root;
  assert(CanBegin(&root, &child, true, SELECT_OPEN_FILE));
  assert(CanBegin(&root, &child, true, SELECT_OPEN_MULTI_FILE));
  assert(!CanBegin(&root, &child, true, SELECT_UPLOAD_FOLDER));
  assert(!CanBegin(&root, &child, true, SELECT_SAVEAS_FILE));
  assert(!CanBegin(&root, &child, false, SELECT_OPEN_FILE));
  assert(CanBegin(&root, &child, false, SELECT_SAVEAS_FILE));
  assert(!CanBegin(&root, &foreign, true, SELECT_OPEN_FILE));
  running = true;
  assert(!CanBegin(&root, &child, true, SELECT_OPEN_FILE));
  running = false;
  auto widget = std::make_shared<views::Widget>(&child);
  Profile profile;
  Page page{&child, nullptr, &profile}, other{&child, nullptr, &profile};
  Frame main{&page}, iframe{&page}, unrelated{&other};
  Params params;
  aven::WindowsWindow regular{{}, &root, widget, &page};
  aven::PinnedPrivatePage priv{{&root, 1}, widget, &page, &profile};
  auto exercise = [&](auto& host, bool& blocked) {
    page.delegate = &host;
    auto request = [&](Frame* f, bool admitted) {
      auto sink = std::make_shared<content::FileSelectListener>();
      host.RunFileChooser(f, sink, params);
      assert(sink->cancelled == !admitted && sink->selected == 0);
      if (admitted) {
        assert(Picker::pending == sink && Picker::frame == f && Picker::params == &params);
        assert(Picker::check.Run(false) == &root);
      }
      return sink;
    };
    auto single = request(&main, true);
    request(&iframe, false);
    Picker::Finish(false);
    assert(single->cancelled == 1 && single->selected == 0);
    auto retry = request(&main, true);
    Picker::Finish(true);
    assert(retry->selected == 1 && retry->cancelled == 0);
    params.mode = Mode::kOpenMultiple;
    auto multi = request(&iframe, true);
    root.enabled = false;
    foreground = &foreign;
    page.visibility = content::Visibility::OCCLUDED;
    Picker::Finish(true);
    assert(multi->selected == 1 && !multi->cancelled && retry->selected == 1);
    root.enabled = true;
    foreground = &root;
    page.visibility = content::Visibility::VISIBLE;
    for (auto mode : {Mode::kSave, Mode::kUploadFolder, Mode::kOpenDirectory}) {
      params.mode = mode;
      request(&main, false);
    }
    params.mode = Mode::kOpen;
    request(nullptr, false);
    request(&unrelated, false);
    auto stale = request(&iframe, true);
    ++iframe.document;
    assert(!Picker::check.Run(false));
    Picker::Finish(true);
    assert(stale->cancelled == 1 && !stale->selected);
    auto switched = request(&main, true);
    host.page = &other;
    Picker::Finish(true);
    assert(switched->cancelled == 1 && !switched->selected);
    host.page = &page;
    auto hidden = request(&main, true);
    page.visibility = content::Visibility::HIDDEN;
    Picker::Finish(true);
    request(&main, false);
    assert(hidden->cancelled == 1);
    page.visibility = content::Visibility::VISIBLE;
    for (bool* flag : {&iframe.active, &iframe.live, &page.destroyed, &page.crashed,
                       &widget->closed, &root.visible, &root.minimized, &child.visible,
                       &javascript_dialogs::AppModalDialogQueue::busy, &host.command_open_, &blocked}) {
      auto sink = request(&iframe, true);
      *flag = !*flag;
      assert(!Picker::check.Run(false));
      Picker::Finish(true);
      assert(sink->cancelled == 1 && !sink->selected);
      request(&iframe, false);
      *flag = !*flag;
    }
    auto moved = request(&main, true);
    child.parent = &foreign;
    Picker::Finish(true);
    assert(moved->cancelled == 1);
    child.parent = &root;
    foreground = &foreign;
    request(&main, false);
    foreground = &root;
  };
  exercise(regular, regular.locked);
  exercise(priv, priv.dialog_);
}
"""
        program = (
            program.replace("SHARED", header(ROOT / "platforms/desktop/chromium/web_file_input.h"))
            .replace("NATIVE_GUARD", native_owner_guard())
            .replace("ADAPTER", header(WINDOWS / "pinned_file_input.h"))
            .replace("REGULAR", delegate("window.cc"))
            .replace("PRIVATE", delegate("pinned_private_page.h"))
        )
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "file-input"
            subprocess.run(
                ["c++", "-std=c++20", "-x", "c++", "-", "-o", executable],
                input=program,
                text=True,
                check=True,
                timeout=60,
            )
            subprocess.run([executable], check=True, timeout=15)
