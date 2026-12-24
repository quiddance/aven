"""Run the Windows Live Folders scope guard against changing manager state."""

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
