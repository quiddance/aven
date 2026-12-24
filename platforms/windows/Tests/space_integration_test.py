"""Run the Windows Space integration scope guard against changing manager state."""

import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class SpaceIntegrationTests(unittest.TestCase):
    def test_scoped_settings_outlive_background_updates_only(self):
        manager = (Path(__file__).resolve().parents[1] / "WinUI/SpacesManager.h").read_text()
        scope = PEERS.method(manager, "  std::function<bool()> IntegrationScope(")
        retire = PEERS.method(manager, "  void RetireInvalidLiveMenu(")
        peers = r"""
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <string>
struct Column {
  std::string id = "Work", profile_id = "Team";
  bool locked = false, protected_space = false;
  unsigned ticket = 10;
  std::shared_ptr<int> menu_lifetime = std::make_shared<int>(0);
};
struct Menu {
  bool enabled = true;
  int count = 3;
  void IsEnabled(bool value) { enabled = value; }
  Menu& Items() { return *this; }
  void Clear() { count = 0; }
};
struct WeakMenu {
  Menu* menu = nullptr;
  WeakMenu get() const { return *this; }
  explicit operator bool() const { return menu != nullptr; }
  Menu& Items() const { return *menu; }
  void IsEnabled(bool value) const { menu->IsEnabled(value); }
};
struct Owner {
  WeakMenu open_live_menu_;
  std::function<bool()> live_menu_current_;
  bool bound() const { return connected; }
  bool connected = true, integrations_ = true;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  std::shared_ptr<int> menu_binding_ = std::make_shared<int>(0);
  std::shared_ptr<int> integration_binding_ = std::make_shared<int>(0);
  std::map<std::string, std::shared_ptr<Column>> entries_;
  ACTUAL
};
int main() {
  std::function<bool()> retired;
  {
    Owner owner;
    auto work = owner.entries_["Work"] = std::make_shared<Column>();
    auto valid = owner.IntegrationScope(*work);
    assert(valid());
    Menu menu;
    owner.open_live_menu_ = {&menu};
    owner.live_menu_current_ = valid;
    ++work->ticket;
    owner.RetireInvalidLiveMenu();
    assert(menu.enabled && menu.count == 3);
    assert(valid());
    work->ticket = 0;
    assert(!valid());
    work->ticket = 12;
    work->locked = true;
    owner.RetireInvalidLiveMenu();
    assert(!menu.enabled && !menu.count && !owner.live_menu_current_);
    assert(!valid());
    work->locked = false;
    work->protected_space = true;
    assert(!valid());
    work->protected_space = false;
    work->profile_id = "Personal";
    assert(!valid());
    work->profile_id = "Team";
    assert(valid());
    owner.connected = false;
    assert(!valid());
    owner.connected = true;
    owner.entries_.clear();
    assert(!valid());
    auto replacement = owner.entries_["Work"] = std::make_shared<Column>();
    assert(!valid());
    valid = owner.IntegrationScope(*replacement);
    owner.integration_binding_ = std::make_shared<int>(0);
    assert(!valid());
    valid = owner.IntegrationScope(*replacement);
    owner.menu_binding_ = std::make_shared<int>(0);
    assert(!valid());
    retired = owner.IntegrationScope(*replacement);
    assert(retired());
  }
  assert(!retired());
}
"""
        PEERS.GlanceLinksTests.compile_run(self, peers.replace("ACTUAL", scope + "\n" + retire))

    def test_vpn_sheet_follows_the_invoked_space_through_read_and_commit(self):
        manager = (Path(__file__).resolve().parents[1] / "WinUI/SpacesManager.h").read_text()
        show = PEERS.method(manager, "  void ShowSpaceVPN(")
        peers = r"""
#include <algorithm>
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>

struct Root {
  struct Bounds { double Height = 600; };
  Bounds Size() const { return {}; }
  explicit operator bool() const { return true; }
};
struct Button {
  bool loaded = true;
  bool IsLoaded() const { return loaded; }
  explicit operator bool() const { return true; }
  Root XamlRoot() const { return {}; }
};
template<class T> struct weak_ref {
  T value;
  T get() const { return value; }
};
struct ScrollViewer { void MaxHeight(double) {} void Content(int) {} };
enum class ContentDialogButton { Close };
struct Column { std::string profile_id; };
struct Dialog {
  bool opened = false;
  explicit operator bool() const { return opened; }
  void Hide() { opened = false; }
};
std::string to_hstring(const std::string& id) { return id; }
namespace integrations {
struct VPNAssignment {
  static inline int reads = 0, writes = 0;
  static inline bool ready = true, save = true, picker = false;
  static inline std::function<void()> on_save;
  VPNAssignment(std::function<void()> read, std::string id, std::string profile) {
    assert(id == "work" && profile == "team");
    ++reads;
    read();
  }
  int root() { return 1; }
  bool Ready() { return ready; }
  bool PickerOpen() { return picker; }
  bool Commit() {
    ++writes;
    if (on_save) on_save();
    return save;
  }
};
}
struct Owner {
  bool busy_ = false, drag_ = false, close_only = false;
  int form_generation_ = 0;
  std::string form_space_;
  std::function<bool()> integration_current_, form_picker_open_, submit;
  std::function<void()> integrations_ = [] {};
  Dialog dialog_;
  std::map<std::string, std::shared_ptr<Column>> entries_;
  bool ModalPresented() { return dialog_.opened; }
  void ShowForm(const wchar_t*, ScrollViewer, const wchar_t* action, std::function<bool()> fn,
                std::nullopt_t, ContentDialogButton) {
    assert(!dialog_ && form_space_ == "work");
    assert((*action != 0) == integrations::VPNAssignment::ready);
    ++form_generation_;
    dialog_.opened = true;
    submit = std::move(fn);
  }
  void FinishIntegrationForm(weak_ref<Button>, std::function<bool()>, bool read_only) {
    close_only = read_only;
  }
  ACTUAL
};
int main() {
  using Draft = integrations::VPNAssignment;
  Owner owner;
  owner.entries_["work"] = std::make_shared<Column>(Column{"team"});
  bool current = false;
  auto open = [&] { owner.ShowSpaceVPN("work", {}, [&] { return current; }); };
  open();
  current = true;
  owner.busy_ = true;
  open();
  owner.busy_ = false;
  assert(!Draft::reads);
  owner.integrations_ = [&] { current = false; };
  open();
  assert(Draft::reads == 1 && !owner.dialog_);
  current = true;
  owner.integrations_ = [] {};
  Draft::ready = false;
  open();
  assert(owner.dialog_ && owner.close_only && !owner.submit() && !Draft::writes);
  owner.dialog_.Hide();
  Draft::ready = true;
  open();
  assert(owner.dialog_ && !owner.close_only);
  Draft::picker = true;
  assert(owner.form_picker_open_());
  Draft::picker = false;
  open();
  assert(Draft::reads == 3);
  current = false;
  assert(!owner.submit() && !Draft::writes);
  current = true;
  Draft::save = false;
  assert(!owner.submit() && owner.dialog_);
  Draft::save = true;
  assert(owner.submit() && !owner.dialog_);
  open();
  Draft::on_save = [&] { ++owner.form_generation_; };
  assert(owner.submit() && owner.dialog_);
}
"""
        PEERS.GlanceLinksTests.compile_run(self, peers.replace("ACTUAL", show))
