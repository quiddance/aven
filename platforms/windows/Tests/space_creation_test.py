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

    def test_delayed_transfer_cannot_complete_a_new_creation(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/spaces_manager_native.h").read_text()
        start = source.index(
            "    const auto weak =",
            source.index("if (!prepared.first)", source.index("int operation = AVEN_SPACE_CHANGE_TRANSFER;")),
        )
        end = source.index("    return accepted;", start) + len("    return accepted;")
        bridge = (Path(__file__).resolve().parents[1] / "chromium/spaces_manager_bridge.h").read_text()
        guard = source.index("bool NativeSpacesRequestCurrent(")
        cancel = source.index("bool NativeSpacesCreationPending()")
        lock = source.index("void LockNativeSpacesForSystem(")
        profile = source.index("    const auto weak =", source.index("bool DispatchNativeSpacesMutation("))
        desktop = (Path(__file__).resolve().parents[2] / "desktop/chromium/desktop.cc").read_text()
        withdraw = desktop.index("void Desktop::CancelManagerSpaceChange(")
        load = desktop.index(
            "      base::BindOnce(",
            desktop.index("  LoadWorkspaceProfiles(", desktop.index("bool Desktop::StartSpaceChangeRenderers(")),
        )
        fixture = r"""
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace base {
template <class T> using WeakPtr = T*;
template <class F, class... A> auto BindOnce(F f, A... args) {
  return std::bind_front(f, args...);
}
std::wstring UTF16ToWide(std::u16string s) { return {s.begin(), s.end()}; }
}
BRIDGE_TYPES
constexpr int AVEN_SPACE_CHANGE_CREATE_DRAFT = 12;
struct Change {
  uint64_t token;
  int operation = AVEN_SPACE_CHANGE_CREATE_DRAFT;
  bool operator==(uint64_t id) const { return id == token; }
};
struct WindowsWindow {
  struct {
    uint64_t generation = 0, request = 0, pin_reset = 0;
    bool busy = false, succeeded = false;
    std::wstring error;
    std::optional<Change> change;
    bool creating_profile = false;
    std::optional<int> snapshot = 1;
    bool publishing = false;
    struct Auth { int token; };
    std::optional<Auth> authentication;
  } native_spaces_;
  struct Factory {
    WindowsWindow* value;
    WindowsWindow* GetWeakPtr() { return value; }
  } weak_factory_{this};
  int canceled = 0, updates = 0;
  struct SpaceProfileChange {
    struct { WindowsWindow* value; WindowsWindow* get() const {return value;} } initiator;
    bool manager = true;
    std::optional<Change> change;
  };
  std::shared_ptr<SpaceProfileChange> space_profile_change_;
  void CancelSpaceChange(Change) { assert(false); }
  void CancelPrivateSpaceOpen() { assert(false); }
  void CancelSpacePinPrompt() { assert(false); }
  bool SupportsEncryptedSpaces() {return false;}
  void SealPrivateSpace(std::string) {assert(false);}
  void LockProtectedSpaces() {}
  void PublishNativeSpaces() {Update();}
  void CancelSpaceProfileChange(std::u16string) {
    auto current = std::exchange(space_profile_change_, nullptr);
    if (current->change) {
      canceled = current->change->token;
      pending.back()(false, u"canceled");
    } else {
      canceled = -1;
      profile_reply(u"canceled");
    }
  }
  WITHDRAW
  void AdvanceSpaceProfileChange(std::string, bool) {++advances;}
  bool owned = true;
  bool NativeSpacesOwner() const {return owned;}
  bool CanTraversePageFocus() const {return true;}
  bool OwnsPinnedLibraryForeground() const {return true;}
  int host_ = 0;
  int PinnedLibraryContext() const {return 0;}
  struct Api { bool can_invoke(int, int, uint64_t) {return true;} } api;
  Api* spaces_manager_api_ = &api;
  std::optional<int> ReadSpacesManager() const {return 2;} // creation advanced the workspace
  bool SameNativeSpacesRows(int a, int b) const {return a == b;}
  REQUEST_GUARD
  int advances = 0;
  using Desktop = WindowsWindow;
  auto ProfileLoad() {
    auto request = space_profile_change_;
    return LOAD;
  }
  bool admit = true;
  std::function<void(std::u16string)> profile_reply;
  bool AssignManagerSpaceProfile(int, std::string, std::string, std::u16string,
                                 std::u16string, std::function<void(std::u16string)> reply) {
    if (!admit) return false;
    space_profile_change_ = std::make_shared<SpaceProfileChange>();
    space_profile_change_->initiator.value = this;
    profile_reply = std::move(reply);
    return true;
  }
  bool NewProfile() {
    struct { SpacesManagerAction action; uint64_t request; } request{SpacesManagerAction::kCreateProfile, 91};
    std::string space, target;
    std::u16string text, icon;
    PROFILE
  }
  LOCK
  void FinishSpaceAuthentication(int, bool) { assert(false); }
  void Update() { ++updates; }
  using Reply = std::function<void(bool, std::u16string)>;
  std::vector<Reply> pending;
  bool CommitSpaceChange(Change plan, bool, Reply reply) {
    space_profile_change_ = std::make_shared<SpaceProfileChange>();
    space_profile_change_->initiator.value = this;
    space_profile_change_->change = plan;
    pending.push_back(std::move(reply));
    return true;
  }
  CANCEL
  bool Submit(SpacesManagerAction action, uint64_t id, int plan) {
    struct { SpacesManagerAction action; uint64_t request; } request{action, id};
    std::pair<std::optional<Change>, int> prepared{Change{static_cast<uint64_t>(plan)}, 0};
    COMMIT
  }
};
int main() {
  using Action = SpacesManagerAction;
  {
    WindowsWindow window;
    auto& state = window.native_spaces_;
    assert(window.Submit(Action::kCreateSpaceDraft, 17, 44));
    window.LockNativeSpacesForSystem();
    assert(!state.busy && state.request == 17 && !state.succeeded && window.canceled == 44);
    assert(window.Submit(Action::kCreateSpaceDraft, 18, 45));
    window.space_profile_change_.reset(); // saved, loading profiles
    window.LockNativeSpacesForSystem();
    assert(state.busy && state.request == 18 && window.canceled == 44);
    window.pending.back()(true, u"");
    assert(state.succeeded && !state.busy && state.request == 18);
  }
  {
    WindowsWindow window, other;
    assert(window.Submit(Action::kCreateSpaceDraft, 19, 46));
    auto& current = *window.space_profile_change_;
    current.initiator.value = &other;
    window.LockNativeSpacesForSystem();
    assert(!window.canceled);
    current.initiator.value = &window;
    current.change->token = 47;
    assert(window.CancelNativeSpacesRequest(19));
    assert(!window.canceled);
    window.pending.back()(true, u"");
    assert(!window.native_spaces_.succeeded);
  }
  {
    WindowsWindow window;
    auto& state = window.native_spaces_;
    window.admit = false;
    assert(!window.NewProfile() && !state.busy && !state.creating_profile);
    window.admit = true;
    assert(window.NewProfile() && state.busy && state.request == 91);
    auto retained = window.space_profile_change_;
    auto old_load = window.ProfileLoad();
    SpacesManagerRequest request{};
    request.action = Action::kCreateProfile;
    request.request = 91;
    assert(!window.NativeSpacesRequestCurrent(request, true));
    request.action = Action::kCancelRequest;
    request.request = 90;
    assert(!window.NativeSpacesRequestCurrent(request, false));
    request.request = 91;
    window.owned = false;
    assert(!window.NativeSpacesRequestCurrent(request, false));
    window.owned = true;
    state.publishing = true;
    assert(!window.NativeSpacesRequestCurrent(request, false));
    state.publishing = false;
    assert(window.NativeSpacesRequestCurrent(request, false));
    assert(window.CancelNativeSpacesRequest(request.request));
    assert(window.canceled == -1 && !state.busy && !state.creating_profile && !window.updates);
    assert(window.NewProfile());
    old_load("stale");
    assert(!window.advances);
    window.ProfileLoad()("");
    assert(window.advances == 1);
    window.LockNativeSpacesForSystem();
    assert(!state.busy && state.request == 91 && !state.succeeded && !state.creating_profile);
    assert(window.NewProfile());
    window.profile_reply(u"");
    assert(state.succeeded && !state.busy && !state.creating_profile);
  }
  for (auto action : {Action::kMoveTab, Action::kGroupTabs}) {
    for (bool cancel : {false, true}) {
      WindowsWindow window;
      auto& state = window.native_spaces_;
      assert(window.Submit(action, 11, 101));
      assert(window.Submit(Action::kCreateSpaceDraft, 12, 102));
      window.pending[0](true, u"old profile load error");
      assert(state.request == 12 && state.busy && state.change == 102);
      assert(!state.succeeded && state.error.empty() && !window.updates);
      assert(!window.CancelNativeSpacesRequest(11));
      if (cancel) {
        assert(window.CancelNativeSpacesRequest(12));
        assert(window.canceled == 102);
      }
      if (!cancel)
        window.pending[1](true, u"");
      assert(!state.busy && !state.change && state.error.empty());
      assert(state.succeeded == !cancel && window.updates == !cancel);
      assert(state.request == (cancel ? 0 : 12));
    }
  }
}
"""
        types = "".join(
            bridge[bridge.index(signature) : bridge.index("\n};", bridge.index(signature)) + 3] + "\n"
            for signature in (
                "enum class SpacesManagerAction",
                "enum class SpacesManagerPlacement",
                "enum class SpacesManagerProtectionMethod",
                "struct SpacesManagerRequest",
            )
        )
        fixture = fixture.replace("BRIDGE_TYPES", types)
        fixture = fixture.replace("REQUEST_GUARD", source[guard : source.index("\n}", guard) + 2])
        fixture = fixture.replace("COMMIT", source[start:end])
        fixture = fixture.replace("CANCEL", source[cancel : source.index("bool DispatchNativeSpacesMutation(", cancel)])
        fixture = fixture.replace("LOCK", source[lock : source.index("\n}", lock) + 2])
        fixture = fixture.replace("PROFILE", source[profile : source.index("\n  }", profile)])
        fixture = fixture.replace(
            "WITHDRAW", desktop[withdraw : desktop.index("\n}", withdraw) + 2].replace("Desktop::", "")
        )
        callback = desktop[load : desktop.index(";\n", desktop.index("weak_.GetWeakPtr(), std::weak_ptr", load))]
        fixture = fixture.replace("LOAD", callback.rstrip()[:-1].replace("weak_.", "weak_factory_."))
        peers.LinksSettingsTests.compile_run(self, fixture)
