"""Exercise the Windows creation form's ticket guard with a controlled host peer."""

import unittest
from pathlib import Path

import links_settings_test as peers


class SpaceCreationTests(unittest.TestCase):
    def test_creation_survives_unrelated_updates_only(self):
        source = (Path(__file__).resolve().parents[1] / "WinUI/SpacesManager.h").read_text()
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <vector>

enum class SpacesManagerAction { kCreateSpace, kCreateFolder, kCreateProfile };
constexpr uint64_t SpacesManagerCapability(SpacesManagerAction action) {
  return uint64_t{1} << static_cast<unsigned>(action);
}
struct CheckBox {
  bool private_space = false;
  explicit operator bool() const { return true; }
  CheckBox IsChecked() const { return *this; }
  bool Value() const { return private_space; }
};
template <class T> struct weak_ref {
  T value;
  T get() const { return value; }
};
struct Manager {
  struct Column {
    std::shared_ptr<int> menu_lifetime = std::make_shared<int>(1);
    std::string profile_id = "a";
    std::wstring name = L"Home";
    bool locked = false, protected_space = false;
    uint64_t ticket = 1, capabilities = 7;
  };
  PROFILE;
  TARGET;
  ALLOWED
  REFRESH
  std::vector<Profile> profiles_ = {{"a", L"Work", L""}, {"b", L"Work", L""}};
  uint64_t guarded_form_ticket_ = 1;
  std::optional<CreationTarget> creation_target_;
};
int main() {
  using Action = SpacesManagerAction;
  Manager manager;
  Manager::Column column;
  manager.creation_target_ = Manager::CreationTarget{
      Action::kCreateSpace, column.menu_lifetime, "a", L"Home",
      false, false, false, manager.profiles_, {}};
  assert(manager.RefreshFormTicket(column));
  ++column.ticket;
  assert(manager.RefreshFormTicket(column) && manager.guarded_form_ticket_ == 2);
  std::swap(manager.profiles_[0], manager.profiles_[1]);
  assert(!manager.RefreshFormTicket(column));
  manager.profiles_ = manager.creation_target_->profiles;
  ++column.ticket;
  const auto reject = [&](auto mutate) {
    auto current = column;
    auto form = manager;
    mutate(current, form);
    assert(!form.RefreshFormTicket(current) && form.guarded_form_ticket_ == 2);
  };
  reject([](auto& c, auto&) { c.menu_lifetime = std::make_shared<int>(2); });
  reject([](auto& c, auto&) { c.profile_id = "b"; });
  reject([](auto& c, auto&) { c.name = L"Renamed"; });
  reject([](auto& c, auto&) { c.locked = true; });
  reject([](auto& c, auto&) { c.protected_space = true; });
  reject([](auto& c, auto&) { c.capabilities = 0; });
  reject([](auto& c, auto&) { c.ticket = 0; });
  reject([](auto&, auto& f) { f.profiles_.pop_back(); });
  reject([](auto&, auto& f) { f.profiles_[0].id = "replacement"; });
  reject([](auto&, auto& f) { f.profiles_[0].name = L"Renamed"; });
  reject([](auto&, auto& f) { f.creation_target_->moving = true; });
  reject([](auto&, auto& f) { f.creation_target_->private_space.value.private_space = true; });
  reject([](auto&, auto& f) { f.creation_target_->action = Action::kCreateProfile; });
  reject([](auto&, auto& f) { f.creation_target_.reset(); });  // Delete
  manager.creation_target_->action = Action::kCreateFolder;
  assert(manager.RefreshFormTicket(column) && manager.guarded_form_ticket_ == 3);
}
"""
        for token, signature in {
            "PROFILE": "  struct Profile {",
            "TARGET": "  struct CreationTarget {",
            "ALLOWED": "  static bool Allowed(const Column&",
            "REFRESH": "  bool RefreshFormTicket(",
        }.items():
            fixture = fixture.replace(token, peers.method(source, signature))
        peers.LinksSettingsTests.compile_run(self, fixture)
