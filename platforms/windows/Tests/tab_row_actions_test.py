"""Exercise tab action gates against controlled row, document and ownership changes."""

import unittest
from pathlib import Path

from platforms.windows.Tests import application_quit_test, links_settings_test

ROOT = Path(__file__).resolve().parents[3]
body = application_quit_test.body


class TabRowActionTests(unittest.TestCase):
    def test_dialog_retirement_requests_layout_only_for_the_same_idle_owner(self):
        source = (ROOT / "platforms/windows/WinUI/SpacesManager.h").read_text()
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
namespace Microsoft::UI::Dispatching { enum class DispatcherQueuePriority {Low}; }
struct Root {
  std::function<void()> task;
  Root& DispatcherQueue() { return *this; }
  void TryEnqueue(Microsoft::UI::Dispatching::DispatcherQueuePriority, std::function<void()> f) {
    task = f;
  }
};
struct Manager {
  Root root_;
  std::function<void()> editor_layout_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0), menu_binding_ = std::make_shared<int>(0);
  bool dialog_ = false, attached = true;
  bool bound() const { return attached; }
  uint64_t form_generation_ = 1;
"""
            + body(source, "void QueueFormLayout(")
            + r"""
};
int main() {
  int calls = 0;
  std::function<void()> pending;
  {
    Manager m;
    m.editor_layout_ = [&]{ ++calls; };
    m.QueueFormLayout(1);
    assert(!calls);
    m.root_.task();
    assert(calls == 1);
    m.QueueFormLayout(1);
    m.dialog_ = true;
    m.root_.task();
    m.dialog_ = false;
    ++m.form_generation_;
    m.root_.task();
    m.QueueFormLayout(2);
    m.menu_binding_ = std::make_shared<int>(1);
    m.root_.task();
    m.QueueFormLayout(2);
    m.attached = false;
    m.root_.task();
    m.attached = true;
    pending = m.root_.task;
  }
  pending();
  assert(calls == 1);
}
""",
        )

    def test_command_dismissal_refreshes_live_essential_without_close_action(self):
        source = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <optional>
struct Target {
  bool pin_away = false;
  unsigned return_ticket = 0;
  bool pin_page = false;
  std::optional<int> pin_action;
"""
            + body(source, "bool NeedsCommandRefresh()")
            + r"""
};
int main() {
  Target tile;
  assert(!tile.NeedsCommandRefresh());
  tile.pin_page = true;
  assert(tile.NeedsCommandRefresh());
  tile.pin_action = 0;
  assert(!tile.NeedsCommandRefresh());
  tile.pin_away = true;
  assert(tile.NeedsCommandRefresh());
  tile.return_ticket = 1;
  assert(!tile.NeedsCommandRefresh());
  tile.pin_action.reset();
  assert(tile.NeedsCommandRefresh());
}
""",
        )

    def test_row_form_retires_when_source_is_withdrawn(self):
        source = (ROOT / "platforms/windows/WinUI/SpacesManager.h").read_text()
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
enum class SpacesManagerAction { kEditPinnedURL, kChangeTabIcon, kRenameFolder };
enum class SidebarRowKind { pin, folder };
enum class SpacesManagerProtectionMethod { kNone };
unsigned SpacesManagerCapability(SpacesManagerAction action) { return 1u << static_cast<unsigned>(action); }
struct Row {
  struct {
    const char* id;
    const char* profile_id;
    SidebarRowKind kind = SidebarRowKind::pin;
    const wchar_t* title = L"title";
    const wchar_t* icon = L"icon";
  } display;
  uint64_t ticket;
  unsigned capabilities;
  const wchar_t* pinned_url = L"saved";
  const wchar_t* url = L"live";
};
struct SpacesManagerColumn {
  const char* id;
  bool selected, locked;
  Row* rows;
  size_t row_count;
};
"""
            + body(source, "struct RowFormTarget {")
            + ";\n"
            + body(source, "static bool RowFormCurrent(")
            + r"""
std::optional<RowFormTarget> row_form_;
uint64_t expected;
bool Send(std::string space, SpacesManagerAction action, std::string id,
          std::string, std::wstring_view text, std::wstring_view,
          SpacesManagerProtectionMethod, uint64_t ticket) {
  return space == "other" && id == "pin" && action == row_form_->action &&
         text == L"new" && ticket == expected;
}
"""
            + body(source, "bool SubmitRowForm(")
            + r"""
int main() {
  Row pin{{"pin","work"},1,3};
  SpacesManagerColumn columns[] = {{"first",true,false,nullptr,0},{"other",false,false,&pin,1}};
  assert(!SubmitRowForm(L"new"));
  row_form_ = RowFormTarget{"other","pin","work",SpacesManagerAction::kEditPinnedURL,
                            false,SidebarRowKind::pin,L"saved",1};
  auto& edit = *row_form_;
  assert(RowFormCurrent(edit, columns));
  expected = ++pin.ticket;
  assert(!SubmitRowForm(L"new"));
  columns[0].locked=true;
  assert(RowFormCurrent(edit, columns));
  assert(SubmitRowForm(L"new"));
  pin.pinned_url = L"changed";
  assert(!RowFormCurrent(edit, columns));
  pin.pinned_url = L"saved";
  columns[1].locked=true;
  assert(!RowFormCurrent(edit, columns));
  columns[1].locked=false;
  pin.capabilities=2;
  assert(!RowFormCurrent(edit, columns));
  edit.action=SpacesManagerAction::kChangeTabIcon;
  edit.original=L"icon";
  expected = ++pin.ticket;
  assert(RowFormCurrent(edit, columns));
  assert(SubmitRowForm(L"new"));
  pin.display.icon=L"different";
  assert(!RowFormCurrent(edit, columns));
  pin.display.icon=L"icon";
  edit.sidebar=true;
  assert(!RowFormCurrent(edit, columns));
  columns[1].selected=true;
  assert(RowFormCurrent(edit, columns));
  pin.display.profile_id="other";
  assert(!RowFormCurrent(edit, columns));
  pin.display.profile_id="work";
  pin.display.kind=SidebarRowKind::folder;
  assert(!RowFormCurrent(edit, columns));
  edit.kind=SidebarRowKind::folder;
  edit.action=SpacesManagerAction::kRenameFolder;
  pin.capabilities=4;
  edit.original=L"title";
  expected=++pin.ticket;
  assert(RowFormCurrent(edit, columns));
  assert(SubmitRowForm(L"new"));
  pin.display.title=L"updated";
  assert(!RowFormCurrent(edit, columns));
  pin.display.title=L"title";
  columns[1].row_count=0;
  assert(!RowFormCurrent(edit, columns));
  assert(!RowFormCurrent(edit, {}));
}
""",
        )

    def test_pending_addresses_and_remote_or_unsupported_resets_are_refused(self):
        source = (ROOT / "platforms/desktop/chromium/desktop.cc").read_text()
        methods = "\n".join(
            body(source, f"bool Desktop::{name}(")
            for name in ("CanUseManagerPage", "CanReturnEssential", "CanReturnEssentialTarget")
        )
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <memory>
#include <string>
using GURL = std::string;
namespace base { std::string UTF16ToUTF8(std::string value) { return value; } }
enum { AVEN_WORKSPACE_EXPORT_LINK=1, AVEN_WORKSPACE_PENDING_WEB_NAVIGATION=2, AVEN_WORKSPACE_ESSENTIAL=4 };
struct SpacesManagerSnapshot {
  struct Row {
    int flags=1, kind=4;
    std::string space="space", id="tab", profile="work", url="away", pinned_url="home";
    bool pin_away=true;
  };
};
struct Desktop;
struct TabState {
  std::string space_id="space", saved_url="away";
  bool pending_web_navigation=false, save_error=false, close_committed=false;
  bool unpresented_placeholder=false, clear=false;
  bool IsClearPlaceholder() const { return clear; }
  static auto Get(TabState* state) { return state; }
};
struct Page : TabState {
  Desktop* owner=nullptr;
  std::string visible="away", committed="away";
  bool pending=false;
  Page& GetController() { return *this; }
  bool GetPendingEntry() { return pending; }
  bool IsBeingDestroyed() { return false; }
  bool IsCrashed() { return false; }
  auto GetVisibleURL() { return visible; }
  auto GetLastCommittedURL() { return committed; }
  auto GetDelegate() { return owner; }
  int GetBrowserContext() { return 1; }
};
struct SidebarMetadataTarget {
  bool essential=false;
  std::string id, space, profile, raw_url;
  std::shared_ptr<Page> page;
};
struct Desktop {
  Desktop* swift_workspace_=this;
  std::unique_ptr<int> regular_window_;
  std::shared_ptr<Page> live;
  bool accessible=true, routed=true, absent=false, recent=true;
  bool SupportsRecentTabs() const { return recent; }
  bool CanSwitchSpace() const { return false; }  // Snapshot during Ctrl+L.
  bool IsWorkspaceSpaceAccessible(std::string) const { return accessible; }
  bool IsWorkspaceProfileAccessible(std::string) const { return accessible; }
  auto SidebarPinPage(std::string) const { return live; }
  bool SavedPinPageAbsent(std::string) const { return absent; }
  bool SavedTabPageAbsent(std::string,bool,Page*) const { return true; }
  bool IsPageURL(std::string address) const { return address=="home"; }
  bool CanNavigate(std::string,std::string,std::string,int*) { return routed; }
  bool CanNavigate(std::string,Page*) const { return routed; }
  int LoadedProfile(std::string) const { return 1; }
  bool CanUseManagerPage(const SpacesManagerSnapshot::Row&) const;
  bool CanReturnEssential(const SpacesManagerSnapshot::Row&) const;
  bool CanReturnEssentialTarget(const SidebarMetadataTarget&,const GURL&) const;
};
"""
            + methods
            + r"""
int main() {
  Desktop owner, other;
  SpacesManagerSnapshot::Row row;
  auto can_export=[&]{return owner.CanUseManagerPage(row);};
  auto can_reset=[&]{return owner.CanReturnEssential(row);};
  assert(!can_export() && !can_reset());
  owner.absent=true;
  assert(can_export() && can_reset());
  row.pinned_url="internal";
  assert(!can_reset());
  row.pinned_url="home";
  owner.routed=false;
  assert(!can_reset());
  owner.routed=true;
  owner.absent=false;
  owner.live=std::make_shared<Page>();
  auto& page=*owner.live;
  page.owner=&other;
  assert(can_export() && !can_reset());
  page.owner=&owner;
  assert(can_reset());
  page.pending=true;
  assert(!can_export() && !can_reset());
  page.pending=false;
  page.visible="next";
  assert(!can_export());
  page.committed="next";
  assert(!can_export() && !can_reset());
  page.unpresented_placeholder=page.clear=true;
  assert(can_export() && can_reset());
  owner.accessible=false;
  assert(!can_export() && !can_reset());
}
""",
        )
