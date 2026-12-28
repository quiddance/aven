"""Run Windows chooser teardown and Find focus against disposable C++ owners."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import braces, method

WINDOWS = Path(__file__).resolve().parents[2] / "platforms/windows"


class RecentFindTests(unittest.TestCase):
    def test_find_owns_cancel_on_the_same_document_only(self):
        fixture = PEERS
        for filename, methods in [
            ("WinUI/PageFindBar.h", ["bool RestoreRecentFocus(", "void UpdateCount("]),
            ("WinUI/PrivateWindow.h", ["bool CanOpenPinnedRecentTabs(", "bool ClosePinnedRecentTabs("]),
            ("chromium/pinned_private_page.h", ["bool CanRestoreRecentFind("]),
            ("chromium/window.cc", ["static bool CanRestoreRecentFind(", "bool ClosePinnedRecentTabs("]),
        ]:
            source = (WINDOWS / filename).read_text()
            fixture = fixture.replace("METHODS", "\n".join(method(source, name) for name in methods), 1)
        bridge = (WINDOWS / "WinUI/window.cpp").read_text()
        close = bridge.index("PinnedRecentTabsFocusCallback can_restore", bridge.index("const PinnedRecentTabsApi "))
        start, end = braces(bridge, close)
        fixture = fixture.replace("DISPATCH", bridge[start:end])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)


PEERS = r"""
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

using HWND = int;
int foreground = 1;
HWND GetForegroundWindow() { return foreground; }
bool IsWindowVisible(HWND) { return true; }
bool IsWindowEnabled(HWND) { return true; }
bool IsIconic(HWND) { return false; }
bool GetCapture() { return false; }
struct PinnedRecentTabsKey {
  int owner, generation;
  bool operator==(const PinnedRecentTabsKey&) const = default;
};
using PinnedRecentTabsFocusCallback = bool (*)(void*, PinnedRecentTabsKey);
enum class FocusState { Programmatic };
enum class Visibility { Visible, Collapsed };
struct Bar {
  struct Popup { bool IsOpen() const { return true; } } popup_;
  struct Input {
    int focuses = 0;
    std::wstring query = L"draft";
    bool IsLoaded() const { return true; }
    bool Focus(FocusState) { ++focuses; return true; }
    auto Text() const { return query; }
  } input_;
  struct Label {
    std::wstring text;
    bool visible = false;
    void Text(std::wstring value) { text = value; }
    void Visibility(::Visibility v) { visible = v == ::Visibility::Visible; }
  } count_;
  struct Button { bool enabled = false; void IsEnabled(bool v) { enabled = v; } } previous_, next_;
  bool composing_ = false, blocked = true;
  bool composing() const { return composing_; }
  void BlockForRecentTabs(bool value) { blocked = value; }
  METHODS
};
struct UI {
  Bar find_bar_;
  int recent_generation_ = 3;
  PinnedRecentTabsKey pinned_recent_{1,3};
  bool close_queued_=false, close_request_queued_=false, prompt_=false, command_open_=false;
  bool find_open_=true, mounted_=true, ready_=true, application_quit_key_=false;
  void* recent_action_ = nullptr;
  struct Surface {
    bool editing = false;
    bool open() const { return false; }
    bool blocks_page() const { return false; }
    bool composing() const { return editing; }
    void Close() {}
  } *command_=nullptr, *library_=nullptr, *recent_=nullptr, *quick_view_=nullptr;
  bool OwnsRecentOwner(HWND owner, void* context) const { return owner==1 && context==this; }
  std::function<void()> on_layout;
  void Layout() { if (on_layout) on_layout(); }
  void BlockBrowsing(bool) {}
  METHODS
  struct hresult_error {};
  UI* private_window = this;
  UI* FindPinnedRegularOwner(HWND, void*) { return nullptr; }
  bool close(void* context, PinnedRecentTabsKey key, void* focus_context,
             PinnedRecentTabsFocusCallback can_restore) DISPATCH
};
struct Page {
  int frame=11;
  int GetPrimaryMainFrame() const { return frame; }
  bool IsBeingDestroyed() const { return false; }
  bool IsCrashed() const { return false; }
};
struct Widget { bool IsClosed() const { return false; } };
struct Document { int AsRenderFrameHostIfValid() const { return 11; } };
struct PrivatePage {
  bool recent_presented_=true, page_visible_=true, page_library_=false, command_open_=false;
  auto RecentTabsPage() const { return source; }
  auto RecentTabsWidget() const { return widget; }
  std::shared_ptr<Page> source = std::make_shared<Page>();
  std::shared_ptr<Widget> widget = std::make_shared<Widget>();
  Page* CurrentPage() const { return source.get(); }
  bool RecentTabsOwnerReady() const { return true; }
  struct Find { Page* target; Page* web_contents() const { return target; } };
  std::optional<Find> find_ = Find{source.get()};
  bool FindOpen() const { return !!find_; }
  int focuses = 0;
  void FocusAfterRecentTabs(std::shared_ptr<Page>, Document) { ++focuses; }
  void SetRecentTabsPresented(bool shown) { recent_presented_=shown; }
  METHODS
};
struct Window {
  struct Key {
    HWND window;
    int generation;
    bool operator==(const Key&) const = default;
  } private_key_{1,8};
  struct PinnedRecentTabsState {
    struct Weak { Window* value; Window* get() const { return value; } } window;
    PinnedRecentTabsKey key;
    Key private_key;
    std::shared_ptr<Page> source;
    std::shared_ptr<Widget> widget;
    void* context;
    HWND owner=1;
    int serial=2, input_at_close=0, focus=0;
    bool had_source=true;
    Document document{};
    std::vector<int> ax{}, input{};
  };
  UI ui, *pinned_recent_api_=&ui;
  PrivatePage child, *private_page_=&child;
  std::shared_ptr<Widget> renderer_=child.widget;
  std::optional<PinnedRecentTabsState> pinned_recent_=PinnedRecentTabsState{
    {this}, ui.pinned_recent_, private_key_, child.source, child.widget, &ui};
  std::vector<int> pinned_recent_closing_;
  int pinned_recent_serial_=2, pinned_recent_input_=0;
  bool private_session_=true, private_tab_context_=true, command_open_=false, pinned_library_=false;
  HWND host_=2;
  bool IsPinnedRegularOwner() { return true; }
  Page* active() { return child.CurrentPage(); }
  bool CanBeginRecentTabs(Page* page) { return active()==page; }
  bool RecentTabsForeground(HWND owner) { return foreground==owner; }
  void QueuePinnedPageFocus(Page&, int) { assert(false); }
  void FocusEmptyPage() { assert(false); }
  void EndRecentTabs() {}
  struct Factory { bool GetWeakPtr() const { return true; } } weak_factory_;
  METHODS
};

int main() {
  for (int event=0; event<=15; ++event) {
    Window w;
    UI::Surface surface;
    auto& ui=w.ui;
    auto& bar=ui.find_bar_;
    ui.on_layout=[&] {
      assert(!bar.blocked && ui.CanOpenPinnedRecentTabs(1, &ui));
      switch(event) {
        case 2: ++w.child.source->frame; break;
        case 3: ++w.private_key_.generation; break;
        case 4: ++ui.recent_generation_; break;
        case 5: ++w.pinned_recent_input_; break;
        case 6: w.child.widget=std::make_shared<Widget>(); break;
        case 7: foreground=2; break;
        case 8: bar.composing_=true; assert(!ui.CanOpenPinnedRecentTabs(1,&ui)); break;
        case 9: w.child.find_.reset(); ui.find_open_=false; break;
        case 10: w.child.source=std::make_shared<Page>(); break;
        case 11: ++w.pinned_recent_serial_; break;
        case 12: w.child.page_visible_=false; break;
        case 13: ui.quick_view_=&surface; break;
        case 14: ui.library_=&surface; surface.editing=true; break;
        case 15: ui.application_quit_key_=true; break;
      }
      if (event>=13) assert(!ui.CanOpenPinnedRecentTabs(1,&ui));
    };
    assert(w.ClosePinnedRecentTabs(event!=1));
    assert(w.ClosePinnedRecentTabs(true));
    assert(bar.input_.query==L"draft" && bar.input_.focuses==(event==0));
    assert(w.child.focuses==(event==9));
    foreground=1;
  }
  Window regular;
  auto saved=*regular.pinned_recent_;
  regular.pinned_recent_.reset();
  ++regular.pinned_recent_serial_;
  regular.host_=saved.owner;
  saved.private_key={};
  assert(Window::CanRestoreRecentFind(&saved,saved.key));
  regular.child.source=std::make_shared<Page>();
  assert(!Window::CanRestoreRecentFind(&saved,saved.key));
  Bar bar;
  bar.UpdateCount(4,2);
  assert(bar.count_.visible && bar.count_.text==L"2 of 4");
  bar.UpdateCount(0,0);
  assert(bar.count_.visible && bar.count_.text==L"0 of 0");
  bar.input_.query.clear();
  bar.UpdateCount(0,0);
  assert(!bar.count_.visible && !bar.previous_.enabled && !bar.next_.enabled);
}
"""
