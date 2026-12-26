"""Run the sidebar's native lifecycle and optional bridge against controlled host peers."""

import importlib.util
import unittest
from pathlib import Path

WINUI = Path(__file__).resolve().parents[1] / "WinUI"
SPEC = importlib.util.spec_from_file_location("links_checks", Path(__file__).with_name("links_settings_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class SidebarScrollTests(unittest.TestCase):
    def test_restore_after_layout_and_cancel_before_save(self):
        sidebar = (WINUI / "SidebarSpaces.h").read_text()
        methods = sidebar[sidebar.index("  void SelectScrollSpace(") : sidebar.index("  struct RevealTarget {")]
        methods += PEER.method(sidebar, "  void SetScrollPresented(")
        methods += PEER.method(sidebar, "  double SnapshotScrollOffset(")
        methods += PEER.method(sidebar, "  void QueueScrollRefresh(")
        fields = sidebar[
            sidebar.index("  SidebarScroll scroll_positions_") : sidebar.index("  bool scroll_refresh_queued_")
        ]
        view = (WINUI / "AvenView.h").read_text()
        self.assertIn("spaces_.SetScrollPresented(shown)", PEER.method(view, "  void PresentSidebar("))
        self.assertIn("SelectScrollSpace(remember ?", sidebar)
        source = r"""
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <functional>
#include <utility>
#include <map>
#include <optional>
#include <string>
#include "platforms/windows/WinUI/SidebarScroll.h"
using aven::winui::SidebarScroll;
struct hresult_error { std::wstring message() const { return L"refused"; } };
void OutputDebugStringW(const wchar_t*) {}
namespace Microsoft::UI::Dispatching {
struct DispatcherQueueTimer {
  using Timer=DispatcherQueueTimer;
  struct State {
    bool running=false;
    std::function<void(const Timer&,int)> callback;
  };
  std::shared_ptr<State> state;
  DispatcherQueueTimer():state(std::make_shared<State>()) {}
  DispatcherQueueTimer(std::nullptr_t) {}
  explicit operator bool() const { return !!state; }
  bool operator==(const Timer&) const=default;
  void IsRepeating(bool repeat) { assert(!repeat); }
  void Interval(std::chrono::milliseconds delay) { assert(delay.count()>0 && delay.count()<=500); }
  void Tick(auto callback) { state->callback=callback; }
  void Start() { state->running=true; }
  void Stop() const { state->running=false; }
  // Also deliver an already queued tick after Stop.
  void Fire() const { state->callback(*this,0); }
};
}
struct Viewer {
  double height=250, maximum=2950, offset=0, content=3200, opacity=1;
  bool loaded=true, accept=true, delayed=false, hit=true;
  int requests=0;
  double ViewportHeight() const { return height; }
  double ScrollableHeight() const { return maximum; }
  double VerticalOffset() const { return offset; }
  double ActualHeight() const { return content; }
  bool IsLoaded() const { return loaded; }
  void InvalidateMeasure() {}
  void Opacity(double value) { opacity=value; }
  void IsHitTestVisible(bool value) { hit=value; }
  bool ChangeView(std::nullptr_t, double target, std::nullptr_t, bool immediate) {
    assert(immediate && target>=0 && target<=maximum);
    ++requests;
    if (accept && !delayed) offset=target;
    return accept;
  }
};
struct Sidebar {
  using SidebarSpaces = Sidebar;
  struct Queue {
    Queue& DispatcherQueue() { return *this; }
    Microsoft::UI::Dispatching::DispatcherQueueTimer CreateTimer() { return {}; }
    bool TryEnqueue(auto callback) { callback(); return true; }
    void Reposition() {}
  } viewport_, *folder_preview_=nullptr;
  bool scroll_refresh_queued_=false;
  void RefreshScrollControls() {}
  std::string SelectedSpaceID() const { return scroll_space_; }
  std::shared_ptr<int> lifetime_=std::make_shared<int>();
  Viewer scroll_, list_viewport_;
  Viewer& list_content_=scroll_;
  FIELDS
  METHODS
  void Layout() { if (scroll_pending_) RestoreScrollAfterLayout(); }
  void Show(const std::string& id) {
    SelectScrollSpace(id, false);
    SetScrollPresented(true);
    Layout();
  }
};
int main() {
  {
    Sidebar left, right;
    auto& list=left.scroll_;
    left.Show("a");
    list.offset=523.25;
    left.Show("a");
    assert(list.offset==523.25 && list.requests==0);
    left.SetScrollPresented(false);
    list.offset=0;
    left.Show("b");
    assert(list.offset==0);
    list.offset=197;
    left.Show("a");
    assert(list.offset==523.25 && list.requests==1 && left.list_viewport_.hit);
    right.Show("a");
    assert(right.scroll_.offset==0);
    right.scroll_.offset=399;
    right.Show("b");
    assert(right.scroll_.offset==0);
    Sidebar manager;
    manager.scroll_space_="b";
    manager.scroll_.offset=77;
    assert(manager.SnapshotScrollOffset(left, 900)==197);
    assert(manager.SnapshotScrollOffset(left, 120)==120);
    assert(manager.SnapshotScrollOffset(right, 900)==0);
    assert(left.SnapshotScrollOffset(left, 0)==523.25);
    left.SetScrollPresented(false);
    list.offset=0;
    list.loaded=false;
    left.Show("a");
    assert(list.requests==1);
    list.loaded=true;
    list.height=0;
    left.Layout();
    left.SetScrollPresented(false); // Cancel before measurement.
    list.height=300;
    left.Show("a");
    assert(list.requests==1); // Stale extent after changing display scale.
    assert(left.list_viewport_.opacity==0 && !left.list_viewport_.hit);
    list.maximum=2900;
    left.Layout();
    assert(list.offset==523.25);
    left.Show("b");
    assert(list.offset==197);
    left.SetScrollPresented(false);
    list.offset=0;
    list.delayed=true;
    left.Show("a");
    assert(left.list_viewport_.opacity==0 && !left.list_viewport_.hit);
    left.SetScrollPresented(false); // Cancel before first ViewChanged.
    assert(left.list_viewport_.opacity==1 && left.list_viewport_.hit);
    left.Show("a");
    left.ScrollViewChanged(false); // An intermediate event isn't a receipt.
    assert(left.list_viewport_.opacity==0 && !left.list_viewport_.hit);
    list.offset=523.25;
    left.ScrollViewChanged(true);
    left.Layout();
    assert(left.list_viewport_.opacity==1 && left.list_viewport_.hit);
    list.delayed=false;
    left.SetScrollPresented(false);
    list.content=420;
    list.maximum=120;
    left.Show("a");
    assert(list.offset==120);
    list.offset=0;
    left.Show("b");
    assert(list.offset==120);
    list.content=3200;
    list.maximum=2900;
    left.Show("a");
    assert(list.offset==0);
    right.Show("a");
    assert(right.scroll_.offset==399);
    right.SelectScrollSpace("a",true); // New owner with the same Space.
    right.Layout();
    assert(right.scroll_.offset==0);
    list.offset=740;
    list.accept=false;
    left.Show("b");
    assert(left.list_viewport_.opacity==1 && left.list_viewport_.hit);
    list.accept=true;
    left.Show("a");
    left.Show("b");
    assert(list.offset==120);
  }
  {
    Sidebar interrupted;
    auto& list=interrupted.scroll_;
    interrupted.Show("a");
    list.offset=523;
    interrupted.SetScrollPresented(false);
    list.offset=0;
    list.delayed=true;
    interrupted.Show("a");
    assert(list.requests==1 && interrupted.list_viewport_.opacity==0 && !interrupted.list_viewport_.hit);
    interrupted.Show("b");  // B starts at zero while A's request is still pending.
    assert(!interrupted.scroll_restored_ && interrupted.list_viewport_.opacity==0 && !interrupted.list_viewport_.hit);
    interrupted.QueueScrollRefresh(); // A queue flush doesn't complete the request.
    assert(interrupted.list_viewport_.opacity==0 && !interrupted.list_viewport_.hit);
    list.offset=523;
    interrupted.ScrollViewChanged(true); // Late A completion.
    assert(!interrupted.scroll_restored_ && interrupted.list_viewport_.opacity==0 && !interrupted.list_viewport_.hit);
    interrupted.Layout();
    assert(list.requests==2 && interrupted.scroll_destination_==0);
    list.offset=0;
    interrupted.ScrollViewChanged(true);
    assert(interrupted.scroll_restored_ && interrupted.list_viewport_.opacity==1 && interrupted.list_viewport_.hit);
    list.delayed=false;
    interrupted.Show("a");
    assert(list.offset==523);
    interrupted.Show("b");
    assert(list.offset==0);
  }
  {
    Sidebar lost;
    auto& list=lost.scroll_;
    lost.Show("a");
    list.offset=523;
    lost.SetScrollPresented(false);
    list.offset=0;
    list.delayed=true;
    lost.Show("a");
    const auto old_deadline=lost.scroll_deadline_;
    list.maximum=0;
    list.content=200;
    lost.Show("b");
    lost.SetScrollPresented(false); // The provider drops the pending request without ViewChanged.
    lost.Show("b");
    assert(lost.list_viewport_.opacity==1 && lost.list_viewport_.hit && !lost.scroll_destination_);
    assert(!old_deadline.state->running && !lost.scroll_deadline_);
    list.maximum=2950;
    list.content=3200;
    list.offset=523; // Even before ViewChanged the cancelled offset cannot become B's.
    lost.SaveScroll();
    lost.ScrollViewChanged(true);
    lost.Layout();
    assert(lost.scroll_destination_==0);
    old_deadline.Fire(); // An already queued timeout cannot cancel B's restore.
    assert(lost.scroll_destination_==0 && lost.list_viewport_.opacity==0 && !lost.list_viewport_.hit);
    list.offset=0;
    lost.ScrollViewChanged(true);
    assert(lost.list_viewport_.opacity==1 && lost.list_viewport_.hit && !lost.scroll_deadline_);
    list.delayed=false;
    lost.Show("a");
    assert(list.offset==523);
    lost.Show("b");
    assert(list.offset==0);
  }
  for (bool unload : {false,true}) {
    Sidebar pending;
    auto& list=pending.scroll_;
    pending.Show("a");
    list.offset=523;
    pending.SetScrollPresented(false);
    list.offset=0;
    list.delayed=true;
    pending.Show("a");
    const auto deadline=pending.scroll_deadline_;
    assert(deadline.state->running);
    list.maximum=0;
    list.content=180;
    pending.Show("b");
    if (unload) {
      list.loaded=false;
      pending.SaveScroll();
      pending.PrepareScrollRestore(true);
      assert(!pending.scroll_destination_ && !pending.scroll_deadline_);
      assert(pending.list_viewport_.hit);
      list.loaded=true;
    } else {
      pending.QueueScrollRefresh();
      assert(pending.list_viewport_.opacity==0 && !pending.list_viewport_.hit);
      deadline.Fire(); // A never finishes.
    }
    pending.Layout();
    assert(!deadline.state->running && !pending.scroll_deadline_);
    assert(pending.list_viewport_.opacity==1 && pending.list_viewport_.hit && pending.scroll_restored_);
    assert(list.requests==1 && list.offset==0);
    list.maximum=2950;
    list.content=3200;
    pending.Show("a");
    const auto dropped=pending.scroll_deadline_;
    dropped.Fire(); // The current list also loses its own receipt.
    pending.Layout();
    pending.QueueScrollRefresh();
    assert(!pending.scroll_destination_ && !pending.scroll_pending_ && !pending.scroll_deadline_);
    assert(pending.list_viewport_.opacity==1 && pending.list_viewport_.hit && !pending.scroll_restored_ && list.requests==2);
    list.delayed=false;
    pending.Show("b");
    assert(list.offset==0);
    list.offset=523;
    pending.ScrollViewChanged(true);
    pending.Layout();
    assert(list.offset==0 && list.requests==3);
    pending.Show("a");
    assert(list.offset==523);
  }
  {
    Sidebar stale;
    stale.Show("a");
    stale.scroll_.offset=430;
    stale.SetScrollPresented(false);
    stale.scroll_.offset=0;
    stale.scroll_.height=0;
    stale.Show("a");
    const auto missing_layout=stale.scroll_deadline_;
    missing_layout.Fire();
    stale.Layout();
    assert(!stale.scroll_pending_ && !stale.scroll_restored_ && !stale.scroll_deadline_);
    assert(stale.list_viewport_.opacity==1 && stale.list_viewport_.hit && stale.scroll_.requests==0);
    stale.scroll_.height=250;
    stale.SetScrollPresented(false);
    stale.Show("a");
    assert(stale.scroll_.offset==430);
  }
  assert(owners==0);
  Sidebar reopened;
  reopened.Show("a");
  assert(reopened.scroll_.offset==0);
  Sidebar legacy;
  loaded=false;
  legacy.scroll_.offset=221;
  legacy.Show("a");
  assert(legacy.scroll_.offset==221 && !legacy.scroll_pending_);
}
"""
        # Only the ABI and native event sequence are exercised here. The real
        # offset store is covered separately by DesktopSidebarScrollTests.
        shim = r"""
using Store=std::map<std::string,double>;
int owners=0;
bool loaded=true;
bool GetModuleHandleW(const wchar_t*) { return loaded; }
using Entry=void(*)();
Entry GetProcAddress(bool, std::string symbol) {
  if (symbol=="aven_core_sidebar_scroll_create")
    return reinterpret_cast<Entry>(+[]() -> void* { ++owners; return new Store; });
  if (symbol=="aven_core_sidebar_scroll_destroy")
    return reinterpret_cast<Entry>(+[](void* p){ --owners; delete static_cast<Store*>(p); });
  if (symbol=="aven_core_sidebar_scroll_save")
    return reinterpret_cast<Entry>(+[](void* p,const char* k,double v){ static_cast<Store*>(p)->operator[](k)=v; });
  if (symbol=="aven_core_sidebar_scroll_restore")
    return reinterpret_cast<Entry>(+[](void* p,const char* k,double m){
      return std::min(m,static_cast<Store*>(p)->operator[](k));
    });
  return nullptr;
}
"""
        PEER.LinksSettingsTests.compile_run(
            self, source.replace("METHODS", methods).replace("FIELDS", fields), {"windows.h": shim}
        )


if __name__ == "__main__":
    unittest.main()
