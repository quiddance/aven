#include <stddef.h>

#include "../aven_core_bridge.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <memory>
#include <map>
#include <set>
#include <source_location>
#include <string>
#include <vector>
#include <utility>

namespace {

void Check(
    bool condition,
    const std::source_location& location = std::source_location::current()) {
  if (!condition) {
    std::fprintf(stderr, "Check failed at %s:%u\n", location.file_name(),
                 location.line());
    std::abort();
  }
}

std::string Resolve(const char* input, AvenCoreNavigationKind expected) {
  int32_t kind = -1;
  const std::unique_ptr<char, decltype(&aven_core_dispose_string)> result(
      aven_core_resolve_navigation(input, &kind), aven_core_dispose_string);
  Check(kind == expected);
  Check(static_cast<bool>(result) == (kind != AVEN_CORE_INVALID_NAVIGATION));
  return result ? result.get() : "";
}

void CheckRegularSpaceShortcuts() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-core-bridge-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  {
    const auto path = (root / "Workspace.json").u8string();
    Owner owner(
        aven_core_workspace_open(reinterpret_cast<const char*>(path.c_str()),
                                 nullptr, nullptr),
        aven_core_workspace_close);
    Check(static_cast<bool>(owner));
    const auto resolve = [&](AvenCoreRegularWindowHandle child, int32_t kind,
                             int32_t ordinal, int32_t expected_focus,
                             int32_t closing = 0) {
      int32_t target = -1;
      int32_t focus = -1;
      String result(
          aven_core_workspace_resolve_navigation_shortcut_in_window(
              owner.get(), child, kind, ordinal, closing, &target, &focus),
          aven_core_dispose_string);
      Check(target ==
            (result ? AVEN_SHORTCUT_TARGET_SPACE : AVEN_SHORTCUT_TARGET_NONE));
      Check(focus == expected_focus);
      return result ? std::string(result.get()) : std::string();
    };
    const auto home = resolve(nullptr, AVEN_SHORTCUT_NUMBERED_SPACE, 1, 0);
    Check(!home.empty());
    int32_t status = -1;
    String work(
        aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_ADD_SPACE,
                                  nullptr, "Work", nullptr, &status, nullptr),
        aven_core_dispose_string);
    Check(work && status == AVEN_WORKSPACE_OK);
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Check(static_cast<bool>(child));
    Check(aven_core_regular_window_select(
              child.get(), AVEN_WORKSPACE_SELECT_SPACE, home.c_str(),
              nullptr) == AVEN_WORKSPACE_OK);
    Check(resolve(child.get(), AVEN_SHORTCUT_NEXT_SPACE, 0, 1) == work.get());
    Check(resolve(child.get(), AVEN_SHORTCUT_PREVIOUS_SPACE, 0, 1) ==
          work.get());
    Check(resolve(child.get(), AVEN_SHORTCUT_NUMBERED_SPACE, 2, 0) ==
          work.get());
    Check(resolve(nullptr, AVEN_SHORTCUT_NEXT_SPACE, 0, 1) == home);
    char* selected_space = nullptr;
    char* selected_tab = nullptr;
    Check(aven_core_regular_window_selection(child.get(), &selected_space,
                                             &selected_tab) ==
          AVEN_WORKSPACE_OK);
    String selection(selected_space, aven_core_dispose_string);
    String tab(selected_tab, aven_core_dispose_string);
    Check(selection && selection.get() == home && !tab);
    Check(resolve(child.get(), AVEN_SHORTCUT_NUMBERED_SPACE, 3, 0).empty());
    Check(resolve(child.get(), AVEN_SHORTCUT_NEXT_SPACE, 0, 0, 1).empty());
    const auto other_path = (root / "Other.json").u8string();
    Owner other(aven_core_workspace_open(
                    reinterpret_cast<const char*>(other_path.c_str()), nullptr,
                    nullptr),
                aven_core_workspace_close);
    Check(static_cast<bool>(other));
    Child foreign(aven_core_regular_window_open(other.get(), nullptr),
                  aven_core_regular_window_close);
    Check(static_cast<bool>(foreign));
    Check(resolve(foreign.get(), AVEN_SHORTCUT_NEXT_SPACE, 0, 0).empty());
    const auto retired = child.release();
    aven_core_regular_window_close(retired);
    Check(resolve(retired, AVEN_SHORTCUT_NEXT_SPACE, 0, 0).empty());
  }
  std::filesystem::remove_all(root);
}

void CheckRegularDuplicateTabs() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Rows {
    std::string space, selected;
    std::vector<std::string> tabs;
  };
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-duplicate-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  {
    const auto path = root / "Workspace.json";
    const auto path_text = path.u8string();
    Owner owner(
        aven_core_workspace_open(
            reinterpret_cast<const char*>(path_text.c_str()), nullptr, nullptr),
        aven_core_workspace_close);
    Check(static_cast<bool>(owner));
    const auto rows = [&](AvenCoreRegularWindowHandle child) {
      Rows result;
      const auto visit = +[](void* context, int32_t kind, const char* id,
                             const char*, const char*, const char*, const char*,
                             const char*, uint32_t flags) {
        auto& value = *static_cast<Rows*>(context);
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
          value.space = id;
        if (kind == AVEN_WORKSPACE_TAB) {
          value.tabs.emplace_back(id);
          if (flags & AVEN_WORKSPACE_SELECTED)
            value.selected = id;
        }
      };
      if (child)
        aven_core_regular_window_visit(child, &result, visit);
      else
        aven_core_workspace_visit(owner.get(), &result, visit);
      return result;
    };
    const auto apply = [&](int32_t action, const char* id, const char* value,
                           const char* argument = nullptr,
                           const std::source_location& location =
                               std::source_location::current()) {
      int32_t status = -1;
      String result(aven_core_workspace_apply(owner.get(), action, id, value,
                                              argument, &status, nullptr),
                    aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK, location);
      return result ? std::string(result.get()) : std::string();
    };
    const auto first = apply(AVEN_WORKSPACE_ADD_TAB, nullptr,
                             "https://example.test/first", "First");
    const auto second = apply(AVEN_WORKSPACE_ADD_TAB, nullptr,
                              "https://example.test/second", "Second");
    Check(!first.empty() && !second.empty() && first != second);
    apply(AVEN_WORKSPACE_PIN_TAB, first.c_str(), nullptr);
    apply(AVEN_WORKSPACE_RENAME_TAB, first.c_str(), "Named first");
    const auto home = rows(nullptr).space;
    const auto duplicate = [&](AvenCoreRegularWindowHandle child,
                               const std::string& tab, int32_t operation,
                               const char* address, const char* profile,
                               int32_t expected = AVEN_WORKSPACE_OK,
                               const std::source_location& location =
                                   std::source_location::current()) {
      char* resolved = reinterpret_cast<char*>(1);
      int32_t status = -1;
      String result(
          aven_core_workspace_duplicate_tab_in_window(
              owner.get(), child, home.c_str(), tab.c_str(), operation, address,
              profile, &resolved, &status, nullptr),
          aven_core_dispose_string);
      String resolved_profile(resolved, aven_core_dispose_string);
      if (status != expected)
        std::fprintf(stderr, "Duplicate status %d, expected %d\n", status,
                     expected);
      Check(status == expected, location);
      Check(static_cast<bool>(result) == (expected == AVEN_WORKSPACE_OK));
      Check(static_cast<bool>(resolved_profile) == static_cast<bool>(result));
      return std::pair(result ? std::string(result.get()) : std::string(),
                       resolved_profile ? std::string(resolved_profile.get())
                                        : std::string());
    };
    const auto read = [](const std::filesystem::path& file) {
      std::ifstream input(file, std::ios::binary);
      return std::string(std::istreambuf_iterator<char>(input), {});
    };
    const auto before = read(path);
    const auto prepared =
        duplicate(nullptr, first, AVEN_DUPLICATE_TAB_PREPARE, nullptr, nullptr);
    Check(prepared.first == "https://example.test/first");
    Check(!prepared.second.empty() && read(path) == before);
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Check(static_cast<bool>(child));
    Check(aven_core_regular_window_select(
              child.get(), AVEN_WORKSPACE_SELECT_TAB, second.c_str(),
              nullptr) == AVEN_WORKSPACE_OK);
    const auto copy =
        duplicate(child.get(), first, AVEN_DUPLICATE_TAB_COMMIT,
                  prepared.first.c_str(), prepared.second.c_str());
    Check(!copy.first.empty() && copy.first != first && copy.first != second);
    Check(copy.second == prepared.second);
    Check(rows(child.get()).selected == copy.first);
    Check(rows(nullptr).selected == second);
    Check(rows(nullptr).tabs.size() == 3);
    const auto copied = duplicate(child.get(), copy.first,
                                  AVEN_DUPLICATE_TAB_PREPARE, nullptr, nullptr);
    Check(copied == prepared);
    const auto saved = read(path);
    const auto backup = root / "Saved.json";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    Check(duplicate(child.get(), first, AVEN_DUPLICATE_TAB_PREPARE, nullptr,
                    nullptr) == prepared);
    duplicate(child.get(), first, AVEN_DUPLICATE_TAB_COMMIT,
              prepared.first.c_str(), prepared.second.c_str(),
              AVEN_WORKSPACE_INVALID);
    Check(rows(child.get()).selected == copy.first &&
          rows(nullptr).selected == second && rows(nullptr).tabs.size() == 3);
    Check(read(backup) == saved);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    const auto retry =
        duplicate(child.get(), first, AVEN_DUPLICATE_TAB_COMMIT,
                  prepared.first.c_str(), prepared.second.c_str());
    Check(retry.first != copy.first && rows(nullptr).tabs.size() == 4);
    apply(AVEN_WORKSPACE_UPDATE_TAB, first.c_str(),
          "https://example.test/changed", "Changed");
    duplicate(child.get(), first, AVEN_DUPLICATE_TAB_COMMIT,
              prepared.first.c_str(), prepared.second.c_str(),
              AVEN_WORKSPACE_INVALID);
    duplicate(nullptr, first, 2, nullptr, nullptr, AVEN_WORKSPACE_INVALID);
    duplicate(nullptr, "not-a-uuid", AVEN_DUPLICATE_TAB_PREPARE, nullptr,
              nullptr, AVEN_WORKSPACE_INVALID);
    duplicate(reinterpret_cast<AvenCoreRegularWindowHandle>(uintptr_t{1}),
              first, AVEN_DUPLICATE_TAB_PREPARE, nullptr, nullptr,
              AVEN_WORKSPACE_INVALID);
    const auto rule_profile =
        apply(AVEN_WORKSPACE_ADD_PROFILE, nullptr, "Website profile");
    Check(aven_core_workspace_set_website_profile(
              owner.get(), "example.test", rule_profile.c_str(), nullptr) ==
          AVEN_WORKSPACE_OK);
    const auto routed = duplicate(child.get(), first,
                                  AVEN_DUPLICATE_TAB_PREPARE, nullptr, nullptr);
    Check(routed.first == "https://example.test/changed" &&
          routed.second == rule_profile);
    const auto routed_copy =
        duplicate(child.get(), first, AVEN_DUPLICATE_TAB_COMMIT,
                  routed.first.c_str(), routed.second.c_str());
    Check(routed_copy.second == rule_profile);
    Check(rows(nullptr).selected == second);
    Check(rows(child.get()).selected == routed_copy.first);
    int32_t close_status = -1;
    constexpr char generation[] = "11111111-1111-4111-8111-111111111111";
    String close(
        aven_core_regular_window_begin_tab_close(
            child.get(), first.c_str(), generation, &close_status, nullptr),
        aven_core_dispose_string);
    Check(close && close_status == AVEN_WORKSPACE_OK);
    duplicate(child.get(), first, AVEN_DUPLICATE_TAB_PREPARE, nullptr, nullptr,
              AVEN_WORKSPACE_BUSY);
    Check(aven_core_regular_window_finish_tab_close(
              child.get(), first.c_str(), generation, close.get(), 0,
              nullptr) == AVEN_WORKSPACE_OK);
    const auto other_path = (root / "Other.json").u8string();
    Owner other(aven_core_workspace_open(
                    reinterpret_cast<const char*>(other_path.c_str()), nullptr,
                    nullptr),
                aven_core_workspace_close);
    Check(static_cast<bool>(other));
    Child foreign(aven_core_regular_window_open(other.get(), nullptr),
                  aven_core_regular_window_close);
    Check(static_cast<bool>(foreign));
    duplicate(foreign.get(), first, AVEN_DUPLICATE_TAB_PREPARE, nullptr,
              nullptr, AVEN_WORKSPACE_INVALID);
    for (const char* spelling :
         {"https://EXAMPLE.invalid:443", "https://example.invalid",
          "https://example.invalid:443/"}) {
      const auto tab =
          apply(AVEN_WORKSPACE_ADD_TAB, nullptr, spelling, "Preserved URL");
      const auto prepared_url = duplicate(
          child.get(), tab, AVEN_DUPLICATE_TAB_PREPARE, nullptr, nullptr);
      Check(prepared_url.first == spelling);
      duplicate(child.get(), tab, AVEN_DUPLICATE_TAB_COMMIT,
                "https://example.invalid/", prepared_url.second.c_str(),
                AVEN_WORKSPACE_INVALID);
      const auto preserved =
          duplicate(child.get(), tab, AVEN_DUPLICATE_TAB_COMMIT, spelling,
                    prepared_url.second.c_str());
      Check(!preserved.first.empty() && preserved.first != tab);
      Check(duplicate(child.get(), preserved.first, AVEN_DUPLICATE_TAB_PREPARE,
                      nullptr, nullptr) == prepared_url);
    }
    const auto retired = child.release();
    aven_core_regular_window_close(retired);
    duplicate(retired, first, AVEN_DUPLICATE_TAB_PREPARE, nullptr, nullptr,
              AVEN_WORKSPACE_INVALID);
  }
  std::filesystem::remove_all(root);
}

void CheckUnloadedPinReturn() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Row {
    int32_t kind;
    std::string id, container, profile, title, url, icon;
    uint32_t flags;
    bool operator==(const Row&) const = default;
  };
  constexpr char space[] = "10000000-0000-4000-8000-000000000001";
  constexpr char other_space[] = "10000000-0000-4000-8000-000000000002";
  constexpr char space_profile[] = "20000000-0000-4000-8000-000000000001";
  constexpr char profile[] = "20000000-0000-4000-8000-000000000002";
  constexpr char pin[] = "30000000-0000-4000-8000-000000000001";
  constexpr char foreign_pin[] = "30000000-0000-4000-8000-000000000003";
  constexpr char away[] = "https://pin-away.invalid/current";
  constexpr char home[] = "https://pin-home.invalid/home";
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-unloaded-pin-return-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const auto& path) {
    std::ifstream input(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(input), {});
  };
  for (bool from_child : {false, true}) {
    // Root, folder and legacy missing-home-title pins; unavailable variants
    // retain their complete saved state rather than becoming navigation.
    for (int mode = 0; mode < 9; ++mode) {
      const auto path = root / ((from_child ? "child-" : "primary-") +
                                std::to_string(mode) + ".json");
      std::string fixture = R"json({
        "version":1,
        "profiles":[
          {"id":"20000000-0000-4000-8000-000000000001","name":"Personal"},
          {"id":"20000000-0000-4000-8000-000000000002","name":"Bound"}],
        "selectedSpaceID":"10000000-0000-4000-8000-000000000001",
        "spaces":[{
          "id":"10000000-0000-4000-8000-000000000001","name":"Home",
          "symbol":"house.fill","profileID":"20000000-0000-4000-8000-000000000001",
          "selectedTabID":"30000000-0000-4000-8000-000000000002",
          "folders":[{"id":"40000000-0000-4000-8000-000000000001","name":"Folder"}],
          @split@
          "tabs":[{
            "id":"30000000-0000-4000-8000-000000000001",
            "url":"https://pin-away.invalid/current","title":"Away title",
            "pinned":true,"pinnedURL":"https://pin-home.invalid/home",
            @metadata@
            "customTitle":"Named pin","customTitleURL":"https://pin-home.invalid/home",
            "icon":"⚑","faviconData":"AQID","muted":true,
            "profileID":"20000000-0000-4000-8000-000000000002"
          },{
            "id":"30000000-0000-4000-8000-000000000002",
            "url":"https://neighbor.invalid/page","title":"Neighbor","pinned":false
          }]
        },{
          "id":"10000000-0000-4000-8000-000000000002","name":"Other",
          "symbol":"circle.fill","profileID":"20000000-0000-4000-8000-000000000002",
          "selectedTabID":"30000000-0000-4000-8000-000000000003",
          "tabs":[{"id":"30000000-0000-4000-8000-000000000003",
            "url":"https://foreign.invalid/away","title":"Foreign","pinned":true,
            "pinnedURL":"https://foreign.invalid/home","pinnedTitle":"Foreign home"}]
        }],
        "tabNavigation":["30000000-0000-4000-8000-000000000001",{
          "urls":["https://history.invalid/prior","https://pin-away.invalid/current"],
          "selectedIndex":1}]
      })json";
      std::string metadata =
          mode == 2 ? "" : "\"pinnedTitle\":\"Saved title\",";
      if (mode == 1)
        metadata += "\"folderID\":\"40000000-0000-4000-8000-000000000001\",";
      if (mode == 3)
        metadata += "\"essential\":true,";
      if (mode == 4)
        metadata += "\"pendingWebNavigation\":true,";
      fixture.replace(fixture.find("@metadata@"), 10, metadata);
      const std::string split = mode == 8 ? R"json("splits":[{
          "id":"60000000-0000-4000-8000-000000000001","layout":"sideBySide",
          "tabIDs":["30000000-0000-4000-8000-000000000001","30000000-0000-4000-8000-000000000002"],
          "anchor":"30000000-0000-4000-8000-000000000002"}],)json"
                                          : "";
      fixture.replace(fixture.find("@split@"), 7, split);
      if (mode == 7)
        fixture.insert(fixture.find("\"tabNavigation\":"),
                       "\"websiteProfiles\":{\"pin-home.invalid\":\"20000000-"
                       "0000-4000-8000-000000000001\"},");
      if (mode == 5)
        fixture.replace(fixture.find("\"pinned\":true"), 13,
                        "\"pinned\":false");
      if (mode == 6) {
        const auto start = fixture.find("https://pin-home.invalid/home");
        fixture.replace(start, sizeof(home) - 1, "about:blank");
      }
      {
        std::ofstream output(path);
        output << fixture;
      }
      Owner owner(
          aven_core_workspace_open(path.string().c_str(), nullptr, nullptr),
          aven_core_workspace_close);
      Check(bool(owner));
      Child child(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
      Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                    aven_core_regular_window_close);
      Check(child && sibling);
      Check(aven_core_regular_window_select(
                child.get(), AVEN_WORKSPACE_SELECT_TAB,
                "30000000-0000-4000-8000-000000000002",
                nullptr) == AVEN_WORKSPACE_OK);
      Check(aven_core_regular_window_select(
                sibling.get(), AVEN_WORKSPACE_SELECT_SPACE, other_space,
                nullptr) == AVEN_WORKSPACE_OK);
      const auto rows = [&](AvenCoreRegularWindowHandle window) {
        std::vector<Row> result;
        const auto visit =
            +[](void* raw, int32_t kind, const char* id, const char* container,
                const char* profile, const char* title, const char* url,
                const char* icon, uint32_t flags) {
              static_cast<std::vector<Row>*>(raw)->push_back(
                  {kind, id, container, profile, title, url, icon, flags});
            };
        if (window)
          aven_core_regular_window_visit(window, &result, visit);
        else
          aven_core_workspace_visit(owner.get(), &result, visit);
        return result;
      };
      const auto invoking = from_child ? child.get() : nullptr;
      const auto before_primary = rows(nullptr),
                 before_child = rows(child.get()),
                 before_sibling = rows(sibling.get());
      const auto before = read(path);
      const auto history_start = before.find("\"urls\":[");
      Check(history_start != std::string::npos);
      const auto history_urls = before.substr(
          history_start, before.find(']', history_start) - history_start + 1);
      const auto unchanged = [&] {
        Check(rows(nullptr) == before_primary &&
              rows(child.get()) == before_child &&
              rows(sibling.get()) == before_sibling && read(path) == before);
      };
      const auto attempt = [&](AvenCoreRegularWindowHandle window,
                               const char* wanted_space, const char* tab,
                               const char* current, const char* destination,
                               const char* actual_profile, int32_t expected) {
        char* error = nullptr;
        const auto status = aven_core_workspace_return_unloaded_pin_in_window(
            owner.get(), window, wanted_space, tab, current, destination,
            actual_profile, &error);
        String message(error, aven_core_dispose_string);
        Check(status == expected &&
              bool(message) == (expected != AVEN_WORKSPACE_OK));
      };
      if (mode >= 3) {
        attempt(
            invoking, space, pin, away, home, profile,
            mode == 7 ? AVEN_WORKSPACE_UNSUPPORTED : AVEN_WORKSPACE_INVALID);
        unchanged();
        continue;
      }
      attempt(invoking, other_space, pin, away, home, profile,
              AVEN_WORKSPACE_INVALID);
      attempt(invoking, space, foreign_pin, "https://foreign.invalid/away",
              "https://foreign.invalid/home", profile, AVEN_WORKSPACE_INVALID);
      attempt(invoking, space, pin, "https://pin-away.invalid/stale", home,
              profile, AVEN_WORKSPACE_INVALID);
      attempt(invoking, space, pin, away, "https://pin-home.invalid/stale",
              profile, AVEN_WORKSPACE_INVALID);
      attempt(invoking, space, pin, away, home, space_profile,
              AVEN_WORKSPACE_UNSUPPORTED);
      attempt(invoking, space, pin, away, home, "not-a-uuid",
              AVEN_WORKSPACE_INVALID);
      attempt(invoking, space, "not-a-uuid", away, home, profile,
              AVEN_WORKSPACE_INVALID);
      attempt(invoking, space, pin, "\xFF", home, profile,
              AVEN_WORKSPACE_INVALID);
      attempt(reinterpret_cast<AvenCoreRegularWindowHandle>(uintptr_t{1}),
              space, pin, away, home, profile, AVEN_WORKSPACE_INVALID);
      {
        const auto foreign_path = path.string() + ".foreign";
        Owner foreign(
            aven_core_workspace_open(foreign_path.c_str(), nullptr, nullptr),
            aven_core_workspace_close);
        Check(bool(foreign));
        Child foreign_child(
            aven_core_regular_window_open(foreign.get(), nullptr),
            aven_core_regular_window_close);
        Check(bool(foreign_child));
        attempt(foreign_child.get(), space, pin, away, home, profile,
                AVEN_WORKSPACE_INVALID);
      }
      unchanged();
      constexpr char page[] = "50000000-0000-4000-8000-000000000001";
      int32_t status = -1;
      String close(aven_core_workspace_begin_tab_close_in_window(
                       owner.get(), sibling.get(), pin, page, &status, nullptr),
                   aven_core_dispose_string);
      Check(close && status == AVEN_WORKSPACE_OK);
      attempt(invoking, space, pin, away, home, profile, AVEN_WORKSPACE_BUSY);
      unchanged();
      Check(aven_core_workspace_finish_tab_close_in_window(
                owner.get(), sibling.get(), pin, page, close.get(), 0,
                nullptr) == AVEN_WORKSPACE_OK);
      unchanged();
      const auto backup = path.string() + ".saved";
      std::filesystem::rename(path, backup);
      Check(std::filesystem::create_directory(path));
      attempt(invoking, space, pin, away, home, profile,
              AVEN_WORKSPACE_INVALID);
      Check(rows(nullptr) == before_primary &&
            rows(child.get()) == before_child &&
            rows(sibling.get()) == before_sibling && read(backup) == before);
      Check(std::filesystem::remove(path));
      std::filesystem::rename(backup, path);
      attempt(invoking, space, pin, away, home, profile, AVEN_WORKSPACE_OK);
      const auto expected = [&](std::vector<Row> result, bool selected) {
        for (auto& row : result) {
          if (row.id == pin) {
            row.url = home;
            row.title = "Named pin";
          }
          if (selected &&
              (row.kind == AVEN_WORKSPACE_TAB ||
               row.kind == AVEN_WORKSPACE_REGULAR ||
               row.kind == AVEN_WORKSPACE_PIN ||
               row.kind == AVEN_WORKSPACE_FOLDER_TAB) &&
              (row.container == space || row.id == pin)) {
            row.flags &= ~AVEN_WORKSPACE_SELECTED;
            if (row.id == pin)
              row.flags |= AVEN_WORKSPACE_SELECTED;
          }
        }
        return result;
      };
      Check(rows(nullptr) == expected(before_primary, !from_child) &&
            rows(child.get()) == expected(before_child, from_child) &&
            rows(sibling.get()) == expected(before_sibling, false));
      const auto saved = read(path);
      Check(saved.find(history_urls) != std::string::npos);
      Check(saved.find(mode == 2
                           ? "\"title\":\"Away title\""
                           : "\"title\":\"Saved title\"") != std::string::npos);
      for (const char* retained :
           {"\"customTitle\":\"Named pin\"", "\"customTitleURL\":",
            "\"icon\":\"⚑\"", "\"faviconData\":\"AQID\"", "\"muted\":true",
            "\"tabNavigation\":", "history.invalid", "\"selectedIndex\":1"})
        Check(saved.find(retained) != std::string::npos);
      attempt(invoking, space, pin, away, home, profile,
              AVEN_WORKSPACE_INVALID);
      Check(read(path) == saved);
      const auto stable_primary = rows(nullptr),
                 stable_child = rows(child.get()),
                 stable_sibling = rows(sibling.get());
      attempt(invoking, space, pin, home, home, profile,
              AVEN_WORKSPACE_INVALID);
      Check(read(path) == saved && rows(nullptr) == stable_primary &&
            rows(child.get()) == stable_child &&
            rows(sibling.get()) == stable_sibling);
      auto* retired = child.get();
      child.reset();
      attempt(retired, space, pin, home, home, profile, AVEN_WORKSPACE_INVALID);
      sibling.reset();
      owner.reset();
      owner.reset(
          aven_core_workspace_open(path.string().c_str(), nullptr, nullptr));
      Check(bool(owner));
      const auto restored = rows(nullptr);
      const auto target = std::ranges::find_if(restored, [&](const auto& row) {
        return row.kind == AVEN_WORKSPACE_TAB && row.id == pin;
      });
      Check(target != restored.end() && target->url == home &&
            target->profile == profile &&
            !(target->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION));
      Check(read(path) == saved);
    }
  }
  Check(std::filesystem::remove_all(root) > 0);
}
void CheckRetainedSavedPinClose() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Tab {
    std::string url, title, profile;
    uint32_t flags;
    bool operator==(const Tab&) const = default;
  };
  struct Rows {
    std::string space, selected;
    std::map<std::string, Tab> tabs;
    std::map<std::string, std::pair<int32_t, std::string>> placements;
    bool operator==(const Rows&) const = default;
  };
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-pin-close-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  for (bool from_child : {false, true}) {
    for (int placement : {0, 1, 2}) {
      const auto path = root / ((from_child ? "Child-" : "Primary-") +
                                std::to_string(placement) + ".json");
      const auto path_text = path.u8string();
      Owner owner(aven_core_workspace_open(
                      reinterpret_cast<const char*>(path_text.c_str()), nullptr,
                      nullptr),
                  aven_core_workspace_close);
      Check(static_cast<bool>(owner));
      const auto rows = [&](AvenCoreRegularWindowHandle window) {
        Rows result;
        const auto visit = +[](void* context, int32_t kind, const char* id,
                               const char* container, const char* profile,
                               const char* title, const char* url, const char*,
                               uint32_t flags) {
          auto& result = *static_cast<Rows*>(context);
          if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
            result.space = id;
          if (kind == AVEN_WORKSPACE_TAB) {
            result.tabs.emplace(id, Tab{url, title, profile, flags});
            if (flags & AVEN_WORKSPACE_SELECTED)
              result.selected = id;
          }
          if (kind == AVEN_WORKSPACE_PIN || kind == AVEN_WORKSPACE_FOLDER_TAB ||
              kind == AVEN_WORKSPACE_ESSENTIAL)
            result.placements.emplace(id,
                                      std::pair(kind, std::string(container)));
        };
        if (window)
          aven_core_regular_window_visit(window, &result, visit);
        else
          aven_core_workspace_visit(owner.get(), &result, visit);
        return result;
      };
      const auto apply = [&](int32_t action, const std::string& id,
                             const char* value,
                             const char* argument = nullptr) {
        int32_t status = -1;
        String result(
            aven_core_workspace_apply(owner.get(), action, id.c_str(), value,
                                      argument, &status, nullptr),
            aven_core_dispose_string);
        Check(status == AVEN_WORKSPACE_OK);
        return result ? std::string(result.get()) : std::string();
      };
      const auto neighbor = apply(AVEN_WORKSPACE_ADD_TAB, {},
                                  "https://pin.invalid/neighbor", "Neighbor");
      const auto pin = apply(AVEN_WORKSPACE_ADD_TAB, {},
                             "https://pin.invalid/saved", "Saved title");
      apply(AVEN_WORKSPACE_PIN_TAB, pin, nullptr);
      if (placement == 1) {
        const auto folder = apply(AVEN_WORKSPACE_ADD_FOLDER, {}, "Folder");
        apply(AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER, pin, folder.c_str());
      } else if (placement == 2) {
        apply(AVEN_WORKSPACE_MAKE_ESSENTIAL, pin, nullptr);
        const auto essential = rows(nullptr);
        apply(AVEN_WORKSPACE_UNPIN_TAB, pin, nullptr);
        const auto ordinary = rows(nullptr);
        Check(!ordinary.placements.contains(pin) &&
              ordinary.selected == essential.selected &&
              ordinary.tabs.size() == essential.tabs.size() &&
              ordinary.tabs.at(pin).url == essential.tabs.at(pin).url &&
              ordinary.tabs.at(pin).title == essential.tabs.at(pin).title &&
              ordinary.tabs.at(pin).profile == essential.tabs.at(pin).profile);
        apply(AVEN_WORKSPACE_MAKE_ESSENTIAL, pin, nullptr);
      }
      apply(AVEN_WORKSPACE_UPDATE_TAB, pin, "https://pin.invalid/away",
            "Away title");
      Child child(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
      Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                    aven_core_regular_window_close);
      Check(child && sibling);
      for (auto window : {child.get(), sibling.get()})
        Check(aven_core_regular_window_select(window, AVEN_WORKSPACE_SELECT_TAB,
                                              pin.c_str(),
                                              nullptr) == AVEN_WORKSPACE_OK);
      const auto invoking = from_child ? child.get() : nullptr;
      const auto before_primary = rows(nullptr);
      const auto before_child = rows(child.get());
      const auto before_sibling = rows(sibling.get());
      const auto read = [](const std::filesystem::path& file) {
        std::ifstream input(file, std::ios::binary);
        return std::string(std::istreambuf_iterator<char>(input), {});
      };
      const auto bytes = read(path);
      constexpr char generation[] = "22222222-2222-4222-8222-222222222222";
      const auto begin = [&] {
        int32_t status = -1;
        String token(
            aven_core_regular_window_begin_tab_close(
                child.get(), pin.c_str(), generation, &status, nullptr),
            aven_core_dispose_string);
        Check(token && status == AVEN_WORKSPACE_OK);
        return std::string(token.get());
      };
      const auto veto = begin();
      int32_t rename_status = -1;
      aven_core_dispose_string(aven_core_workspace_apply(
          owner.get(), AVEN_WORKSPACE_RENAME_TAB, pin.c_str(), "Blocked rename",
          nullptr, &rename_status, nullptr));
      Check(rename_status == AVEN_WORKSPACE_BUSY &&
            rows(nullptr) == before_primary &&
            rows(child.get()) == before_child &&
            rows(sibling.get()) == before_sibling && read(path) == bytes);
      int32_t status = -1;
      aven_core_dispose_string(aven_core_workspace_apply(
          owner.get(), AVEN_WORKSPACE_CLOSE_TAB, pin.c_str(), nullptr, nullptr,
          &status, nullptr));
      Check(status == AVEN_WORKSPACE_UNSUPPORTED);
      Check(aven_core_regular_window_finish_tab_close(
                child.get(), pin.c_str(), generation, veto.c_str(), 0,
                nullptr) == AVEN_WORKSPACE_OK);
      Check(rows(nullptr) == before_primary &&
            rows(child.get()) == before_child &&
            rows(sibling.get()) == before_sibling && read(path) == bytes);
      const auto attempt = from_child ? begin() : std::string();
      const auto backup = path.string() + ".saved";
      std::filesystem::rename(path, backup);
      Check(std::filesystem::create_directory(path));
      if (from_child) {
        status = aven_core_regular_window_finish_tab_close(
            child.get(), pin.c_str(), generation, attempt.c_str(), 1, nullptr);
      } else {
        aven_core_dispose_string(aven_core_workspace_apply(
            owner.get(), AVEN_WORKSPACE_CLOSE_TAB, pin.c_str(), nullptr,
            nullptr, &status, nullptr));
      }
      Check(status != AVEN_WORKSPACE_OK && rows(nullptr) == before_primary &&
            rows(child.get()) == before_child &&
            rows(sibling.get()) == before_sibling && read(backup) == bytes);
      Check(std::filesystem::remove(path));
      std::filesystem::rename(backup, path);
      if (from_child) {
        const auto retry = begin();
        Check(aven_core_regular_window_finish_tab_close(
                  child.get(), pin.c_str(), generation, retry.c_str(), 1,
                  nullptr) == AVEN_WORKSPACE_OK);
      } else {
        apply(AVEN_WORKSPACE_CLOSE_TAB, pin, nullptr);
      }
      const auto closed = rows(invoking);
      Check(closed.tabs.size() == 2 && closed.tabs.contains(pin));
      Check(closed.tabs.at(pin).url == "https://pin.invalid/saved" &&
            closed.tabs.at(pin).title == "Saved title" &&
            (closed.tabs.at(pin).flags & AVEN_WORKSPACE_PINNED));
      Check(closed.placements.at(pin) == before_primary.placements.at(pin));
      Check(rows(nullptr).selected.empty() &&
            rows(child.get()).selected.empty() &&
            rows(sibling.get()).selected.empty());
      AvenCoreRegularWindowHandle windows[] = {child.get(), sibling.get()};
      const int32_t visible[] = {1, 1, 1};
      int32_t displayed_owner = -99;
      Check(aven_core_workspace_regular_window_page_host(
                owner.get(), pin.c_str(), windows, 2, visible,
                from_child ? 1 : 0, &displayed_owner) == AVEN_WORKSPACE_OK &&
            displayed_owner == -1);
      char* resolved = nullptr;
      String prepared(aven_core_workspace_duplicate_tab_in_window(
                          owner.get(), invoking, closed.space.c_str(),
                          pin.c_str(), AVEN_DUPLICATE_TAB_PREPARE, nullptr,
                          nullptr, &resolved, &status, nullptr),
                      aven_core_dispose_string);
      String profile(resolved, aven_core_dispose_string);
      Check(prepared && profile && status == AVEN_WORKSPACE_OK &&
            std::string(prepared.get()) == "https://pin.invalid/saved");
      resolved = nullptr;
      String copy(aven_core_workspace_duplicate_tab_in_window(
                      owner.get(), invoking, closed.space.c_str(), pin.c_str(),
                      AVEN_DUPLICATE_TAB_COMMIT, prepared.get(), profile.get(),
                      &resolved, &status, nullptr),
                  aven_core_dispose_string);
      String copied_profile(resolved, aven_core_dispose_string);
      Check(
          copy && status == AVEN_WORKSPACE_OK &&
          std::string(copy.get()) != pin &&
          rows(invoking).selected == copy.get() &&
          rows(invoking).tabs.at(pin) == closed.tabs.at(pin) &&
          !(rows(invoking).tabs.at(copy.get()).flags & AVEN_WORKSPACE_PINNED));
      Check(rows(sibling.get()).selected.empty() &&
            (from_child ? rows(nullptr) : rows(child.get())).selected.empty());
      apply(AVEN_WORKSPACE_CLOSE_TAB, copy.get(), nullptr);
      Check(!rows(invoking).tabs.contains(copy.get()) &&
            rows(invoking).tabs.contains(pin));
      const auto unloaded = +[](void*, const char*) -> int32_t { return 0; };
      Check(aven_core_workspace_has_open_tabs(
                owner.get(), invoking, pin.c_str(), nullptr, unloaded) == 1);
      apply(AVEN_WORKSPACE_CLOSE_TAB, neighbor, nullptr);
      Check(aven_core_workspace_has_open_tabs(
                owner.get(), invoking, pin.c_str(), nullptr, unloaded) == 0);
      if (from_child) {
        Check(aven_core_regular_window_select(
                  invoking, AVEN_WORKSPACE_SELECT_TAB, pin.c_str(), nullptr) ==
              AVEN_WORKSPACE_OK);
      } else {
        apply(AVEN_WORKSPACE_SELECT_TAB, pin, nullptr);
      }
      Check(rows(invoking).selected == pin);
      const auto remove_pin = [&] {
        return from_child ? aven_core_regular_window_close_unloaded_tab(
                                invoking, pin.c_str(), 1, nullptr)
                          : aven_core_workspace_close_unloaded_pin(
                                owner.get(), pin.c_str(), nullptr);
      };
      const auto removal_primary = rows(nullptr);
      const auto removal_child = rows(child.get());
      const auto removal_sibling = rows(sibling.get());
      const auto removal_bytes = read(path);
      const auto removal_lease = begin();
      Check(remove_pin() == AVEN_WORKSPACE_BUSY);
      Check(aven_core_regular_window_finish_tab_close(
                child.get(), pin.c_str(), generation, removal_lease.c_str(), 0,
                nullptr) == AVEN_WORKSPACE_OK);
      std::filesystem::rename(path, backup);
      Check(std::filesystem::create_directory(path));
      Check(remove_pin() != AVEN_WORKSPACE_OK &&
            rows(nullptr) == removal_primary &&
            rows(child.get()) == removal_child &&
            rows(sibling.get()) == removal_sibling &&
            read(backup) == removal_bytes);
      Check(std::filesystem::remove(path));
      std::filesystem::rename(backup, path);
      Check(remove_pin() == AVEN_WORKSPACE_OK);
      Check(!rows(nullptr).tabs.contains(pin) &&
            !rows(child.get()).tabs.contains(pin) &&
            !rows(sibling.get()).tabs.contains(pin));
      std::string archived;
      Check(aven_core_workspace_visit_archive(
                owner.get(), "saved", nullptr, &archived,
                +[](void* context, const char* id, const char*, const char*,
                    const char*, double, int32_t) {
                  *static_cast<std::string*>(context) = id;
                }) == AVEN_WORKSPACE_OK &&
            !archived.empty());
      char* archived_profile = nullptr;
      String archived_url(
          aven_core_workspace_prepare_archive_restore(
              owner.get(), archived.c_str(), &archived_profile, &status),
          aven_core_dispose_string);
      String archive_owner(archived_profile, aven_core_dispose_string);
      Check(archived_url && archive_owner && status == AVEN_WORKSPACE_OK &&
            std::string(archived_url.get()) == "https://pin.invalid/saved");
      const auto archived_bytes = read(path);
      Check(remove_pin() == AVEN_WORKSPACE_INVALID &&
            read(path) == archived_bytes);
      if (from_child && placement == 0) {
        const auto anchor = apply(AVEN_WORKSPACE_ADD_TAB, {},
                                  "https://pin.invalid/anchor", "Anchor");
        const auto member = apply(AVEN_WORKSPACE_ADD_TAB, {},
                                  "https://pin.invalid/member", "Member");
        apply(AVEN_WORKSPACE_PIN_TAB, member, nullptr);
        apply(AVEN_WORKSPACE_UPDATE_TAB, member,
              "https://pin.invalid/member-away", "Member away");
        apply(AVEN_WORKSPACE_ADD_TAB_TO_SPLIT, member, anchor.c_str());
        Check(aven_core_regular_window_select(
                  child.get(), AVEN_WORKSPACE_SELECT_TAB, member.c_str(),
                  nullptr) == AVEN_WORKSPACE_OK);
        String lease(
            aven_core_regular_window_begin_tab_close(
                child.get(), member.c_str(), generation, &status, nullptr),
            aven_core_dispose_string);
        Check(lease && status == AVEN_WORKSPACE_OK);
        Check(aven_core_regular_window_finish_tab_close(
                  child.get(), member.c_str(), generation, lease.get(), 1,
                  nullptr) == AVEN_WORKSPACE_OK);
        Check(
            rows(child.get()).selected == anchor &&
            rows(child.get()).tabs.contains(member) &&
            rows(child.get()).tabs.contains(anchor) &&
            rows(child.get()).tabs.at(member).url ==
                "https://pin.invalid/member" &&
            (rows(child.get()).tabs.at(member).flags & AVEN_WORKSPACE_PINNED));
        int32_t panes = 0;
        aven_core_regular_window_visit_splits(
            child.get(), &panes,
            +[](void* context, const char*, const char*, int32_t, const char*,
                const char*, int32_t) { ++*static_cast<int32_t*>(context); });
        Check(panes == 0);
      }
      {
        const auto metadata =
            apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://rename.invalid/unloaded",
                  "Metadata");
        apply(AVEN_WORKSPACE_PIN_TAB, metadata, nullptr);
        if (placement == 1) {
          const auto folder =
              apply(AVEN_WORKSPACE_ADD_FOLDER, {}, "Metadata folder");
          apply(AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER, metadata, folder.c_str());
        } else if (placement == 2) {
          apply(AVEN_WORKSPACE_MAKE_ESSENTIAL, metadata, nullptr);
        }
        apply(AVEN_WORKSPACE_UPDATE_TAB, metadata,
              "https://rename.invalid/current-away", "Metadata");
        const auto other = apply(AVEN_WORKSPACE_ADD_TAB, {},
                                 "https://rename.invalid/other", "Other");
        for (auto window : {child.get(), sibling.get()})
          Check(aven_core_regular_window_select(
                    window, AVEN_WORKSPACE_SELECT_TAB,
                    (window == child.get() ? other : metadata).c_str(),
                    nullptr) == AVEN_WORKSPACE_OK);
        const auto primary_before = rows(nullptr);
        const auto child_before = rows(child.get());
        const auto sibling_before = rows(sibling.get());
        const auto original_bytes = read(path);
        const auto rename = [&](const char* title, int32_t expected) {
          int32_t result = -1;
          aven_core_dispose_string(aven_core_workspace_apply(
              owner.get(), AVEN_WORKSPACE_RENAME_TAB, metadata.c_str(), title,
              nullptr, &result, nullptr));
          Check(result == expected);
        };
        const auto rename_backup = path.string() + ".rename-saved";
        std::filesystem::rename(path, rename_backup);
        Check(std::filesystem::create_directory(path));
        rename("Metadata title", AVEN_WORKSPACE_INVALID);
        Check(rows(nullptr) == primary_before &&
              rows(child.get()) == child_before &&
              rows(sibling.get()) == sibling_before &&
              read(rename_backup) == original_bytes);
        Check(std::filesystem::remove(path));
        std::filesystem::rename(rename_backup, path);
        rename("Metadata title", AVEN_WORKSPACE_OK);
        auto expected_primary = primary_before;
        auto expected_child = child_before;
        auto expected_sibling = sibling_before;
        for (auto* expected :
             {&expected_primary, &expected_child, &expected_sibling})
          expected->tabs.at(metadata).title = "Metadata title";
        Check(rows(nullptr) == expected_primary &&
              rows(child.get()) == expected_child &&
              rows(sibling.get()) == expected_sibling);
        rename("Metadata", AVEN_WORKSPACE_OK);
        Check(rows(nullptr) == primary_before &&
              rows(child.get()) == child_before &&
              rows(sibling.get()) == sibling_before);
        const auto unpin = [&](AvenCoreTabPlacementOperation operation) {
          return aven_core_workspace_place_tab_in_window(
              owner.get(), invoking, operation, primary_before.space.c_str(),
              metadata.c_str(),
              primary_before.tabs.at(metadata).profile.c_str(),
              AVEN_WORKSPACE_UNPIN_TAB, nullptr, nullptr);
        };
        Check(unpin(AVEN_TAB_PLACEMENT_VALIDATE) == AVEN_WORKSPACE_OK &&
              rows(nullptr) == primary_before &&
              rows(child.get()) == child_before &&
              rows(sibling.get()) == sibling_before);
        const auto before_unpin_bytes = read(path);
        std::filesystem::rename(path, rename_backup);
        Check(std::filesystem::create_directory(path));
        Check(unpin(AVEN_TAB_PLACEMENT_COMMIT) == AVEN_WORKSPACE_INVALID &&
              rows(nullptr) == primary_before &&
              rows(child.get()) == child_before &&
              rows(sibling.get()) == sibling_before &&
              read(rename_backup) == before_unpin_bytes);
        Check(std::filesystem::remove(path));
        std::filesystem::rename(rename_backup, path);
        Check(unpin(AVEN_TAB_PLACEMENT_COMMIT) == AVEN_WORKSPACE_OK);
        expected_primary = primary_before;
        expected_child = child_before;
        expected_sibling = sibling_before;
        for (auto* expected :
             {&expected_primary, &expected_child, &expected_sibling}) {
          expected->tabs.at(metadata).flags &= ~AVEN_WORKSPACE_PINNED;
          expected->placements.erase(metadata);
        }
        Check(rows(nullptr) == expected_primary &&
              rows(child.get()) == expected_child &&
              rows(sibling.get()) == expected_sibling &&
              rows(nullptr).tabs.at(metadata).url ==
                  "https://rename.invalid/current-away");
      }
    }
  }
  std::filesystem::remove_all(root);
}

void CheckRequesterScopedTabClose() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Tab {
    std::string profile, url;
    uint32_t flags;
    bool operator==(const Tab&) const = default;
  };
  struct Rows {
    std::string active;
    std::map<std::string, std::string> selected;
    std::map<std::string, Tab> tabs;
    std::map<std::string, std::pair<int32_t, std::string>> placements;
    bool operator==(const Rows&) const = default;
  };
  const auto Read = [](const std::filesystem::path& path) {
    std::ifstream file(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(file),
                       std::istreambuf_iterator<char>());
  };
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-requester-close-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  for (bool primary_requester : {false, true}) {
    const auto path =
        root / (primary_requester ? "primary.json" : "child.json");
    const auto text = path.string();
    Owner owner(aven_core_workspace_open(text.c_str(), nullptr, nullptr),
                aven_core_workspace_close);
    Check(static_cast<bool>(owner));
    auto rows = [&](AvenCoreRegularWindowHandle child) {
      Rows result;
      const auto visit = +[](void* context, int32_t kind, const char* id,
                             const char* container, const char* profile,
                             const char*, const char* url, const char*,
                             uint32_t flags) {
        auto& result = *static_cast<Rows*>(context);
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
          result.active = id;
        if (kind == AVEN_WORKSPACE_PIN || kind == AVEN_WORKSPACE_FOLDER_TAB) {
          result.placements.emplace(id,
                                    std::pair(kind, std::string(container)));
        }
        if (kind == AVEN_WORKSPACE_TAB) {
          result.tabs.emplace(id, Tab{profile, url, flags});
          if (flags & AVEN_WORKSPACE_SELECTED)
            result.selected[container] = id;
        }
      };
      if (child)
        aven_core_regular_window_visit(child, &result, visit);
      else
        aven_core_workspace_visit(owner.get(), &result, visit);
      return result;
    };
    auto apply = [&](int action, const std::string& id, const char* value,
                     const char* argument = nullptr) {
      int32_t status = -1;
      String result(
          aven_core_workspace_apply(owner.get(), action, id.c_str(), value,
                                    argument, &status, nullptr),
          aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
      return result ? std::string(result.get()) : std::string();
    };
    const auto source = rows(nullptr).active;
    const auto pin =
        apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://pin.invalid/saved", "Saved");
    apply(AVEN_WORKSPACE_PIN_TAB, pin, nullptr);
    std::string folder;
    if (primary_requester) {
      folder = apply(AVEN_WORKSPACE_ADD_FOLDER, {}, "Folder");
      apply(AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER, pin, folder.c_str());
    }
    const auto sibling_tab = apply(AVEN_WORKSPACE_ADD_TAB, {},
                                   "https://pin.invalid/sibling", "Sibling");
    const auto other = apply(AVEN_WORKSPACE_ADD_SPACE, {}, "Other");
    const auto other_tab =
        apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://pin.invalid/other", "Other");
    apply(AVEN_WORKSPACE_SELECT_TAB, pin, nullptr);
    Child requester(aven_core_regular_window_open(owner.get(), nullptr),
                    aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(requester && sibling);
    auto select = [&](AvenCoreRegularWindowHandle child, int action,
                      const std::string& id) {
      Check(aven_core_regular_window_select(child, action, id.c_str(),
                                            nullptr) == AVEN_WORKSPACE_OK);
    };
    select(requester.get(), AVEN_WORKSPACE_SELECT_TAB, pin);
    select(sibling.get(), AVEN_WORKSPACE_SELECT_TAB, pin);
    apply(AVEN_WORKSPACE_UPDATE_TAB, pin, "https://pin.invalid/away", "Away");
    constexpr char page[] = "50000000-0000-4000-8000-000000000001";
    auto begin = [&](AvenCoreRegularWindowHandle child, int expected) {
      int32_t status = -1;
      String token(aven_core_workspace_begin_tab_close_in_window(
                       owner.get(), child, pin.c_str(), page, &status, nullptr),
                   aven_core_dispose_string);
      Check(status == expected &&
            bool(token) == (expected == AVEN_WORKSPACE_OK));
      return token ? std::string(token.get()) : std::string();
    };
    auto finish = [&](AvenCoreRegularWindowHandle child,
                      const std::string& token, bool allowed) {
      return aven_core_workspace_finish_tab_close_in_window(
          owner.get(), child, pin.c_str(), page, token.c_str(), allowed,
          nullptr);
    };
    const auto request = primary_requester ? nullptr : requester.get();
    auto p = rows(nullptr), c = rows(requester.get()), s = rows(sibling.get());
    auto bytes = Read(path);
    int32_t legacy_status = -1;
    aven_core_dispose_string(aven_core_regular_window_begin_tab_close(
        nullptr, pin.c_str(), page, &legacy_status, nullptr));
    Check(legacy_status == AVEN_WORKSPACE_INVALID);
    Check(rows(nullptr) == p && rows(requester.get()) == c &&
          rows(sibling.get()) == s && Read(path) == bytes);
    const auto veto = begin(request, AVEN_WORKSPACE_OK);
    Check(finish(primary_requester ? requester.get() : nullptr, veto, true) ==
          AVEN_WORKSPACE_INVALID);
    Check(finish(sibling.get(), veto, true) == AVEN_WORKSPACE_INVALID);
    Check(finish(request, veto, false) == AVEN_WORKSPACE_OK);
    Check(rows(nullptr) == p && rows(requester.get()) == c &&
          rows(sibling.get()) == s && Read(path) == bytes);
    const auto success = begin(request, AVEN_WORKSPACE_OK);
    Check(finish(request, success, true) == AVEN_WORKSPACE_OK);
    for (auto window : {static_cast<AvenCoreRegularWindowHandle>(nullptr),
                        requester.get(), sibling.get()}) {
      auto after = rows(window);
      Check(after.active == source && !after.selected.contains(source));
      Check(after.tabs.at(pin).url == "https://pin.invalid/saved" &&
            (after.tabs.at(pin).flags & AVEN_WORKSPACE_PINNED));
    }
    // Correct requester-child context with the conceptual page owner on another
    // Space.
    if (primary_requester) {
      select(requester.get(), AVEN_WORKSPACE_SELECT_TAB, other_tab);
      apply(AVEN_WORKSPACE_SELECT_TAB, pin, nullptr);
    } else {
      apply(AVEN_WORKSPACE_SELECT_TAB, other_tab, nullptr);
      select(requester.get(), AVEN_WORKSPACE_SELECT_TAB, pin);
    }
    select(sibling.get(), AVEN_WORKSPACE_SELECT_TAB, sibling_tab);
    apply(AVEN_WORKSPACE_UPDATE_TAB, pin, "https://pin.invalid/again", "Again");
    p = rows(nullptr);
    c = rows(requester.get());
    s = rows(sibling.get());
    bytes = Read(path);
    Check(p.active == (primary_requester ? source : other) &&
          c.active == (primary_requester ? other : source) &&
          s.active == source);
    const auto failed = begin(request, AVEN_WORKSPACE_OK);
    const auto backup = path.string() + ".saved";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    Check(finish(request, failed, true) != AVEN_WORKSPACE_OK);
    Check(rows(nullptr) == p && rows(requester.get()) == c &&
          rows(sibling.get()) == s && Read(backup) == bytes);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    const auto retry = begin(request, AVEN_WORKSPACE_OK);
    Check(finish(request, retry, true) == AVEN_WORKSPACE_OK);
    const auto source_rows =
        rows(primary_requester ? nullptr : requester.get());
    const auto owner_rows = rows(primary_requester ? requester.get() : nullptr);
    Check(source_rows.active == source &&
          !source_rows.selected.contains(source));
    Check(source_rows.placements.at(pin) ==
          std::pair<int32_t, std::string>(primary_requester
                                              ? AVEN_WORKSPACE_FOLDER_TAB
                                              : AVEN_WORKSPACE_PIN,
                                          primary_requester ? folder : source));
    Check(owner_rows.active == other &&
          owner_rows.selected.at(other) == other_tab);
    Check(rows(sibling.get()).selected.at(source) == sibling_tab);
    Check(rows(nullptr).tabs.at(pin).url == "https://pin.invalid/saved");
    const auto changed_route = begin(request, AVEN_WORKSPACE_OK);
    apply(AVEN_WORKSPACE_UPDATE_TAB, pin, "https://pin.invalid/transient",
          "Transient");
    apply(AVEN_WORKSPACE_UPDATE_TAB, pin, "https://pin.invalid/saved", "Saved");
    bytes = Read(path);
    p = rows(nullptr);
    c = rows(requester.get());
    s = rows(sibling.get());
    Check(finish(request, changed_route, true) == AVEN_WORKSPACE_INVALID);
    Check(Read(path) == bytes && rows(nullptr) == p &&
          rows(requester.get()) == c && rows(sibling.get()) == s);
    // Authentication is against the supplied workspace before dereferencing
    // child.
    const auto foreign_path = root / (primary_requester ? "foreign-primary.json"
                                                        : "foreign-child.json");
    {
      std::ofstream output(foreign_path);
      output << Read(path);
    }
    Owner foreign(aven_core_workspace_open(foreign_path.string().c_str(),
                                           nullptr, nullptr),
                  aven_core_workspace_close);
    Check(static_cast<bool>(foreign));
    int32_t foreign_status = -1;
    aven_core_dispose_string(aven_core_workspace_begin_tab_close_in_window(
        foreign.get(), requester.get(), pin.c_str(), page, &foreign_status,
        nullptr));
    Check(foreign_status == AVEN_WORKSPACE_INVALID);
    const auto context_token = begin(request, AVEN_WORKSPACE_OK);
    Check(aven_core_workspace_finish_tab_close_in_window(
              owner.get(), request, pin.c_str(),
              "50000000-0000-4000-8000-000000000002", context_token.c_str(), 1,
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_finish_tab_close_in_window(
              owner.get(), request, pin.c_str(), page,
              "50000000-0000-4000-8000-000000000003", 1,
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_finish_tab_close_in_window(
              foreign.get(), nullptr, pin.c_str(), page, context_token.c_str(),
              1, nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_finish_tab_close_in_window(
              owner.get(), request, pin.c_str(), page, context_token.c_str(), 2,
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(finish(request, context_token, false) == AVEN_WORKSPACE_OK);
    if (!primary_requester) {
      const auto retired = begin(request, AVEN_WORKSPACE_OK);
      const auto retired_handle = requester.get();
      requester.reset();
      begin(retired_handle, AVEN_WORKSPACE_INVALID);
      const auto after_retirement = begin(sibling.get(), AVEN_WORKSPACE_OK);
      Check(finish(sibling.get(), retired, true) == AVEN_WORKSPACE_INVALID);
      Check(finish(sibling.get(), after_retirement, false) ==
            AVEN_WORKSPACE_OK);
    }
  }
  std::filesystem::remove_all(root);
}

void CheckRegularBackgroundLinks() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Tab {
    std::string profile, address;
    bool pending;
  };
  struct Rows {
    std::string space, selected;
    std::map<std::string, Tab> tabs;
  };
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-background-link-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  {
    const auto path = root / "Workspace.json";
    const auto text = path.string();
    Owner owner(aven_core_workspace_open(text.c_str(), nullptr, nullptr),
                aven_core_workspace_close);
    Check(static_cast<bool>(owner));
    const auto apply = [&](int32_t action, const char* id, const char* value) {
      int32_t status = -1;
      String result(aven_core_workspace_apply(owner.get(), action, id, value,
                                              nullptr, &status, nullptr),
                    aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
      return result ? std::string(result.get()) : std::string();
    };
    const auto rows = [&](AvenCoreRegularWindowHandle child) {
      Rows result;
      const auto visit = +[](void* context, int32_t kind, const char* id,
                             const char*, const char* profile, const char*,
                             const char* address, const char*, uint32_t flags) {
        auto& result = *static_cast<Rows*>(context);
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
          result.space = id;
        if (kind == AVEN_WORKSPACE_TAB) {
          result.tabs.emplace(
              id, Tab{profile, address,
                      !!(flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION)});
          if (flags & AVEN_WORKSPACE_SELECTED)
            result.selected = id;
        }
      };
      if (child)
        aven_core_regular_window_visit(child, &result, visit);
      else
        aven_core_workspace_visit(owner.get(), &result, visit);
      return result;
    };
    const auto first =
        apply(AVEN_WORKSPACE_ADD_TAB, nullptr, "https://source.test/first");
    const auto second =
        apply(AVEN_WORKSPACE_ADD_TAB, nullptr, "https://source.test/second");
    const auto primary = rows(nullptr);
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Check(static_cast<bool>(child));
    Check(aven_core_regular_window_select(
              child.get(), AVEN_WORKSPACE_SELECT_TAB, first.c_str(), nullptr) ==
          AVEN_WORKSPACE_OK);
    const auto child_before = rows(child.get());
    const auto open = [&](AvenCoreRegularWindowHandle source,
                          const std::string& opener, const char* profile,
                          const char* address,
                          int32_t expected = AVEN_WORKSPACE_OK) {
      int32_t status = -1;
      String result(aven_core_workspace_open_background_link_in_window(
                        owner.get(), source, primary.space.c_str(),
                        opener.c_str(), profile, address, &status, nullptr),
                    aven_core_dispose_string);
      if (status != expected)
        std::fprintf(stderr, "Background %s status %d, expected %d\n", address,
                     status, expected);
      Check(status == expected);
      Check(static_cast<bool>(result) == (expected == AVEN_WORKSPACE_OK));
      return result ? std::string(result.get()) : std::string();
    };
    const auto source_profile = primary.tabs.at(second).profile;
    const auto a = open(nullptr, second, source_profile.c_str(),
                        "https://destination.test/a");
    const auto b = open(child.get(), first, source_profile.c_str(),
                        "https://destination.test/b");
    Check(a != b && !a.empty() && !b.empty());
    Check(rows(nullptr).selected == primary.selected &&
          rows(child.get()).selected == child_before.selected);
    Check(rows(nullptr).tabs.size() == 4 &&
          rows(nullptr).tabs.at(a).profile == source_profile);
    Check(!rows(nullptr).tabs.at(a).pending &&
          !rows(nullptr).tabs.at(b).pending);
    open(nullptr, first, source_profile.c_str(),
         "https://destination.test/hidden", AVEN_WORKSPACE_INVALID);
    open(reinterpret_cast<AvenCoreRegularWindowHandle>(uintptr_t{1}), second,
         source_profile.c_str(), "https://destination.test/stale",
         AVEN_WORKSPACE_INVALID);
    open(nullptr, second, source_profile.c_str(), "javascript:alert(1)",
         AVEN_WORKSPACE_INVALID);
    const auto assigned_profile =
        apply(AVEN_WORKSPACE_ADD_PROFILE, nullptr, "Assigned");
    Check(aven_core_workspace_set_website_profile(
              owner.get(), "assigned.test", assigned_profile.c_str(),
              nullptr) == AVEN_WORKSPACE_OK);
    const auto assigned = open(child.get(), first, source_profile.c_str(),
                               "https://assigned.test/target");
    Check(rows(nullptr).tabs.at(assigned).profile == assigned_profile &&
          rows(nullptr).tabs.at(assigned).pending);
    Check(rows(nullptr).selected == primary.selected &&
          rows(child.get()).selected == child_before.selected);
    Check(aven_core_workspace_acknowledge_profile_replacement(
              owner.get(), child.get(), assigned.c_str(), primary.space.c_str(),
              assigned_profile.c_str(), "https://assigned.test/stale",
              "https://assigned.test/target", "Target",
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_acknowledge_profile_replacement(
              owner.get(), child.get(), assigned.c_str(), primary.space.c_str(),
              assigned_profile.c_str(), "https://assigned.test/target",
              "https://assigned.test/target", "Target",
              nullptr) == AVEN_WORKSPACE_OK);
    Check(!rows(nullptr).tabs.at(assigned).pending);
    const auto read = [](const std::filesystem::path& path) {
      std::ifstream input(path, std::ios::binary);
      return std::string(std::istreambuf_iterator<char>(input), {});
    };
    const auto before = read(path);
    const auto saved = root / "Saved.json";
    std::filesystem::rename(path, saved);
    Check(std::filesystem::create_directory(path));
    open(child.get(), first, source_profile.c_str(),
         "https://destination.test/retry", AVEN_WORKSPACE_INVALID);
    Check(rows(nullptr).tabs.size() == 5 && read(saved) == before);
    Check(rows(nullptr).selected == primary.selected &&
          rows(child.get()).selected == child_before.selected);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(saved, path);
    Check(!open(child.get(), first, source_profile.c_str(),
                "https://destination.test/retry")
               .empty());
    Check(rows(nullptr).tabs.size() == 6);
  }
  std::filesystem::remove_all(root);
}

void CheckRegularTabPlacement() {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  struct Rows {
    std::string space, selected, profile;
    std::map<std::string, std::pair<int32_t, std::string>> placements;
    bool operator==(const Rows&) const = default;
  };
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-placement-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const std::filesystem::path& path) {
    std::ifstream file(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(file), {});
  };
  for (bool primary : {false, true}) {
    const auto path = root / (primary ? "primary.json" : "child.json");
    Owner owner(
        aven_core_workspace_open(path.string().c_str(), nullptr, nullptr),
        aven_core_workspace_close);
    Check(bool(owner));
    const auto apply = [&](int32_t action, const std::string& id,
                           const char* value) {
      int32_t status = -1;
      String result(aven_core_workspace_apply(owner.get(), action, id.c_str(),
                                              value, nullptr, &status, nullptr),
                    aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
      return result ? std::string(result.get()) : std::string();
    };
    const auto rows = [&](AvenCoreRegularWindowHandle child) {
      Rows result;
      const auto visitor = +[](void* context, int32_t kind, const char* id,
                               const char* container, const char* profile,
                               const char*, const char*, const char*,
                               uint32_t flags) {
        auto& rows = *static_cast<Rows*>(context);
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED)) {
          rows.space = id;
          rows.profile = profile;
        }
        if (kind == AVEN_WORKSPACE_TAB && (flags & AVEN_WORKSPACE_SELECTED))
          rows.selected = id;
        if (kind == AVEN_WORKSPACE_PIN || kind == AVEN_WORKSPACE_FOLDER_TAB ||
            kind == AVEN_WORKSPACE_ESSENTIAL)
          rows.placements[id] = {kind, container};
      };
      if (child)
        aven_core_regular_window_visit(child, &result, visitor);
      else
        aven_core_workspace_visit(owner.get(), &result, visitor);
      return result;
    };
    const auto source =
        apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://source.test/saved");
    const auto selected =
        apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://selected.test/draft");
    const auto folder = apply(AVEN_WORKSPACE_ADD_FOLDER, {}, "Folder");
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(child && sibling);
    for (auto window : {child.get(), sibling.get()})
      Check(aven_core_regular_window_select(window, AVEN_WORKSPACE_SELECT_TAB,
                                            source.c_str(),
                                            nullptr) == AVEN_WORKSPACE_OK);
    const auto before = rows(nullptr), child_before = rows(child.get()),
               sibling_before = rows(sibling.get());
    Check(before.selected == selected);
    const auto request = primary ? nullptr : child.get();
    const auto place = [&](AvenCoreTabPlacementOperation operation,
                           AvenCoreWorkspaceAction action,
                           const char* destination,
                           int32_t expected = AVEN_WORKSPACE_OK) {
      const auto status = aven_core_workspace_place_tab_in_window(
          owner.get(), request, operation, before.space.c_str(), source.c_str(),
          before.profile.c_str(), action, destination, nullptr);
      Check(status == expected);
    };
    const auto selections = [&] {
      Check(rows(nullptr).selected == before.selected &&
            rows(child.get()).selected == child_before.selected &&
            rows(sibling.get()).selected == sibling_before.selected);
    };
    apply(AVEN_WORKSPACE_TOGGLE_PINS, {}, "");
    struct FolderQuery {
      AvenCoreWorkspaceHandle owner;
      AvenCoreRegularWindowHandle child;
      std::string space;
      std::vector<std::pair<std::string, std::string>> folders;
      int32_t mutation = -1, nested = -1;
    } query{owner.get(), request, before.space};
    const auto visitFolders =
        +[](void* scope, int32_t kind, const char* id, const char* container,
            const char*, const char* name, const char*, const char*, uint32_t) {
          auto& value = *static_cast<FolderQuery*>(scope);
          Check(kind == AVEN_WORKSPACE_FOLDER && value.space == container);
          value.folders.emplace_back(id, name);
          String result(aven_core_workspace_apply(
                            value.owner, AVEN_WORKSPACE_ADD_FOLDER, "",
                            "Reentrant", "", &value.mutation, nullptr),
                        aven_core_dispose_string);
          Check(!result && value.mutation != AVEN_WORKSPACE_OK);
          value.nested = aven_core_workspace_visit_placement_folders_in_window(
              value.owner, value.child, value.space.c_str(), nullptr,
              +[](void*, int32_t, const char*, const char*, const char*,
                  const char*, const char*, const char*, uint32_t) {});
        };
    auto saved = read(path);
    unsigned visibleFolders = 0;
    const auto countVisibleFolders =
        +[](void* context, int32_t kind, const char*, const char*, const char*,
            const char*, const char*, const char*, uint32_t) {
          if (kind == AVEN_WORKSPACE_FOLDER)
            ++*static_cast<unsigned*>(context);
        };
    if (request)
      aven_core_regular_window_visit(request, &visibleFolders,
                                     countVisibleFolders);
    else
      aven_core_workspace_visit(owner.get(), &visibleFolders,
                                countVisibleFolders);
    Check(visibleFolders ==
          0);  // The old visible-row visitor contract is unchanged.
    Check(aven_core_workspace_visit_placement_folders_in_window(
              owner.get(), request, before.space.c_str(), &query,
              visitFolders) == AVEN_WORKSPACE_OK &&
          query.folders ==
              std::vector{std::pair(folder, std::string("Folder"))} &&
          query.nested == AVEN_WORKSPACE_BUSY && read(path) == saved);
    Check(aven_core_workspace_visit_placement_folders_in_window(
              owner.get(), request, "00000000-0000-4000-8000-000000000001",
              &query, visitFolders) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_visit_placement_folders_in_window(
              owner.get(), request, before.space.c_str(), &query, nullptr) ==
          AVEN_WORKSPACE_INVALID);
    apply(AVEN_WORKSPACE_TOGGLE_PINS, {}, "");
    saved = read(path);
    place(AVEN_TAB_PLACEMENT_VALIDATE, AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
          folder.c_str());
    Check(read(path) == saved && rows(nullptr) == before);
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
          folder.c_str());
    Check(rows(nullptr).placements.at(source) ==
          std::pair(int32_t(AVEN_WORKSPACE_FOLDER_TAB), folder));
    selections();
    saved = read(path);
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
          folder.c_str());
    Check(read(path) == saved);  // Same folder neither reorders nor saves.
    selections();
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_MAKE_ESSENTIAL, "");
    Check(rows(nullptr).placements.at(source).first ==
          AVEN_WORKSPACE_ESSENTIAL);
    selections();
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_PIN_TAB, "");
    Check(rows(nullptr).placements.at(source).first == AVEN_WORKSPACE_PIN);
    selections();
    saved = read(path);
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
          "00000000-0000-4000-8000-000000000001", AVEN_WORKSPACE_INVALID);
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_CLOSE_TAB, "",
          AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_place_tab_in_window(
              owner.get(),
              reinterpret_cast<AvenCoreRegularWindowHandle>(uintptr_t{1}),
              AVEN_TAB_PLACEMENT_COMMIT, before.space.c_str(), source.c_str(),
              before.profile.c_str(), AVEN_WORKSPACE_PIN_TAB, "",
              nullptr) == AVEN_WORKSPACE_INVALID);
    const auto foreignPath =
        root / (primary ? "foreign-primary.json" : "foreign-child.json");
    Owner foreign(aven_core_workspace_open(foreignPath.string().c_str(),
                                           nullptr, nullptr),
                  aven_core_workspace_close);
    Child foreignChild(aven_core_regular_window_open(foreign.get(), nullptr),
                       aven_core_regular_window_close);
    Child retired(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    const auto retiredHandle = retired.release();
    aven_core_regular_window_close(retiredHandle);
    for (auto invalidChild : {foreignChild.get(), retiredHandle})
      Check(aven_core_workspace_visit_placement_folders_in_window(
                owner.get(), invalidChild, before.space.c_str(), &query,
                visitFolders) == AVEN_WORKSPACE_INVALID);
    for (auto invalidChild : {foreignChild.get(), retiredHandle})
      Check(aven_core_workspace_place_tab_in_window(
                owner.get(), invalidChild, AVEN_TAB_PLACEMENT_COMMIT,
                before.space.c_str(), source.c_str(), before.profile.c_str(),
                AVEN_WORKSPACE_PIN_TAB, "", nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_place_tab_in_window(
              owner.get(), request,
              static_cast<AvenCoreTabPlacementOperation>(42),
              before.space.c_str(), source.c_str(), before.profile.c_str(),
              AVEN_WORKSPACE_PIN_TAB, "", nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_place_tab_in_window(
              owner.get(), request, AVEN_TAB_PLACEMENT_COMMIT, nullptr,
              source.c_str(), before.profile.c_str(), AVEN_WORKSPACE_PIN_TAB,
              "", nullptr) == AVEN_WORKSPACE_INVALID);
    int32_t oldStatus = -1;
    String oldResult(aven_core_regular_window_apply(
                         child.get(), AVEN_WORKSPACE_PIN_TAB, source.c_str(),
                         "", "", before.profile.c_str(), &oldStatus, nullptr),
                     aven_core_dispose_string);
    Check(!oldResult && oldStatus == AVEN_WORKSPACE_INVALID);
    Check(read(path) == saved);
    selections();
    const auto backup = root / "Backup.json";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
          folder.c_str(), AVEN_WORKSPACE_INVALID);
    Check(read(backup) == saved &&
          rows(nullptr).placements.at(source).first == AVEN_WORKSPACE_PIN);
    selections();
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    place(AVEN_TAB_PLACEMENT_COMMIT, AVEN_WORKSPACE_MOVE_TAB_TO_FOLDER,
          folder.c_str());
    selections();
    const auto remove = [&] {
      return primary ? aven_core_workspace_close_unloaded_pin(
                           owner.get(), source.c_str(), nullptr)
                     : aven_core_regular_window_close_unloaded_tab(
                           request, source.c_str(), 1, nullptr);
    };
    saved = read(path);
    const auto retained = rows(nullptr), retainedChild = rows(child.get()),
               retainedSibling = rows(sibling.get());
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    Check(remove() != AVEN_WORKSPACE_OK && read(backup) == saved &&
          rows(nullptr) == retained && rows(child.get()) == retainedChild &&
          rows(sibling.get()) == retainedSibling);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    Check(remove() == AVEN_WORKSPACE_OK &&
          !rows(nullptr).placements.contains(source));
    Check(remove() != AVEN_WORKSPACE_OK);
    unsigned archives = 0;
    Check(aven_core_workspace_visit_archive(
              owner.get(), nullptr, nullptr, &archives,
              +[](void* context, const char*, const char*, const char*,
                  const char*, double, int32_t) {
                ++*static_cast<unsigned*>(context);
              }) == AVEN_WORKSPACE_OK &&
          archives == 1);
  }
  std::filesystem::remove_all(root);
}

void CheckRendererTabAdoption() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Row {
    std::string profile, address;
    bool pending;
    bool operator==(const Row&) const = default;
  };
  struct Rows {
    std::string active;
    std::map<std::string, std::string> selection;
    std::map<std::string, Row> tabs;
    bool operator==(const Rows&) const = default;
  };
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-renderer-adoption-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const std::filesystem::path& path) {
    std::ifstream input(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(input), {});
  };
  for (bool primary : {false, true}) {
    const auto path = root / (primary ? "Primary.json" : "Child.json");
    const auto text = path.string();
    Owner owner(aven_core_workspace_open(text.c_str(), nullptr, nullptr),
                aven_core_workspace_close);
    Check(static_cast<bool>(owner));
    const auto apply = [&](int action, const char* id, const char* value) {
      int32_t status = -1;
      String result(aven_core_workspace_apply(owner.get(), action, id, value,
                                              nullptr, &status, nullptr),
                    aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
      return result ? std::string(result.get()) : std::string();
    };
    const auto source =
        apply(AVEN_WORKSPACE_ADD_TAB, nullptr, "https://source.test/document");
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(child && sibling);
    auto* requester = primary ? nullptr : child.get();
    for (auto* window : {child.get(), sibling.get()})
      Check(aven_core_regular_window_select(window, AVEN_WORKSPACE_SELECT_TAB,
                                            source.c_str(),
                                            nullptr) == AVEN_WORKSPACE_OK);
    const auto rows = [&](AvenCoreRegularWindowHandle window) {
      Rows result;
      const auto visit = +[](void* context, int32_t kind, const char* id,
                             const char* space, const char* profile,
                             const char*, const char* address, const char*,
                             uint32_t flags) {
        auto& result = *static_cast<Rows*>(context);
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
          result.active = id;
        if (kind == AVEN_WORKSPACE_TAB) {
          result.tabs.emplace(
              id, Row{profile, address,
                      !!(flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION)});
          if (flags & AVEN_WORKSPACE_SELECTED)
            result.selection[space] = id;
        }
      };
      if (window)
        aven_core_regular_window_visit(window, &result, visit);
      else
        aven_core_workspace_visit(owner.get(), &result, visit);
      return result;
    };
    const auto original = rows(nullptr);
    const auto profile = original.tabs.at(source).profile;
    const auto space = original.active;
    const char* background = "00000000-0000-4000-8000-000000000071";
    const char* foreground = "00000000-0000-4000-8000-000000000072";
    const auto adopt = [&](AvenCoreRegularWindowHandle window, const char* page,
                           const char* actual_profile, const char* address,
                           int foreground, int32_t expected) {
      int32_t status = -1;
      String result(aven_core_workspace_adopt_renderer_tab_in_window(
                        owner.get(), window, space.c_str(), source.c_str(),
                        actual_profile, page, address, "Live document",
                        foreground, &status, nullptr),
                    aven_core_dispose_string);
      if (status != expected)
        std::fprintf(stderr,
                     "Renderer adoption foreground=%d status=%d expected=%d\n",
                     foreground, status, expected);
      Check(status == expected &&
            bool(result) == (expected == AVEN_WORKSPACE_OK));
      return result ? std::string(result.get()) : std::string();
    };
    Check(adopt(requester, background, profile.c_str(), "about:blank", 0,
                AVEN_WORKSPACE_OK) == background);
    Check(rows(nullptr).selection == original.selection &&
          rows(child.get()).selection == original.selection &&
          rows(sibling.get()).selection == original.selection);
    Check(rows(requester).tabs.at(background).profile == profile &&
          rows(requester).tabs.at(background).address == "about:blank");
    int32_t metadata_status = -1;
    String metadata(
        aven_core_regular_window_apply(
            child.get(), AVEN_WORKSPACE_UPDATE_TAB, background, "",
            "Renderer metadata", profile.c_str(), &metadata_status, nullptr),
        aven_core_dispose_string);
    Check(metadata_status == AVEN_WORKSPACE_OK && !metadata &&
          read(path).find("Renderer metadata") != std::string::npos &&
          read(path).find("customTitle") == std::string::npos &&
          rows(requester).tabs.at(background).address == "about:blank");
    const auto before = read(path);
    adopt(requester, background, profile.c_str(), "https://duplicate.test", 1,
          AVEN_WORKSPACE_UNSUPPORTED);
    adopt(reinterpret_cast<AvenCoreRegularWindowHandle>(uintptr_t{1}),
          foreground, profile.c_str(), "about:blank", 1,
          AVEN_WORKSPACE_INVALID);
    adopt(requester, foreground, "00000000-0000-4000-8000-000000000001",
          "about:blank", 1, AVEN_WORKSPACE_INVALID);
    adopt(requester, foreground, profile.c_str(), "\xFF", 1,
          AVEN_WORKSPACE_INVALID);
    adopt(requester, foreground, profile.c_str(), "about:blank", 2,
          AVEN_WORKSPACE_INVALID);
    Check(read(path) == before);
    const auto foreign_path = (root / "Foreign.json").string();
    Owner foreign(
        aven_core_workspace_open(foreign_path.c_str(), nullptr, nullptr),
        aven_core_workspace_close);
    Child foreign_child(aven_core_regular_window_open(foreign.get(), nullptr),
                        aven_core_regular_window_close);
    Check(foreign && foreign_child);
    adopt(foreign_child.get(), foreground, profile.c_str(), "about:blank", 1,
          AVEN_WORKSPACE_INVALID);
    Child retiring(aven_core_regular_window_open(owner.get(), nullptr),
                   aven_core_regular_window_close);
    auto* retired = retiring.release();
    aven_core_regular_window_close(retired);
    adopt(retired, foreground, profile.c_str(), "about:blank", 1,
          AVEN_WORKSPACE_INVALID);
    int32_t lease_status = -1;
    String lease(
        aven_core_regular_window_begin_tab_close(
            child.get(), source.c_str(), "00000000-0000-4000-8000-000000000079",
            &lease_status, nullptr),
        aven_core_dispose_string);
    Check(lease && lease_status == AVEN_WORKSPACE_OK);
    adopt(requester, foreground, profile.c_str(), "about:blank", 1,
          AVEN_WORKSPACE_BUSY);
    Check(aven_core_regular_window_finish_tab_close(
              child.get(), source.c_str(),
              "00000000-0000-4000-8000-000000000079", lease.get(), 0,
              nullptr) == AVEN_WORKSPACE_OK);
    const auto adoption_before = read(path);
    const auto adoption_primary = rows(nullptr),
               adoption_child = rows(child.get()),
               adoption_sibling = rows(sibling.get());
    const auto adoption_backup = root / "AdoptionBackup.json";
    std::filesystem::rename(path, adoption_backup);
    Check(std::filesystem::create_directory(path));
    adopt(requester, foreground, profile.c_str(), "about:blank", 1,
          AVEN_WORKSPACE_INVALID);
    Check(read(adoption_backup) == adoption_before &&
          rows(nullptr) == adoption_primary &&
          rows(child.get()) == adoption_child &&
          rows(sibling.get()) == adoption_sibling);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(adoption_backup, path);
    Check(adopt(requester, foreground, profile.c_str(),
                "https://EXAMPLE.com:443", 1, AVEN_WORKSPACE_OK) == foreground);
    Check(rows(requester).selection.at(space) == foreground &&
          rows(requester).tabs.at(foreground).address ==
              "https://EXAMPLE.com:443");
    Check(rows(primary ? child.get() : nullptr).selection.at(space) == source &&
          rows(sibling.get()).selection.at(space) == source);

    const auto assigned =
        apply(AVEN_WORKSPACE_ADD_PROFILE, nullptr, "Assigned");
    Check(aven_core_workspace_set_website_profile(owner.get(), "assigned.test",
                                                  assigned.c_str(), nullptr) ==
          AVEN_WORKSPACE_OK);
    // All owners remember this live row; replacement must update those exact
    // IDs.
    apply(AVEN_WORKSPACE_SELECT_TAB, background, nullptr);
    for (auto* window : {child.get(), sibling.get()})
      Check(aven_core_regular_window_select(window, AVEN_WORKSPACE_SELECT_TAB,
                                            background,
                                            nullptr) == AVEN_WORKSPACE_OK);
    const auto other = apply(AVEN_WORKSPACE_ADD_SPACE, nullptr, "Other");
    if (!primary)
      Check(aven_core_regular_window_select(
                requester, AVEN_WORKSPACE_SELECT_SPACE, other.c_str(),
                nullptr) == AVEN_WORKSPACE_OK);
    const auto replace = [&](const char* source_url, int32_t expected) {
      int32_t status = -1;
      String result(
          aven_core_workspace_replace_renderer_tab_for_profile_in_window(
              owner.get(), requester, background, space.c_str(),
              profile.c_str(), source_url, "https://assigned.test/target",
              &status, nullptr),
          aven_core_dispose_string);
      Check((expected < 0 ? status != AVEN_WORKSPACE_OK : status == expected) &&
            bool(result) == (expected == AVEN_WORKSPACE_OK));
      return result ? std::string(result.get()) : std::string();
    };
    const auto baseline = read(path);
    const auto primary_before = rows(nullptr), child_before = rows(child.get()),
               sibling_before = rows(sibling.get());
    replace("https://stale.test/", AVEN_WORKSPACE_INVALID);
    Check(read(path) == baseline);
    const auto backup = root / "Backup.json";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    replace("about:blank", -1);
    Check(read(backup) == baseline && rows(nullptr) == primary_before &&
          rows(child.get()) == child_before &&
          rows(sibling.get()) == sibling_before);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    const auto replacement = replace("about:blank", AVEN_WORKSPACE_OK);
    const auto result = rows(requester);
    Check(replacement != background && !result.tabs.contains(background) &&
          result.tabs.at(replacement).profile == assigned &&
          result.tabs.at(replacement).pending && result.active == other);
    Check(rows(sibling.get()).selection.at(space) == replacement &&
          rows(child.get()).selection.at(space) == replacement);
    replace("about:blank", AVEN_WORKSPACE_INVALID);
    // A failed/stale ACK never permits another document request in the host.
    Check(aven_core_workspace_acknowledge_profile_replacement(
              owner.get(), requester, replacement.c_str(), space.c_str(),
              assigned.c_str(), "https://assigned.test/stale",
              "https://assigned.test/target", "Target",
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_acknowledge_profile_replacement(
              owner.get(), requester, replacement.c_str(), space.c_str(),
              assigned.c_str(), "https://assigned.test/target",
              "https://assigned.test/target", "Target",
              nullptr) == AVEN_WORKSPACE_OK);
    Check(!rows(requester).tabs.at(replacement).pending);
  }
  std::filesystem::remove_all(root);
}

void CheckScopedSplitPolicy() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  using Command = std::unique_ptr<void, decltype(&aven_core_command_close)>;
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-split-policy-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  {
    const auto path = root / "Workspace.json";
    Owner owner(
        aven_core_workspace_open(path.string().c_str(), nullptr, nullptr),
        aven_core_workspace_close);
    Check(!!owner);
    struct SplitKeys {
      int count = 0;
    } split_keys;
    aven_core_workspace_visit_split_shortcuts(
        owner.get(), &split_keys,
        [](void* context, int32_t action, const char* key, uint64_t modifiers) {
          auto& keys = *static_cast<SplitKeys*>(context);
          Check(action == 0 || action == 6);
          Check(std::string(key) == (action == 0 ? "=" : "-"));
          Check(modifiers == ((uint64_t{1} << 17) | (uint64_t{1} << 18)));
          ++keys.count;
        });
    Check(split_keys.count == 2);
    const auto apply = [&](int32_t action, const std::string& id,
                           const std::string& value) {
      int32_t status = -1;
      String result(
          aven_core_workspace_apply(owner.get(), action, id.c_str(),
                                    value.c_str(), "", &status, nullptr),
          aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
      return result ? std::string(result.get()) : std::string();
    };
    struct Rows {
      std::string space, selected, profile;
      std::map<std::string, std::string> profiles;
    };
    const auto rows = [&](AvenCoreRegularWindowHandle child) {
      Rows result;
      const auto visitor = +[](void* data, int32_t kind, const char* id,
                               const char*, const char* profile, const char*,
                               const char*, const char*, uint32_t flags) {
        auto& result = *static_cast<Rows*>(data);
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED)) {
          result.space = id;
          result.profile = profile;
        }
        if (kind == AVEN_WORKSPACE_TAB || kind == AVEN_WORKSPACE_PIN ||
            kind == AVEN_WORKSPACE_ESSENTIAL ||
            kind == AVEN_WORKSPACE_FOLDER_TAB) {
          result.profiles[id] = profile;
          if (flags & AVEN_WORKSPACE_SELECTED)
            result.selected = id;
        }
      };
      if (child)
        aven_core_regular_window_visit(child, &result, visitor);
      else
        aven_core_workspace_visit(owner.get(), &result, visitor);
      return result;
    };
    std::vector<std::string> ids;
    for (int index = 0; index < 5; ++index)
      ids.push_back(apply(AVEN_WORKSPACE_ADD_TAB, "",
                          "https://tab" + std::to_string(index) + ".test/"));
    apply(AVEN_WORKSPACE_SELECT_TAB, ids[0], "");
    const auto initial = rows(nullptr);
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Check(!!child);
    Check(aven_core_regular_window_select(
              child.get(), AVEN_WORKSPACE_SELECT_TAB, ids[0].c_str(),
              nullptr) == AVEN_WORKSPACE_OK);
    const auto operation =
        [&](AvenCoreRegularWindowHandle request, int32_t phase, int32_t action,
            const std::string& target, const char* layout, uint64_t& global,
            uint64_t& local, int32_t expected = AVEN_WORKSPACE_OK) {
          auto current = rows(request);
          int32_t status = -1;
          char* error = nullptr;
          String result(
              aven_core_workspace_split_in_window(
                  owner.get(), request, phase, action, current.space.c_str(),
                  current.selected.c_str(), target.c_str(), layout, &global,
                  &local, &status, &error),
              aven_core_dispose_string);
          String message(error, aven_core_dispose_string);
          Check(status == expected &&
                (expected == AVEN_WORKSPACE_OK ? !message : !!message));
          if (phase == AVEN_SPLIT_VALIDATE || expected != AVEN_WORKSPACE_OK)
            Check(!result);
          return result ? std::string(result.get()) : std::string();
        };
    struct Groups {
      std::string id;
      std::vector<std::string> panes;
      std::string selected;
    };
    const auto groups = [&](AvenCoreRegularWindowHandle request) {
      Groups result;
      const auto visitor =
          +[](void* data, const char* group, const char*, int32_t,
              const char* selected, const char* pane, int32_t) {
            if (!*selected)
              return;
            auto& result = *static_cast<Groups*>(data);
            result.id = group;
            result.panes.emplace_back(pane);
            result.selected = selected;
          };
      if (request)
        aven_core_regular_window_visit_splits(request, &result, visitor);
      else
        aven_core_workspace_visit_splits(owner.get(), &result, visitor);
      return result;
    };
    const auto read = [](const std::filesystem::path& file) {
      std::ifstream stream(file, std::ios::binary);
      return std::string(std::istreambuf_iterator<char>(stream), {});
    };
    uint64_t global = 0, local = 0;
    const auto before = read(path);
    operation(child.get(), AVEN_SPLIT_VALIDATE, AVEN_SPLIT_OPEN, ids[0], "",
              global, local);
    Check(read(path) == before && groups(child.get()).panes.empty());
    const auto copy = operation(child.get(), AVEN_SPLIT_COMMIT, AVEN_SPLIT_OPEN,
                                ids[0], "", global, local);
    Check(!copy.empty() && copy != ids[0] &&
          groups(child.get()).panes ==
              std::vector<std::string>({ids[0], copy}));
    Check(rows(child.get()).selected == ids[0] &&
          rows(nullptr).selected == initial.selected);
    for (const auto& target : {ids[1], ids[2]}) {
      operation(child.get(), AVEN_SPLIT_VALIDATE, AVEN_SPLIT_OPEN, target, "",
                global, local);
      Check(operation(child.get(), AVEN_SPLIT_COMMIT, AVEN_SPLIT_OPEN, target,
                      "", global, local) == target);
    }
    Check(groups(child.get()).panes.size() == 4 &&
          rows(child.get()).selected == ids[2]);
    operation(child.get(), AVEN_SPLIT_VALIDATE, AVEN_SPLIT_OPEN, ids[3], "",
              global, local, AVEN_WORKSPACE_UNSUPPORTED);
    Check(!aven_core_command_open_split_in_window(owner.get(), child.get()));
    const auto group = groups(child.get()).id;
    operation(child.get(), AVEN_SPLIT_VALIDATE, AVEN_SPLIT_ROTATE, group, "",
              global, local);
    const auto selected = rows(child.get()).selected;
    operation(child.get(), AVEN_SPLIT_COMMIT, AVEN_SPLIT_ROTATE, group, "",
              global, local);
    Check(rows(child.get()).selected == selected &&
          rows(nullptr).selected == initial.selected);
    operation(child.get(), AVEN_SPLIT_VALIDATE, AVEN_SPLIT_DETACH, ids[2], "",
              global, local);
    operation(child.get(), AVEN_SPLIT_COMMIT, AVEN_SPLIT_DETACH, ids[2], "",
              global, local);
    Check(groups(child.get()).panes.size() == 3);
    Command canceled(
        aven_core_command_open_split_in_window(owner.get(), child.get()),
        aven_core_command_close);
    Check(!!canceled);
    const auto saved = read(path);
    aven_core_command_set_query(canceled.get(), "https://unused.test/");
    canceled.reset();
    Check(read(path) == saved);
    operation(child.get(), AVEN_SPLIT_VALIDATE, AVEN_SPLIT_SET_LAYOUT, group,
              "topRow", global, local);
    const auto backup = root / "Backup.json";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    operation(child.get(), AVEN_SPLIT_COMMIT, AVEN_SPLIT_SET_LAYOUT, group,
              "topRow", global, local, AVEN_WORKSPACE_INVALID);
    Check(read(backup) == saved && groups(child.get()).panes.size() == 3);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    operation(child.get(), AVEN_SPLIT_COMMIT, AVEN_SPLIT_SET_LAYOUT, group,
              "topRow", global, local);
    operation(child.get(), AVEN_SPLIT_VALIDATE, AVEN_SPLIT_DISSOLVE, group, "",
              global, local);
    operation(child.get(), AVEN_SPLIT_COMMIT, AVEN_SPLIT_DISSOLVE, group, "",
              global, local);
    Check(groups(child.get()).panes.empty());
    const auto assigned = apply(AVEN_WORKSPACE_ADD_PROFILE, "", "Assigned");
    Check(aven_core_workspace_set_website_profile(owner.get(), "assigned.test",
                                                  assigned.c_str(), nullptr) ==
          AVEN_WORKSPACE_OK);
    for (auto request :
         {static_cast<AvenCoreRegularWindowHandle>(nullptr), child.get()}) {
      const auto source = request ? ids[4] : ids[0];
      if (request)
        Check(aven_core_regular_window_select(
                  request, AVEN_WORKSPACE_SELECT_TAB, source.c_str(),
                  nullptr) == AVEN_WORKSPACE_OK);
      else
        apply(AVEN_WORKSPACE_SELECT_TAB, source, "");
      Command command(
          aven_core_command_open_split_in_window(owner.get(), request),
          aven_core_command_close);
      Check(!!command);
      aven_core_command_set_query(command.get(),
                                  "https://assigned.test/new-pane");
      aven_core_command_visit(
          command.get(), nullptr,
          +[](void*, int32_t, const char*, const char*, const char*,
              const char*, int32_t, int32_t) {});
      struct PreparedSplitDestination {
        int calls = 0;
        std::string profile;
      } prepared;
      const auto before_prepare = read(path);
      Check(
          aven_core_command_prepare_split_submission(
              command.get(), 0, 0, &prepared,
              [](void* context, int32_t kind, const char* value,
                 const char* url, const char* profile, uint64_t rows, uint64_t,
                 const char* query, const char* provider) {
                auto& result = *static_cast<PreparedSplitDestination*>(context);
                ++result.calls;
                result.profile = profile;
                Check(kind == AVEN_COMMAND_NAVIGATE && rows > 0);
                Check(std::string(value) == "https://assigned.test/new-pane");
                Check(std::string(url) == value && std::string(query) == value);
                Check(std::string(provider).empty());
              }) == 1);
      Check(prepared.calls == 1 && prepared.profile == assigned);
      Check(read(path) == before_prepare && rows(request).selected == source);
      int32_t kind = -1;
      String created(aven_core_command_submit_split(command.get(), 0, 0, &kind),
                     aven_core_dispose_string);
      Check(kind == AVEN_SPLIT_COMMAND_COMMITTED && created &&
            rows(request).profiles.at(created.get()) == assigned);
    }
    Child emptyChild(aven_core_regular_window_open(owner.get(), nullptr),
                     aven_core_regular_window_close);
    Check(!!emptyChild && rows(emptyChild.get()).selected.empty());
    const auto emptyBefore = read(path);
    const auto emptySpace = rows(emptyChild.get()).space;
    for (int32_t phase : {AVEN_SPLIT_VALIDATE, AVEN_SPLIT_COMMIT}) {
      int32_t emptyStatus = -1;
      String result(aven_core_workspace_split_in_window(
                        owner.get(), emptyChild.get(), phase, AVEN_SPLIT_OPEN,
                        emptySpace.c_str(), nullptr, ids[3].c_str(), nullptr,
                        &global, &local, &emptyStatus, nullptr),
                    aven_core_dispose_string);
      Check(emptyStatus == AVEN_WORKSPACE_OK);
      if (phase == AVEN_SPLIT_VALIDATE)
        Check(!result && read(path) == emptyBefore &&
              rows(emptyChild.get()).selected.empty());
      else
        Check(result && std::string(result.get()) != ids[3] &&
              groups(emptyChild.get()).panes.size() == 2 &&
              rows(emptyChild.get()).selected == ids[3]);
    }
    Owner foreign(
        aven_core_workspace_open((root / "Foreign.json").string().c_str(),
                                 nullptr, nullptr),
        aven_core_workspace_close);
    Check(!!foreign &&
          !aven_core_command_open_split_in_window(foreign.get(), child.get()));
    int32_t status = -1;
    String invalid(aven_core_workspace_split_in_window(
                       foreign.get(), child.get(), AVEN_SPLIT_VALIDATE,
                       AVEN_SPLIT_OPEN, initial.space.c_str(), ids[0].c_str(),
                       ids[1].c_str(), "", &global, &local, &status, nullptr),
                   aven_core_dispose_string);
    Check(!invalid && status == AVEN_WORKSPACE_INVALID);
  }
  std::filesystem::remove_all(root);
}

void CheckTransientGlancePromotion() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  constexpr char profile[] = "51000000-0000-0000-0000-000000000001";
  constexpr char other_profile[] = "51000000-0000-0000-0000-000000000002";
  constexpr char home[] = "51000000-0000-0000-0000-000000000003";
  constexpr char work[] = "51000000-0000-0000-0000-000000000004";
  constexpr char first[] = "51000000-0000-0000-0000-000000000005";
  constexpr char second[] = "51000000-0000-0000-0000-000000000006";
  constexpr char page[] = "51000000-0000-0000-0000-000000000007";
  constexpr char wrong[] = "51000000-0000-0000-0000-000000000008";
  constexpr char address[] = "https://bound.test/live";
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-glance-promotion-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const auto& path) {
    std::ifstream stream(path);
    return std::string(std::istreambuf_iterator<char>(stream), {});
  };
  for (const bool in_child : {false, true}) {
    const auto path = root / (in_child ? "Child.json" : "Primary.json");
    std::ofstream(path) << R"json({"version":1,
      "profiles":[{"id":"51000000-0000-0000-0000-000000000001","name":"Personal"},
        {"id":"51000000-0000-0000-0000-000000000002","name":"Work"}],
      "spaces":[{"id":"51000000-0000-0000-0000-000000000003","name":"Home","symbol":"house.fill",
        "profileID":"51000000-0000-0000-0000-000000000001",
        "selectedTabID":"51000000-0000-0000-0000-000000000005","tabs":[
          {"id":"51000000-0000-0000-0000-000000000005","url":"https://source.test/first","title":"First","pinned":false},
          {"id":"51000000-0000-0000-0000-000000000006","url":"https://source.test/second","title":"Second","pinned":false}]},
        {"id":"51000000-0000-0000-0000-000000000004","name":"Work","symbol":"briefcase.fill",
         "profileID":"51000000-0000-0000-0000-000000000002","tabs":[]}],
      "selectedSpaceID":"51000000-0000-0000-0000-000000000003",
      "websiteProfiles":{"bound.test":"51000000-0000-0000-0000-000000000001"}})json";
    const auto raw_path = path.u8string();
    Owner owner(
        aven_core_workspace_open(
            reinterpret_cast<const char*>(raw_path.c_str()), nullptr, nullptr),
        aven_core_workspace_close);
    Check(!!owner);
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(!!child && !!sibling);
    Check(aven_core_regular_window_select(child.get(),
                                          AVEN_WORKSPACE_SELECT_TAB, second,
                                          nullptr) == AVEN_WORKSPACE_OK);
    Check(aven_core_regular_window_select(sibling.get(),
                                          AVEN_WORKSPACE_SELECT_TAB, first,
                                          nullptr) == AVEN_WORKSPACE_OK);
    const auto source = in_child ? child.get() : nullptr;
    const auto rows = [&](AvenCoreRegularWindowHandle window) {
      std::vector<std::string> result;
      const auto visitor = [](void* opaque, int32_t kind, const char* id,
                              const char* container, const char* context,
                              const char* title, const char* url,
                              const char* icon, uint32_t flags) {
        auto& output = *static_cast<std::vector<std::string>*>(opaque);
        output.push_back(std::to_string(kind) + "|" + id + "|" + container +
                         "|" + context + "|" + title + "|" + url + "|" + icon +
                         "|" + std::to_string(flags));
      };
      if (window)
        aven_core_regular_window_visit(window, &result, visitor);
      else
        aven_core_workspace_visit(owner.get(), &result, visitor);
      return result;
    };
    const auto snapshots = [&] {
      return std::vector{rows(nullptr), rows(child.get()), rows(sibling.get())};
    };
    String glance(
        aven_core_workspace_begin_glance(owner.get(), source, profile, page),
        aven_core_dispose_string);
    Check(!!glance);
    String duplicate(
        aven_core_workspace_begin_glance(owner.get(), source, profile, wrong),
        aven_core_dispose_string);
    Check(!duplicate);

    const auto before = snapshots();
    const auto saved = read(path);
    struct Prepared {
      std::string url;
      uint64_t global = 999, local = 999, navigation = 999;
      int32_t status = -1;
    };
    const auto prepare = [&](AvenCoreRegularWindowHandle request,
                             const char* destination = nullptr,
                             const char* actual = nullptr,
                             const char* instance = nullptr) {
      destination = destination ? destination : work;
      actual = actual ? actual : profile;
      instance = instance ? instance : page;
      Prepared result;
      char* error = nullptr;
      String url(aven_core_workspace_prepare_glance_promotion(
                     owner.get(), request, glance.get(), instance, actual,
                     destination, &result.global, &result.local,
                     &result.navigation, &result.status, &error),
                 aven_core_dispose_string);
      String message(error, aven_core_dispose_string);
      if (url) {
        Check(result.status == AVEN_WORKSPACE_OK && !message);
        result.url = url.get();
      } else {
        Check(result.status != AVEN_WORKSPACE_OK && !!message);
        Check(!result.global && !result.local && !result.navigation);
      }
      return result;
    };
    const auto commit =
        [&](const Prepared& prepared, AvenCoreRegularWindowHandle request,
            const char* destination = nullptr, const char* actual = nullptr,
            const char* instance = nullptr,
            int32_t expected = AVEN_WORKSPACE_INVALID) {
          destination = destination ? destination : work;
          actual = actual ? actual : profile;
          instance = instance ? instance : page;
          int32_t status = -1;
          char* error = nullptr;
          String tab(aven_core_workspace_commit_glance_promotion(
                         owner.get(), request, glance.get(), instance, actual,
                         destination, prepared.url.c_str(), prepared.global,
                         prepared.local, prepared.navigation, &status, &error),
                     aven_core_dispose_string);
          String message(error, aven_core_dispose_string);
          Check(status == expected);
          Check(!!tab == (expected == AVEN_WORKSPACE_OK));
          Check(!!message == (expected != AVEN_WORKSPACE_OK));
          return tab ? std::string(tab.get()) : std::string();
        };
    const auto update = [&](int32_t ready, const char* url = nullptr,
                            const char* title = "Live Glance") {
      return aven_core_workspace_update_glance_page(
          owner.get(), glance.get(), page, profile,
          ready ? (url ? url : address) : nullptr, ready ? title : nullptr,
          ready);
    };
    Check(prepare(source).url.empty());  // A blank Glance is not a live tab.
    Check(update(1) == AVEN_WORKSPACE_OK);
    auto prepared = prepare(source);
    Check(prepared.url == address && prepared.navigation == 1);
    Check(prepare(source).navigation == prepared.navigation);
    Check(snapshots() == before && read(path) == saved);
    Check(prepare(source, home, other_profile).url.empty());
    Check(prepare(source, work, profile, wrong).url.empty());
    Check(prepare(in_child ? nullptr : child.get()).url.empty());
    Check(prepare(reinterpret_cast<AvenCoreRegularWindowHandle>(0x42))
              .url.empty());
    const auto foreign_path =
        (root / (in_child ? "ForeignChild.json" : "ForeignPrimary.json"))
            .u8string();
    Owner foreign(aven_core_workspace_open(
                      reinterpret_cast<const char*>(foreign_path.c_str()),
                      nullptr, nullptr),
                  aven_core_workspace_close);
    Check(!!foreign);
    Child foreign_child(aven_core_regular_window_open(foreign.get(), nullptr),
                        aven_core_regular_window_close);
    Check(!!foreign_child && prepare(foreign_child.get()).url.empty());
    Check(update(2) == AVEN_WORKSPACE_INVALID);
    Check(update(1, "https://name:secret@bound.test/", "No") ==
          AVEN_WORKSPACE_INVALID);
    Check(update(1, address, "\xff") == AVEN_WORKSPACE_INVALID);
    Check(update(1, "https://unassigned.test/", "Other") == AVEN_WORKSPACE_OK);
    Check(prepare(source).status == AVEN_WORKSPACE_UNSUPPORTED);
    Check(update(1) == AVEN_WORKSPACE_OK);
    prepared = prepare(source);
    Check(
        update(1) ==
        AVEN_WORKSPACE_OK);  // Same URL/document observation still invalidates.
    commit(prepared, source);
    prepared = prepare(source);
    Check(update(0) == AVEN_WORKSPACE_OK);
    commit(prepared, source);
    Check(prepare(source).url.empty());
    Check(update(1) == AVEN_WORKSPACE_OK);
    prepared = prepare(source);
    auto high = prepared;
    high.navigation += uint64_t{1} << 32;
    commit(high, source);
    high = prepared;
    high.global += uint64_t{1} << 32;
    commit(high, source);
    high = prepared;
    high.local += uint64_t{1} << 32;
    commit(high, source);
    auto wrong_url = prepared;
    wrong_url.url += "#changed";
    commit(wrong_url, source);
    commit(prepared, source, work, other_profile);
    commit(prepared, source, work, profile, wrong);
    commit(prepared, sibling.get());
    String close(aven_core_workspace_request_glance_close(owner.get(),
                                                          glance.get(), page),
                 aven_core_dispose_string);
    Check(!!close && prepare(source).url.empty());
    Check(update(1) == AVEN_WORKSPACE_INVALID);
    commit(prepared, source);
    Check(aven_core_workspace_finish_glance_close(owner.get(), glance.get(),
                                                  page, close.get(), 0) == 1);
    commit(prepared,
           source);  // A completed veto cannot revive an old preparation.
    prepared = prepare(source);
    struct Reentry {
      void* owner;
      AvenCoreRegularWindowHandle source;
      const char* glance;
      const char* page;
      const char* profile;
      const char* space;
      const Prepared* prepared;
      bool entered = false;
    } reentry{owner.get(), source, glance.get(), page,
              profile,     work,   &prepared};
    aven_core_workspace_visit(
        owner.get(), &reentry,
        [](void* opaque, int32_t, const char*, const char*, const char*,
           const char*, const char*, const char*, uint32_t) {
          auto& data = *static_cast<Reentry*>(opaque);
          if (std::exchange(data.entered, true))
            return;
          Check(aven_core_workspace_update_glance_page(
                    data.owner, data.glance, data.page, data.profile, nullptr,
                    nullptr, 0) == AVEN_WORKSPACE_INVALID);
          uint64_t global = 9, local = 9, navigation = 9;
          int32_t status = -1;
          String url(
              aven_core_workspace_prepare_glance_promotion(
                  data.owner, data.source, data.glance, data.page, data.profile,
                  data.space, &global, &local, &navigation, &status, nullptr),
              aven_core_dispose_string);
          Check(!url && status == AVEN_WORKSPACE_INVALID && !global && !local &&
                !navigation);
          const auto& prepared = *data.prepared;
          String tab(
              aven_core_workspace_commit_glance_promotion(
                  data.owner, data.source, data.glance, data.page, data.profile,
                  data.space, prepared.url.c_str(), prepared.global,
                  prepared.local, prepared.navigation, &status, nullptr),
              aven_core_dispose_string);
          Check(!tab && status == AVEN_WORKSPACE_INVALID);
        });
    Check(reentry.entered && prepare(source).navigation == prepared.navigation);
    Check(snapshots() == before && read(path) == saved);
    Check(aven_core_workspace_set_website_profile(owner.get(), "bound.test",
                                                  other_profile, nullptr) ==
          AVEN_WORKSPACE_OK);
    commit(prepared, source);
    Check(prepare(source).status == AVEN_WORKSPACE_UNSUPPORTED);
    Check(aven_core_workspace_set_website_profile(owner.get(), "bound.test",
                                                  profile, nullptr) ==
          AVEN_WORKSPACE_OK);
    prepared = prepare(source);
    const auto old_selection = in_child ? second : first;
    const auto changed_selection = in_child ? first : second;
    if (source) {
      Check(aven_core_regular_window_select(source, AVEN_WORKSPACE_SELECT_TAB,
                                            changed_selection,
                                            nullptr) == AVEN_WORKSPACE_OK);
    } else {
      int32_t status = -1;
      String changed(aven_core_workspace_apply(
                         owner.get(), AVEN_WORKSPACE_SELECT_TAB,
                         changed_selection, nullptr, nullptr, &status, nullptr),
                     aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
    }
    commit(prepared, source);
    if (source) {
      Check(aven_core_regular_window_select(source, AVEN_WORKSPACE_SELECT_TAB,
                                            old_selection,
                                            nullptr) == AVEN_WORKSPACE_OK);
    } else {
      int32_t status = -1;
      String changed(aven_core_workspace_apply(
                         owner.get(), AVEN_WORKSPACE_SELECT_TAB, old_selection,
                         nullptr, nullptr, &status, nullptr),
                     aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
    }
    prepared = prepare(source);
    const auto stable = snapshots();
    const auto stable_file = read(path);
    const auto backup = path.string() + ".saved";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    commit(prepared, source);
    Check(snapshots() == stable && read(backup) == stable_file);
    Check(prepare(source).navigation == prepared.navigation);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    Check(commit(prepared, source, work, profile, page, AVEN_WORKSPACE_OK) ==
          glance.get());
    const auto committed = read(path);
    const auto after = snapshots();
    for (size_t index = 0; index < after.size(); ++index) {
      bool selected = false;
      size_t occurrences = 0;
      for (const auto& row : after[index]) {
        const auto needle = "|" + std::string(glance.get()) + "|" + work + "|" +
                            profile + "|Live Glance|" + address + "|";
        if (row.starts_with(std::to_string(AVEN_WORKSPACE_TAB) + "|") &&
            row.find(needle) != std::string::npos) {
          ++occurrences;
          selected = std::stoul(row.substr(row.rfind('|') + 1)) &
                     AVEN_WORKSPACE_SELECTED;
        }
      }
      Check(occurrences == 1 && selected == (index == (in_child ? 1u : 0u)));
      for (const auto& original : stable[index]) {
        if (original.starts_with(std::to_string(AVEN_WORKSPACE_TAB) + "|"))
          Check(std::find(after[index].begin(), after[index].end(), original) !=
                after[index].end());
      }
      if (index != (in_child ? 1u : 0u)) {
        Check(after[index].size() == stable[index].size() + 1);
        for (const auto& original : stable[index])
          Check(std::find(after[index].begin(), after[index].end(), original) !=
                after[index].end());
      }
    }
    Check(aven_core_workspace_check_glance_navigation(owner.get(), glance.get(),
                                                      page, profile, address) ==
          AVEN_NAVIGATION_PROFILE_INVALID);
    Check(update(1) == AVEN_WORKSPACE_INVALID);
    commit(prepared, source);
    Check(read(path) == committed && snapshots() == after);
    Check(!aven_core_workspace_discard_glance(owner.get(), glance.get(), page));
    // The owner can open a fresh generation after its promoted transient
    // retires.
    if (source)
      Check(aven_core_regular_window_select(source, AVEN_WORKSPACE_SELECT_SPACE,
                                            home,
                                            nullptr) == AVEN_WORKSPACE_OK);
    else {
      int32_t status = -1;
      String selected(
          aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_SELECT_SPACE,
                                    home, nullptr, nullptr, &status, nullptr),
          aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
    }
    String recycled(
        aven_core_workspace_begin_glance(owner.get(), source, profile, page),
        aven_core_dispose_string);
    Check(!recycled);
    String fresh(
        aven_core_workspace_begin_glance(owner.get(), source, profile, wrong),
        aven_core_dispose_string);
    Check(!!fresh &&
          aven_core_workspace_discard_glance(owner.get(), fresh.get(), wrong));
    Child doomed(aven_core_regular_window_open(owner.get(), nullptr),
                 aven_core_regular_window_close);
    Check(!!doomed && aven_core_regular_window_select(
                          doomed.get(), AVEN_WORKSPACE_SELECT_SPACE, home,
                          nullptr) == AVEN_WORKSPACE_OK);
    constexpr char detached_page[] = "51000000-0000-0000-0000-000000000009";
    String detached(aven_core_workspace_begin_glance(owner.get(), doomed.get(),
                                                     profile, detached_page),
                    aven_core_dispose_string);
    Check(!!detached && aven_core_workspace_update_glance_page(
                            owner.get(), detached.get(), detached_page, profile,
                            address, "Detached", 1) == AVEN_WORKSPACE_OK);
    uint64_t global = 0, local = 0, navigation = 0;
    int32_t status = -1;
    String ready(
        aven_core_workspace_prepare_glance_promotion(
            owner.get(), doomed.get(), detached.get(), detached_page, profile,
            work, &global, &local, &navigation, &status, nullptr),
        aven_core_dispose_string);
    Check(!!ready && status == AVEN_WORKSPACE_OK);
    const auto retired = doomed.get();
    doomed.reset();
    const auto terminal_before = read(path);
    String refused(
        aven_core_workspace_commit_glance_promotion(
            owner.get(), retired, detached.get(), detached_page, profile, work,
            ready.get(), global, local, navigation, &status, nullptr),
        aven_core_dispose_string);
    Check(!refused && status == AVEN_WORKSPACE_INVALID &&
          read(path) == terminal_before);
    Check(aven_core_workspace_update_glance_page(
              owner.get(), detached.get(), detached_page, profile, nullptr,
              nullptr, 0) == AVEN_WORKSPACE_INVALID);
    String terminal(aven_core_workspace_request_glance_close(
                        owner.get(), detached.get(), detached_page),
                    aven_core_dispose_string);
    Check(!!terminal &&
          aven_core_workspace_finish_glance_close(
              owner.get(), detached.get(), detached_page, terminal.get(), 1));
  }
  Check(std::filesystem::remove_all(root) > 0);
}

void CheckIndependentGlanceSession() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  static constexpr char profile[] = "51000000-0000-0000-0000-000000000001";
  static constexpr char other_profile[] =
      "51000000-0000-0000-0000-000000000002";
  static constexpr char home[] = "51000000-0000-0000-0000-000000000003";
  static constexpr char work[] = "51000000-0000-0000-0000-000000000004";
  static constexpr char first[] = "51000000-0000-0000-0000-000000000005";
  static constexpr char second[] = "51000000-0000-0000-0000-000000000006";
  static constexpr char page[] = "51000000-0000-0000-0000-000000000007";
  static constexpr char wrong[] = "51000000-0000-0000-0000-000000000008";
  static constexpr char address[] = "https://bound.test/live";
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-independent-glance-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const auto& path) {
    std::ifstream stream(path);
    return std::string(std::istreambuf_iterator<char>(stream), {});
  };
  for (const bool in_child : {false, true}) {
    const auto path = root / (in_child ? "Child.json" : "Primary.json");
    std::ofstream(path) << R"json({"version":1,
      "profiles":[{"id":"51000000-0000-0000-0000-000000000001","name":"Personal"},
        {"id":"51000000-0000-0000-0000-000000000002","name":"Work"}],
      "spaces":[{"id":"51000000-0000-0000-0000-000000000003","name":"Home","symbol":"house.fill",
        "profileID":"51000000-0000-0000-0000-000000000001",
        "selectedTabID":"51000000-0000-0000-0000-000000000005","tabs":[
          {"id":"51000000-0000-0000-0000-000000000005","url":"https://source.test/first","title":"First","pinned":false},
          {"id":"51000000-0000-0000-0000-000000000006","url":"https://source.test/second","title":"Second","pinned":false}]},
        {"id":"51000000-0000-0000-0000-000000000004","name":"Work","symbol":"briefcase.fill",
         "profileID":"51000000-0000-0000-0000-000000000002","tabs":[]}],
      "selectedSpaceID":"51000000-0000-0000-0000-000000000003",
      "websiteProfiles":{"bound.test":"51000000-0000-0000-0000-000000000001"}})json";
    const auto raw_path = path.u8string();
    Owner owner(
        aven_core_workspace_open(
            reinterpret_cast<const char*>(raw_path.c_str()), nullptr, nullptr),
        aven_core_workspace_close);
    Check(!!owner);
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(!!child && !!sibling);
    Check(aven_core_regular_window_select(child.get(),
                                          AVEN_WORKSPACE_SELECT_TAB, second,
                                          nullptr) == AVEN_WORKSPACE_OK);
    Check(aven_core_regular_window_select(sibling.get(),
                                          AVEN_WORKSPACE_SELECT_TAB, first,
                                          nullptr) == AVEN_WORKSPACE_OK);
    const auto source = child.get();
    const auto destination = in_child ? sibling.get() : nullptr;
    const auto rows = [&](AvenCoreRegularWindowHandle window) {
      std::vector<std::string> result;
      const auto visitor = [](void* opaque, int32_t kind, const char* id,
                              const char* container, const char* context,
                              const char* title, const char* url,
                              const char* icon, uint32_t flags) {
        auto& output = *static_cast<std::vector<std::string>*>(opaque);
        output.push_back(std::to_string(kind) + "|" + id + "|" + container +
                         "|" + context + "|" + title + "|" + url + "|" + icon +
                         "|" + std::to_string(flags));
      };
      if (window)
        aven_core_regular_window_visit(window, &result, visitor);
      else
        aven_core_workspace_visit(owner.get(), &result, visitor);
      return result;
    };
    const auto snapshots = [&] {
      return std::vector{rows(nullptr), rows(sibling.get())};
    };
    String forged(
        aven_core_workspace_begin_glance_session(
            owner.get(), reinterpret_cast<AvenCoreRegularWindowHandle>(0x42),
            profile, wrong),
        aven_core_dispose_string);
    Check(!forged);
    String wrong_context(aven_core_workspace_begin_glance_session(
                             owner.get(), source, other_profile, wrong),
                         aven_core_dispose_string);
    Check(!wrong_context);
    String glance(aven_core_workspace_begin_glance_session(owner.get(), source,
                                                           profile, page),
                  aven_core_dispose_string);
    Check(!!glance);
    String duplicate(aven_core_workspace_begin_glance_session(
                         owner.get(), source, profile, wrong),
                     aven_core_dispose_string);
    Check(!!duplicate);
    Check(aven_core_workspace_discard_glance(owner.get(), duplicate.get(),
                                             wrong));
    child.reset();  // The actual origin handle/session is retired.
    const auto before = snapshots();
    const auto saved = read(path);
    int32_t kind = -1;
    String resolved(aven_core_workspace_resolve_glance_input(
                        owner.get(), glance.get(), page, profile,
                        "https://bound.test/live", &kind),
                    aven_core_dispose_string);
    Check(!!resolved && kind == AVEN_CORE_PAGE);
    Check(aven_core_workspace_check_glance_navigation(owner.get(), glance.get(),
                                                      page, profile, address) ==
          AVEN_NAVIGATION_PROFILE_ALLOWED);
    const auto update = [&] {
      return aven_core_workspace_update_glance_page(
          owner.get(), glance.get(), page, profile, address, "Independent", 1);
    };
    Check(update() == AVEN_WORKSPACE_OK);
    String close(aven_core_workspace_request_glance_close(owner.get(),
                                                          glance.get(), page),
                 aven_core_dispose_string);
    Check(!!close && update() == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_finish_glance_close(owner.get(), glance.get(),
                                                  page, close.get(), 0) == 1);
    Check(update() == AVEN_WORKSPACE_OK);
    struct Prepared {
      std::string url;
      uint64_t global = 999, local = 999, navigation = 999;
    };
    const auto prepare = [&](AvenCoreRegularWindowHandle target) {
      Prepared value;
      int32_t status = -1;
      char* error = nullptr;
      String url(
          aven_core_workspace_prepare_glance_promotion(
              owner.get(), target, glance.get(), page, profile, work,
              &value.global, &value.local, &value.navigation, &status, &error),
          aven_core_dispose_string);
      String message(error, aven_core_dispose_string);
      if (url) {
        Check(status == AVEN_WORKSPACE_OK && !message);
        value.url = url.get();
      } else {
        Check(status != AVEN_WORKSPACE_OK && message && !value.global &&
              !value.local && !value.navigation);
      }
      return value;
    };
    const auto commit = [&](const Prepared& value,
                            AvenCoreRegularWindowHandle target,
                            int32_t expected = AVEN_WORKSPACE_INVALID) {
      int32_t status = -1;
      char* error = nullptr;
      String tab(aven_core_workspace_commit_glance_promotion(
                     owner.get(), target, glance.get(), page, profile, work,
                     value.url.c_str(), value.global, value.local,
                     value.navigation, &status, &error),
                 aven_core_dispose_string);
      String message(error, aven_core_dispose_string);
      Check(status == expected && !!tab == (expected == AVEN_WORKSPACE_OK) &&
            !!message == (expected != AVEN_WORKSPACE_OK));
      return tab ? std::string(tab.get()) : std::string();
    };
    Check(prepare(source).url.empty());  // No retired-origin fallback.
    Check(prepare(reinterpret_cast<AvenCoreRegularWindowHandle>(0x42))
              .url.empty());
    auto prepared = prepare(destination);
    Check(prepared.url == address && snapshots() == before &&
          read(path) == saved);
    for (const int field : {0, 1, 2}) {
      auto stale = prepared;
      (field == 0   ? stale.global
       : field == 1 ? stale.local
                    : stale.navigation) += uint64_t{1} << 32;
      commit(stale, destination);
    }
    Check(update() == AVEN_WORKSPACE_OK);
    commit(prepared, destination);
    prepared = prepare(destination);
    if (destination) {
      Check(aven_core_regular_window_select(destination,
                                            AVEN_WORKSPACE_SELECT_TAB, second,
                                            nullptr) == AVEN_WORKSPACE_OK);
    } else {
      int32_t status = -1;
      String changed(
          aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_SELECT_TAB,
                                    second, nullptr, nullptr, &status, nullptr),
          aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
    }
    commit(prepared, destination);
    Check(aven_core_workspace_set_website_profile(owner.get(), "bound.test",
                                                  other_profile, nullptr) ==
          AVEN_WORKSPACE_OK);
    Check(prepare(destination).url.empty());
    Check(aven_core_workspace_set_website_profile(owner.get(), "bound.test",
                                                  profile, nullptr) ==
          AVEN_WORKSPACE_OK);
    prepared = prepare(destination);
    struct Reentry {
      void* owner;
      const char* glance;
      AvenCoreRegularWindowHandle destination;
      const Prepared* prepared;
      bool entered = false;
      size_t recursive = 0;
    } reentry{owner.get(), glance.get(), destination, &prepared};
    aven_core_workspace_visit_glance_shortcuts(
        owner.get(), &reentry,
        [](void* opaque, int32_t, const char*, uint64_t) {
          auto& data = *static_cast<Reentry*>(opaque);
          if (std::exchange(data.entered, true))
            return;
          String denied(aven_core_workspace_begin_glance_session(
                            data.owner, nullptr, profile, wrong),
                        aven_core_dispose_string);
          Check(!denied);
          Check(aven_core_workspace_update_glance_page(
                    data.owner, data.glance, page, profile, nullptr, nullptr,
                    0) == AVEN_WORKSPACE_INVALID);
          uint64_t global = 1, local = 1, navigation = 1;
          int32_t status = -1;
          String refused(
              aven_core_workspace_prepare_glance_promotion(
                  data.owner, data.destination, data.glance, page, profile,
                  work, &global, &local, &navigation, &status, nullptr),
              aven_core_dispose_string);
          Check(!refused && !global && !local && !navigation &&
                status == AVEN_WORKSPACE_INVALID);
          const auto& value = *data.prepared;
          String tab(aven_core_workspace_commit_glance_promotion(
                         data.owner, data.destination, data.glance, page,
                         profile, work, value.url.c_str(), value.global,
                         value.local, value.navigation, &status, nullptr),
                     aven_core_dispose_string);
          Check(!tab && status == AVEN_WORKSPACE_INVALID);
          aven_core_workspace_visit_glance_shortcuts(
              data.owner, &data.recursive,
              [](void* nested, int32_t, const char*, uint64_t) {
                ++*static_cast<size_t*>(nested);
              });
        });
    Check(reentry.entered && !reentry.recursive);
    const auto stable = snapshots();
    const auto stable_file = read(path);
    const auto backup = path.string() + ".saved";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    commit(prepared, destination);
    Check(snapshots() == stable && read(backup) == stable_file);
    Check(prepare(destination).navigation == prepared.navigation);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    Check(commit(prepared, destination, AVEN_WORKSPACE_OK) == glance.get());
    const auto after = snapshots();
    for (size_t index = 0; index < after.size(); ++index) {
      size_t occurrences = 0;
      for (const auto& row : after[index]) {
        if (row.starts_with(std::to_string(AVEN_WORKSPACE_TAB) + "|" +
                            glance.get() + "|"))
          ++occurrences;
      }
      Check(occurrences == 1);
      if (index != (in_child ? 1u : 0u)) {
        std::vector<std::string> retained;
        for (const auto& row : after[index]) {
          if (row.find("|" + std::string(glance.get()) + "|") ==
              std::string::npos)
            retained.push_back(row);
        }
        Check(retained == stable[index]);
      }
    }
    const auto committed = read(path);
    commit(prepared, destination);
    Check(read(path) == committed);
    Check(aven_core_workspace_check_glance_navigation(owner.get(), glance.get(),
                                                      page, profile, address) ==
          AVEN_NAVIGATION_PROFILE_INVALID);
  }
  Check(std::filesystem::remove_all(root) > 0);
}

void CheckNewGlanceFromGlance() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  static constexpr char profile[] = "51000000-0000-0000-0000-000000000001";
  static constexpr char other_profile[] =
      "51000000-0000-0000-0000-000000000002";
  static constexpr char home[] = "51000000-0000-0000-0000-000000000003";
  static constexpr char work[] = "51000000-0000-0000-0000-000000000004";
  static constexpr char first[] = "51000000-0000-0000-0000-000000000005";
  static constexpr char second[] = "51000000-0000-0000-0000-000000000006";
  static constexpr char page[] = "51000000-0000-0000-0000-000000000007";
  static constexpr char wrong[] = "51000000-0000-0000-0000-000000000008";
  static constexpr char address[] = "https://bound.test/live";
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-glance-from-glance-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const auto& path) {
    std::ifstream stream(path);
    return std::string(std::istreambuf_iterator<char>(stream), {});
  };
  for (const bool in_child : {true}) {
    const auto path = root / (in_child ? "Child.json" : "Primary.json");
    std::ofstream(path) << R"json({"version":1,
      "profiles":[{"id":"51000000-0000-0000-0000-000000000001","name":"Personal"},
        {"id":"51000000-0000-0000-0000-000000000002","name":"Work"}],
      "spaces":[{"id":"51000000-0000-0000-0000-000000000003","name":"Home","symbol":"house.fill",
        "profileID":"51000000-0000-0000-0000-000000000001",
        "selectedTabID":"51000000-0000-0000-0000-000000000005","tabs":[
          {"id":"51000000-0000-0000-0000-000000000005","url":"https://source.test/first","title":"First","pinned":false},
          {"id":"51000000-0000-0000-0000-000000000006","url":"https://source.test/second","title":"Second","pinned":false}]},
        {"id":"51000000-0000-0000-0000-000000000004","name":"Work","symbol":"briefcase.fill",
         "profileID":"51000000-0000-0000-0000-000000000002","tabs":[]}],
      "selectedSpaceID":"51000000-0000-0000-0000-000000000003",
      "websiteProfiles":{"bound.test":"51000000-0000-0000-0000-000000000001"}})json";
    const auto raw_path = path.u8string();
    Owner owner(
        aven_core_workspace_open(
            reinterpret_cast<const char*>(raw_path.c_str()), nullptr, nullptr),
        aven_core_workspace_close);
    Check(!!owner);
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(!!child && !!sibling);
    Check(aven_core_regular_window_select(child.get(),
                                          AVEN_WORKSPACE_SELECT_TAB, second,
                                          nullptr) == AVEN_WORKSPACE_OK);
    Check(aven_core_regular_window_select(sibling.get(),
                                          AVEN_WORKSPACE_SELECT_TAB, first,
                                          nullptr) == AVEN_WORKSPACE_OK);
    const auto source = child.get();
    const auto destination = in_child ? sibling.get() : nullptr;
    const auto rows = [&](AvenCoreRegularWindowHandle window) {
      std::vector<std::string> result;
      const auto visitor = [](void* opaque, int32_t kind, const char* id,
                              const char* container, const char* context,
                              const char* title, const char* url,
                              const char* icon, uint32_t flags) {
        auto& output = *static_cast<std::vector<std::string>*>(opaque);
        output.push_back(std::to_string(kind) + "|" + id + "|" + container +
                         "|" + context + "|" + title + "|" + url + "|" + icon +
                         "|" + std::to_string(flags));
      };
      if (window)
        aven_core_regular_window_visit(window, &result, visitor);
      else
        aven_core_workspace_visit(owner.get(), &result, visitor);
      return result;
    };
    const auto snapshots = [&] {
      return std::vector{rows(nullptr), rows(sibling.get())};
    };
    static constexpr char second_page[] =
        "51000000-0000-0000-0000-000000000009";
    static constexpr char third_page[] = "51000000-0000-0000-0000-00000000000A";
    static constexpr char fourth_page[] =
        "51000000-0000-0000-0000-00000000000B";
    static constexpr char retry_page[] = "51000000-0000-0000-0000-00000000000C";
    static constexpr char visitor_page[] =
        "51000000-0000-0000-0000-00000000000D";
    static constexpr char legacy_page[] =
        "51000000-0000-0000-0000-00000000000E";
    const auto entry = [&](const char* instance) {
      return String(aven_core_workspace_begin_glance_session(
                        owner.get(), source, profile, instance),
                    aven_core_dispose_string);
    };
    String glance = entry(page);
    String second_glance = entry(second_page);
    Check(glance && second_glance &&
          std::string(glance.get()) != second_glance.get());
    Check(aven_core_workspace_update_glance_page(owner.get(), glance.get(),
                                                 page, profile, address, "Live",
                                                 1) == AVEN_WORKSPACE_OK);
    String third_glance = entry(third_page);
    Check(third_glance && std::string(third_glance.get()) != glance.get() &&
          std::string(third_glance.get()) != second_glance.get());
    Check(aven_core_workspace_update_glance_page(
              owner.get(), third_glance.get(), third_page, profile, address,
              "Third", 1) == AVEN_WORKSPACE_OK);
    child.reset();
    int32_t status = -1;
    String selected(
        aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_SELECT_SPACE,
                                  work, nullptr, nullptr, &status, nullptr),
        aven_core_dispose_string);
    Check(status == AVEN_WORKSPACE_OK);
    const auto before = snapshots();
    const auto bytes = read(path);
    String primary_refused(aven_core_workspace_begin_glance_session(
                               owner.get(), nullptr, profile, fourth_page),
                           aven_core_dispose_string);
    Check(!primary_refused);  // Current primary selected Space is profile B.
    const auto from = [&](const char* session, const char* source_page,
                          const char* actual, const char* next,
                          void* workspace = nullptr) {
      return String(aven_core_workspace_begin_glance_from_glance(
                        workspace ? workspace : owner.get(), session,
                        source_page, actual, next),
                    aven_core_dispose_string);
    };
    String fourth = from(glance.get(), page, profile, fourth_page);
    Check(!!fourth);
    int32_t kind = -1;
    String url(
        aven_core_workspace_resolve_glance_input(
            owner.get(), fourth.get(), fourth_page, profile, address, &kind),
        aven_core_dispose_string);
    Check(url && std::string(url.get()) == address && kind == AVEN_CORE_PAGE);
    Check(aven_core_workspace_check_glance_navigation(
              owner.get(), fourth.get(), fourth_page, profile, address) ==
          AVEN_NAVIGATION_PROFILE_ALLOWED);
    String wrong_id = from(wrong, page, profile, retry_page);
    String wrong_page = from(glance.get(), wrong, profile, retry_page);
    String wrong_profile = from(glance.get(), page, other_profile, retry_page);
    String reused = from(glance.get(), page, profile, page);
    String malformed = from(glance.get(), page, profile, "\xff");
    Check(!wrong_id && !wrong_page && !wrong_profile && !reused && !malformed);
    const auto foreign_raw = (root / "Foreign.json").u8string();
    Owner foreign(aven_core_workspace_open(
                      reinterpret_cast<const char*>(foreign_raw.c_str()),
                      nullptr, nullptr),
                  aven_core_workspace_close);
    Check(!!foreign);
    String foreign_source =
        from(glance.get(), page, profile, retry_page, foreign.get());
    Check(!foreign_source);
    String legacy(aven_core_workspace_begin_glance(owner.get(), sibling.get(),
                                                   profile, legacy_page),
                  aven_core_dispose_string);
    Check(!!legacy);
    String legacy_refused =
        from(legacy.get(), legacy_page, profile, retry_page);
    Check(!legacy_refused);
    String closing(aven_core_workspace_request_glance_close(owner.get(),
                                                            glance.get(), page),
                   aven_core_dispose_string);
    Check(!!closing);
    String closing_refused = from(glance.get(), page, profile, retry_page);
    Check(!closing_refused &&
          aven_core_workspace_finish_glance_close(owner.get(), glance.get(),
                                                  page, closing.get(), 0) == 1);
    String retry = from(glance.get(), page, profile, retry_page);
    Check(!!retry);
    Check(aven_core_workspace_discard_glance(owner.get(), retry.get(),
                                             retry_page));
    String burned = from(glance.get(), page, profile, retry_page);
    Check(!burned);
    struct Reentry {
      void* owner;
      const char* glance;
      bool entered = false;
    } data{owner.get(), glance.get()};
    aven_core_workspace_visit_glance_shortcuts(
        owner.get(), &data, [](void* opaque, int32_t, const char*, uint64_t) {
          auto& value = *static_cast<Reentry*>(opaque);
          if (std::exchange(value.entered, true))
            return;
          String refused(
              aven_core_workspace_begin_glance_from_glance(
                  value.owner, value.glance, page, profile, visitor_page),
              aven_core_dispose_string);
          Check(!refused);
        });
    Check(data.entered && snapshots() == before && read(path) == bytes);
    // Prove the new transient entry has no save, even when replacement is
    // denied.
    const auto backup = path.string() + ".saved";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    String visitor_retry = from(glance.get(), page, profile, visitor_page);
    Check(visitor_retry && snapshots() == before && read(backup) == bytes &&
          std::filesystem::is_empty(path));
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    Check(aven_core_workspace_discard_glance(owner.get(), fourth.get(),
                                             fourth_page));
    String old_page = from(glance.get(), page, profile, fourth_page);
    Check(!old_page);
    String terminal(aven_core_workspace_request_glance_close(
                        owner.get(), glance.get(), page),
                    aven_core_dispose_string);
    Check(terminal && aven_core_workspace_finish_glance_close(
                          owner.get(), glance.get(), page, terminal.get(), 1));
    String retired = from(glance.get(), page, profile, wrong);
    Check(!retired && aven_core_workspace_check_glance_navigation(
                          owner.get(), second_glance.get(), second_page,
                          profile, address) == AVEN_NAVIGATION_PROFILE_ALLOWED);
    Check(snapshots() == before && read(path) == bytes);
  }
  Check(std::filesystem::remove_all(root) > 0);
}

void CheckSpaceProfileChange() {
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-space-profile-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto path = root / "Workspace.json";
  const auto read = [](const auto& file) {
    std::ifstream stream(file);
    return std::string(std::istreambuf_iterator<char>(stream), {});
  };
  {
    Owner owner(
        aven_core_workspace_open(path.string().c_str(), nullptr, nullptr),
        aven_core_workspace_close);
    Check(!!owner);
    struct Rows {
      std::string space, profile, selected;
      std::map<std::string, std::string> tabs;
      std::map<std::string, std::string> catalog;
      std::set<std::string> pending;
      std::vector<std::vector<std::string>> nonprofiles;
      std::map<std::string, std::vector<std::string>> catalog_rows;
      size_t profiles = 0, spaces = 0;
    };
    const auto rows = [&](AvenCoreRegularWindowHandle child = nullptr,
                          AvenCoreWorkspaceHandle workspace = nullptr) {
      Rows result;
      const auto visitor =
          +[](void* context, int32_t kind, const char* id,
              const char* container, const char* profile, const char* title,
              const char* icon, const char* url, uint32_t flags) {
            auto& out = *static_cast<Rows*>(context);
            const std::vector<std::string> row = {
                std::to_string(kind), id, container, profile, title, icon, url,
                std::to_string(flags)};
            if (kind == AVEN_WORKSPACE_PROFILE) {
              out.catalog_rows[id] = row;
              ++out.profiles;
              out.catalog[title] = id;
            } else {
              out.nonprofiles.push_back(row);
            }
            if (kind == AVEN_WORKSPACE_SPACE) {
              ++out.spaces;
              if (flags & AVEN_WORKSPACE_SELECTED) {
                out.space = id;
                out.profile = profile;
              }
            }
            if (kind == AVEN_WORKSPACE_TAB) {
              out.tabs[id] = profile;
              if (flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION)
                out.pending.insert(id);
              if (out.space == container && (flags & AVEN_WORKSPACE_SELECTED))
                out.selected = id;
            }
          };
      if (child)
        aven_core_regular_window_visit(child, &result, visitor);
      else
        aven_core_workspace_visit(workspace ? workspace : owner.get(), &result,
                                  visitor);
      return result;
    };
    const auto apply = [&](int32_t action, const char* id, const char* value) {
      int32_t status = -1;
      String result(aven_core_workspace_apply(owner.get(), action, id, value,
                                              nullptr, &status, nullptr),
                    aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
      return result ? std::string(result.get()) : std::string();
    };
    const auto home = rows();
    apply(AVEN_WORKSPACE_ADD_PROFILE, nullptr, "Work");
    const auto target = rows().catalog.at("Work");
    apply(AVEN_WORKSPACE_SELECT_SPACE, home.space.c_str(), nullptr);
    const auto first =
        apply(AVEN_WORKSPACE_ADD_TAB, nullptr, "https://one.test/");
    const auto second =
        apply(AVEN_WORKSPACE_ADD_TAB, nullptr, "https://two.test/");
    Check(aven_core_workspace_set_website_profile(
              owner.get(), "bound.test", home.profile.c_str(), nullptr) ==
          AVEN_WORKSPACE_OK);
    const auto bound =
        apply(AVEN_WORKSPACE_ADD_TAB, nullptr, "https://bound.test/");
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(child && sibling);
    Check(aven_core_regular_window_select(
              child.get(), AVEN_WORKSPACE_SELECT_TAB, first.c_str(), nullptr) ==
          AVEN_WORKSPACE_OK);
    Check(aven_core_regular_window_select(
              sibling.get(), AVEN_WORKSPACE_SELECT_TAB, second.c_str(),
              nullptr) == AVEN_WORKSPACE_OK);
    const auto before = rows();
    const auto child_before = rows(child.get());
    const auto sibling_before = rows(sibling.get());
    const auto bytes = read(path);
    struct Change {
      std::string profile;
      std::map<std::string, std::string> mapping;
    };
    const auto change = [&](int32_t operation, const char* profile,
                            const char* name, uint64_t& ticket,
                            Change& result) {
      result = {};
      return aven_core_workspace_change_space_profile(
          owner.get(), child.get(), operation, home.space.c_str(),
          home.profile.c_str(), profile, name, nullptr, &ticket, &result,
          +[](void* context, const char* previous, const char* next,
              const char*, const char* profile) {
            auto& out = *static_cast<Change*>(context);
            out.profile = profile;
            if (*previous)
              Check(out.mapping.emplace(previous, next).second);
          },
          nullptr);
    };
    // The actual C visitor cannot mutate or commit a profile change.
    struct Reentry {
      AvenCoreWorkspaceHandle workspace;
      AvenCoreRegularWindowHandle child;
      const Rows* rows;
      const std::string* target;
      uint64_t* ticket;
      int calls = 0;
    };
    uint64_t reentry_ticket = 0;
    Reentry reentry{owner.get(), child.get(), &home, &target, &reentry_ticket};
    Check(aven_core_workspace_change_space_profile(
              owner.get(), child.get(), 0, home.space.c_str(),
              home.profile.c_str(), target.c_str(), nullptr, nullptr,
              &reentry_ticket, &reentry,
              +[](void* context, const char*, const char*, const char*,
                  const char*) {
                auto& state = *static_cast<Reentry*>(context);
                ++state.calls;
                int32_t status = -1;
                aven_core_dispose_string(aven_core_workspace_apply(
                    state.workspace, AVEN_WORKSPACE_SET_SIDEBAR_VISIBLE,
                    nullptr, "false", nullptr, &status, nullptr));
                Check(status == AVEN_WORKSPACE_INVALID);
                Check(aven_core_workspace_change_space_profile(
                          state.workspace, state.child, 1,
                          state.rows->space.c_str(),
                          state.rows->profile.c_str(), nullptr, nullptr,
                          nullptr, state.ticket, nullptr,
                          +[](void*, const char*, const char*, const char*,
                              const char*) {},
                          nullptr) == AVEN_WORKSPACE_INVALID);
                uint64_t create_ticket = 0;
                Check(aven_core_workspace_change_space_profile(
                          state.workspace, state.child, 0,
                          state.rows->space.c_str(),
                          state.rows->profile.c_str(), nullptr, "Reentrant",
                          nullptr, &create_ticket, nullptr,
                          +[](void*, const char*, const char*, const char*,
                              const char*) {},
                          nullptr) == AVEN_WORKSPACE_INVALID &&
                      !create_ticket);
              },
              nullptr) == AVEN_WORKSPACE_OK);
    Check(reentry.calls == 3 && rows(child.get()).selected == first &&
          read(path) == bytes);
    Change discarded;
    Check(change(2, nullptr, nullptr, reentry_ticket, discarded) ==
          AVEN_WORKSPACE_OK);
    // Foreign and retired owner handles are looked up without dereferencing.
    const auto foreign_root = root / "foreign.json";
    Owner foreign(aven_core_workspace_open(foreign_root.string().c_str(),
                                           nullptr, nullptr),
                  aven_core_workspace_close);
    Child foreign_child(aven_core_regular_window_open(foreign.get(), nullptr),
                        aven_core_regular_window_close);
    uint64_t invalid_ticket = 0;
    const auto invalid_owner = [&](AvenCoreRegularWindowHandle source,
                                   bool create = false) {
      return aven_core_workspace_change_space_profile(
          owner.get(), source, 0, home.space.c_str(), home.profile.c_str(),
          create ? nullptr : target.c_str(), create ? "Foreign" : nullptr,
          nullptr, &invalid_ticket, nullptr,
          +[](void*, const char*, const char*, const char*, const char*) {},
          nullptr);
    };
    Check(invalid_owner(foreign_child.get()) == AVEN_WORKSPACE_INVALID);
    Check(invalid_owner(foreign_child.get(), true) == AVEN_WORKSPACE_INVALID);
    const auto retired = foreign_child.release();
    aven_core_regular_window_close(retired);
    Check(invalid_owner(retired) == AVEN_WORKSPACE_INVALID && !invalid_ticket);
    Check(invalid_owner(retired, true) == AVEN_WORKSPACE_INVALID &&
          !invalid_ticket && rows().profiles == before.profiles &&
          read(path) == bytes);
    uint64_t ticket = 0;
    Change prepared, committed;
    Check(change(0, nullptr, " \t ", ticket, prepared) ==
              AVEN_WORKSPACE_INVALID &&
          prepared.profile.empty() && rows().profiles == before.profiles &&
          read(path) == bytes);
    Check(aven_core_workspace_change_space_profile(
              owner.get(), child.get(), 0, home.space.c_str(),
              home.profile.c_str(), nullptr, "Bad icon", "AB", &ticket, nullptr,
              +[](void*, const char*, const char*, const char*, const char*) {},
              nullptr) == AVEN_WORKSPACE_INVALID &&
          rows().profiles == before.profiles && read(path) == bytes);
    Check(change(0, home.profile.c_str(), nullptr, ticket, prepared) ==
          AVEN_WORKSPACE_OK);
    const auto menu = ticket;
    Check(prepared.mapping.empty() && prepared.profile == home.profile &&
          read(path) == bytes);
    Check(change(0, target.c_str(), nullptr, ticket, prepared) ==
              AVEN_WORKSPACE_OK &&
          ticket != menu);
    Check(prepared.mapping.size() == 2 && prepared.mapping.contains(first) &&
          prepared.mapping.contains(second) &&
          !prepared.mapping.contains(bound));
    Check(rows().tabs == before.tabs && read(path) == bytes);
    // An unload veto is cancellation, never a partial commit.
    Check(change(2, nullptr, nullptr, ticket, committed) == AVEN_WORKSPACE_OK &&
          !ticket);
    Check(rows().tabs == before.tabs && rows(child.get()).selected == first &&
          rows(sibling.get()).selected == second && read(path) == bytes);
    Check(change(0, target.c_str(), nullptr, ticket, prepared) ==
          AVEN_WORKSPACE_OK);
    const auto stale = ticket;
    uint64_t newer = 0;
    Check(change(0, target.c_str(), nullptr, newer, prepared) ==
          AVEN_WORKSPACE_OK);
    Check(change(1, nullptr, nullptr, ticket, committed) ==
          AVEN_WORKSPACE_INVALID);
    Check(change(0, nullptr, "Stale", ticket, committed) ==
              AVEN_WORKSPACE_INVALID &&
          rows().profiles == before.profiles && read(path) == bytes);
    Check(newer != stale &&
          change(2, nullptr, nullptr, newer, committed) == AVEN_WORKSPACE_OK);
    ticket = 0;
    Check(change(0, target.c_str(), nullptr, ticket, prepared) ==
          AVEN_WORKSPACE_OK);
    const auto backup = path.string() + ".saved";
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    const auto failed_save = change(1, nullptr, nullptr, ticket, committed);
    // The real persistence guard rejects a nonregular replacement target.
    Check(failed_save == AVEN_WORKSPACE_INVALID);
    Check(read(backup) == bytes && rows().tabs == before.tabs &&
          rows(child.get()).selected == first);
    ticket = 0;
    Check(change(0, nullptr, "Unsaved", ticket, prepared) ==
              AVEN_WORKSPACE_INVALID &&
          prepared.profile.empty() && rows().profiles == before.profiles &&
          rows().nonprofiles == before.nonprofiles &&
          rows(child.get()).nonprofiles == child_before.nonprofiles &&
          rows(sibling.get()).nonprofiles == sibling_before.nonprofiles &&
          read(backup) == bytes);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    ticket = 0;
    Check(change(0, home.profile.c_str(), nullptr, ticket, prepared) ==
          AVEN_WORKSPACE_OK);
    const auto create_menu = ticket;
    Check(change(0, nullptr, "Research", ticket, prepared) ==
              AVEN_WORKSPACE_OK &&
          ticket != create_menu);
    const auto retained_profile = prepared.profile;
    Check(retained_profile != home.profile && retained_profile != target);
    const auto created_bytes = read(path);
    Check(rows().profiles == before.profiles + 1 &&
          rows().catalog.at("Research") == retained_profile &&
          created_bytes != bytes &&
          created_bytes.find(retained_profile) != std::string::npos &&
          rows().nonprofiles == before.nonprofiles &&
          rows(child.get()).nonprofiles == child_before.nonprofiles &&
          rows(sibling.get()).nonprofiles == sibling_before.nonprofiles);
    for (const auto& [id, row] : before.catalog_rows)
      Check(rows().catalog_rows.at(id) == row);
    // An unload veto retires only the plan, even when saving is impossible.
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    Check(change(2, nullptr, nullptr, ticket, committed) == AVEN_WORKSPACE_OK &&
          !ticket && rows().profiles == before.profiles + 1 &&
          rows().nonprofiles == before.nonprofiles &&
          read(backup) == created_bytes);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    // Reload the exact persisted bytes under a separate owned file lock.
    const auto retained_path = root / "retained.json";
    Check(std::filesystem::copy_file(path, retained_path));
    {
      Owner reopened(aven_core_workspace_open(retained_path.string().c_str(),
                                              nullptr, nullptr),
                     aven_core_workspace_close);
      Check(!!reopened);
      const auto restored = rows(nullptr, reopened.get());
      Check(restored.catalog.at("Research") == retained_profile &&
            restored.profiles == before.profiles + 1 &&
            restored.nonprofiles == before.nonprofiles);
    }
    // Assignment refusal after creation also keeps the durable catalog entry.
    Check(change(0, retained_profile.c_str(), nullptr, ticket, prepared) ==
          AVEN_WORKSPACE_OK);
    Check(read(path) == created_bytes);
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    Check(change(1, nullptr, nullptr, ticket, committed) ==
          AVEN_WORKSPACE_INVALID);
    Check(read(backup) == created_bytes &&
          rows().catalog.at("Research") == retained_profile &&
          rows().nonprofiles == before.nonprofiles &&
          rows(child.get()).nonprofiles == child_before.nonprofiles &&
          rows(sibling.get()).nonprofiles == sibling_before.nonprofiles);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    ticket = 0;
    Check(change(0, target.c_str(), nullptr, ticket, prepared) ==
          AVEN_WORKSPACE_OK);
    Check(change(1, nullptr, nullptr, ticket, committed) == AVEN_WORKSPACE_OK &&
          !ticket);
    Check(committed.mapping == prepared.mapping && committed.profile == target);
    Check(rows(child.get()).selected == committed.mapping.at(first));
    Check(rows(sibling.get()).selected == committed.mapping.at(second));
    Check(rows().tabs.at(bound) == home.profile &&
          !rows().tabs.contains(first));
    Check(rows().spaces == before.spaces &&
          rows().profiles == before.profiles + 1);
    // Ordinary restored pages are not replacement-navigation intents. Both the
    // selected page and a later/background page accept their new profile and
    // ordinary subsequent navigation, without an acknowledgment lease.
    for (const auto& [previous, next] : committed.mapping) {
      Check(!rows().pending.contains(next));
      Check(aven_core_workspace_check_navigation_profile(
                owner.get(), "https://ordinary.test/next", target.c_str(),
                next.c_str()) == AVEN_NAVIGATION_PROFILE_ALLOWED);
      Check(aven_core_workspace_check_navigation_profile(
                owner.get(), "https://ordinary.test/next", home.profile.c_str(),
                next.c_str()) == AVEN_NAVIGATION_PROFILE_MISMATCH);
      int32_t status = -1;
      String updated(aven_core_regular_window_apply(
                         previous == first ? child.get() : sibling.get(),
                         AVEN_WORKSPACE_UPDATE_TAB, next.c_str(),
                         "https://ordinary.test/next", "Next page",
                         target.c_str(), &status, nullptr),
                     aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK && !rows().pending.contains(next));
      Check(aven_core_workspace_check_navigation_profile(
                owner.get(), "https://ordinary.test/future", target.c_str(),
                next.c_str()) == AVEN_NAVIGATION_PROFILE_ALLOWED);
    }
    // The Profile retained after Stay can be assigned later without creating
    // a second Profile or Space.
    uint64_t new_ticket = 0;
    Change new_profile;
    Check(aven_core_workspace_change_space_profile(
              owner.get(), child.get(), 0, home.space.c_str(), target.c_str(),
              retained_profile.c_str(), nullptr, nullptr, &new_ticket,
              &new_profile,
              +[](void* context, const char*, const char*, const char*,
                  const char* profile) {
                static_cast<Change*>(context)->profile = profile;
              },
              nullptr) == AVEN_WORKSPACE_OK);
    Check(aven_core_workspace_change_space_profile(
              owner.get(), child.get(), 1, home.space.c_str(), target.c_str(),
              nullptr, nullptr, nullptr, &new_ticket, &new_profile,
              +[](void*, const char*, const char*, const char*, const char*) {},
              nullptr) == AVEN_WORKSPACE_OK);
    Check(rows(child.get()).profile == retained_profile &&
          new_profile.profile == retained_profile &&
          rows().profiles == before.profiles + 1 &&
          rows().spaces == before.spaces &&
          rows().tabs.at(bound) == home.profile);
    // A direct new assignment must use post-catalog-save revisions as well.
    uint64_t direct_ticket = 0;
    Change direct;
    const auto before_direct = rows(child.get());
    Check(aven_core_workspace_change_space_profile(
              owner.get(), child.get(), 0, home.space.c_str(),
              retained_profile.c_str(), nullptr, "Direct", nullptr,
              &direct_ticket, &direct,
              +[](void* context, const char*, const char*, const char*,
                  const char* profile) {
                static_cast<Change*>(context)->profile = profile;
              },
              nullptr) == AVEN_WORKSPACE_OK);
    Check(rows().profiles == before.profiles + 2 &&
          rows(child.get()).nonprofiles == before_direct.nonprofiles &&
          rows().catalog.at("Research") == retained_profile);
    Check(aven_core_workspace_change_space_profile(
              owner.get(), child.get(), 1, home.space.c_str(),
              retained_profile.c_str(), nullptr, nullptr, nullptr,
              &direct_ticket, nullptr,
              +[](void*, const char*, const char*, const char*, const char*) {},
              nullptr) == AVEN_WORKSPACE_OK &&
          !direct_ticket && rows(child.get()).profile == direct.profile &&
          rows().profiles == before.profiles + 2 &&
          rows().tabs.at(bound) == home.profile);
  }
  Check(std::filesystem::remove_all(root) > 0);
}

void CheckSidebarFavicons() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-favicons-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const auto& path) {
    std::ifstream input(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(input), {});
  };
  // Core preserves opaque existing image encodings (including Mac TIFF), not
  // decoded bitmaps.
  const std::vector<uint8_t> first{73, 73, 42, 0, 7, 0},
      next{137, 80, 78, 71, 0, 9};
  for (bool primary : {false, true}) {
    const auto path = root / (primary ? "primary.json" : "child.json");
    Owner owner(
        aven_core_workspace_open(path.string().c_str(), nullptr, nullptr),
        aven_core_workspace_close);
    Check(bool(owner));
    int32_t status = -1;
    String created(
        aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_ADD_TAB, nullptr,
                                  "https://favicon.test/one", "Document",
                                  &status, nullptr),
        aven_core_dispose_string);
    Check(status == AVEN_WORKSPACE_OK && created);
    const std::string tab = created.get();
    std::string profile;
    aven_core_workspace_visit(
        owner.get(), &profile,
        +[](void* context, int32_t kind, const char*, const char*,
            const char* id, const char*, const char*, const char*, uint32_t) {
          if (kind == AVEN_WORKSPACE_TAB)
            *static_cast<std::string*>(context) = id;
        });
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Check(bool(child));
    auto* window = primary ? nullptr : child.get();
    const auto saved = [&](auto* context_window,
                           int expected = AVEN_WORKSPACE_OK) {
      std::vector<uint8_t> bytes;
      const auto result = aven_core_workspace_visit_tab_favicon_in_window(
          owner.get(), context_window, tab.c_str(), &bytes,
          +[](void* context, const char*, const uint8_t* data, int32_t count) {
            auto& bytes = *static_cast<std::vector<uint8_t>*>(context);
            Check(count >= 0 && (count == 0 || data));
            if (count)
              bytes.assign(data, data + count);
          });
      Check(result == expected);
      return bytes;
    };
    const auto update = [&](const char* before, const char* address,
                            const auto& bytes, int expected) {
      const auto result = aven_core_workspace_update_navigation_favicon(
          owner.get(), window, tab.c_str(), before, address, "Favicon document",
          profile.c_str(), bytes.data(), static_cast<int32_t>(bytes.size()),
          nullptr);
      if (result != expected)
        std::fprintf(
            stderr,
            "Favicon primary=%d before=%s after=%s status=%d expected=%d\n",
            primary, before, address, result, expected);
      Check(result == expected);
    };
    Check(saved(window).empty());
    update("https://favicon.test/one", "https://favicon.test/two", first,
           AVEN_WORKSPACE_OK);
    Check(saved(window) == first);
    const auto stable = read(path);
    update("https://favicon.test/one", "https://favicon.test/three", next,
           AVEN_WORKSPACE_INVALID);
    Check(read(path) == stable && saved(window) == first);
    const char* foreign_profile = "00000000-0000-4000-8000-000000000001";
    Check(aven_core_workspace_update_navigation_favicon(
              owner.get(), window, tab.c_str(), "https://favicon.test/two",
              "https://favicon.test/two", "Foreign", foreign_profile,
              next.data(), int32_t(next.size()), nullptr) != AVEN_WORKSPACE_OK);
    Check(aven_core_workspace_update_navigation_favicon(
              owner.get(), window, tab.c_str(), "https://favicon.test/two",
              "https://favicon.test/two", "Oversize", profile.c_str(),
              next.data(), 1048577, nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_update_navigation_favicon(
              owner.get(), window, tab.c_str(), "https://favicon.test/two",
              "https://favicon.test/two", "Empty", profile.c_str(), nullptr, 0,
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(read(path) == stable);
    const char* closing_page = "4AA39055-6E64-4A20-BCED-45F3236D3214";
    String close(
        aven_core_workspace_begin_tab_close_in_window(
            owner.get(), window, tab.c_str(), closing_page, &status, nullptr),
        aven_core_dispose_string);
    Check(close && status == AVEN_WORKSPACE_OK);
    update("https://favicon.test/two", "https://favicon.test/two", next,
           AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_finish_tab_close_in_window(
              owner.get(), window, tab.c_str(), closing_page, close.get(), 0,
              nullptr) == AVEN_WORKSPACE_OK);
    Check(read(path) == stable && saved(window) == first);
    struct Reentry {
      void* owner;
      AvenCoreRegularWindowHandle window;
      const char* tab;
      const char* profile;
    } reentry{owner.get(), window, tab.c_str(), profile.c_str()};
    Check(aven_core_workspace_visit_tab_favicon_in_window(
              owner.get(), window, tab.c_str(), &reentry,
              +[](void* context, const char*, const uint8_t*, int32_t) {
                const auto& request = *static_cast<Reentry*>(context);
                uint8_t byte = 1;
                Check(aven_core_workspace_update_navigation_favicon(
                          request.owner, request.window, request.tab,
                          "https://favicon.test/two",
                          "https://favicon.test/two", "Reentrant",
                          request.profile, &byte, 1,
                          nullptr) == AVEN_WORKSPACE_INVALID);
                Check(aven_core_workspace_visit_tab_favicon_in_window(
                          request.owner, request.window, request.tab, nullptr,
                          +[](void*, const char*, const uint8_t*, int32_t) {
                            Check(false);
                          }) == AVEN_WORKSPACE_INVALID);
              }) == AVEN_WORKSPACE_OK);
    Check(read(path) == stable && saved(window) == first);
    auto* private_window =
        aven_core_private_window_open(owner.get(), window, &status, nullptr);
    Check(private_window && status == AVEN_WORKSPACE_OK);
    Check(saved(reinterpret_cast<AvenCoreRegularWindowHandle>(private_window),
                AVEN_WORKSPACE_INVALID)
              .empty());
    Check(aven_core_workspace_update_navigation_favicon(
              owner.get(),
              reinterpret_cast<AvenCoreRegularWindowHandle>(private_window),
              tab.c_str(), "https://favicon.test/two",
              "https://favicon.test/two", "Private", profile.c_str(),
              next.data(), int32_t(next.size()),
              nullptr) == AVEN_WORKSPACE_INVALID);
    aven_core_private_window_close(private_window);
    Check(read(path) == stable);
    const auto backup = root / (primary ? "primary.saved" : "child.saved");
    std::filesystem::rename(path, backup);
    Check(std::filesystem::create_directory(path));
    update("https://favicon.test/two", "https://favicon.test/three", next,
           AVEN_WORKSPACE_INVALID);
    Check(read(backup) == stable && saved(window) == first);
    Check(std::filesystem::remove(path));
    std::filesystem::rename(backup, path);
    update("https://favicon.test/two", "https://favicon.test/three", next,
           AVEN_WORKSPACE_OK);
    Check(saved(window) == next);
    auto* stale = child.get();
    child.reset();
    Check(saved(stale, AVEN_WORKSPACE_INVALID).empty());
    owner.reset();
    owner.reset(
        aven_core_workspace_open(path.string().c_str(), nullptr, nullptr));
    Check(owner &&
          saved(static_cast<AvenCoreRegularWindowHandle>(nullptr)) == next);
  }
  Check(std::filesystem::remove_all(root) > 0);
}

}  // namespace

void CheckClearTabEligibility() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-clear-query-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto path = root / "Workspace.json";
  const auto file = path.string();
  Owner owner(aven_core_workspace_open(file.c_str(), nullptr, nullptr),
              aven_core_workspace_close);
  Check(static_cast<bool>(owner));
  const auto apply = [&](int32_t action, const std::string& id,
                         const char* value) {
    int32_t status = -1;
    String result(aven_core_workspace_apply(owner.get(), action, id.c_str(),
                                            value, nullptr, &status, nullptr),
                  aven_core_dispose_string);
    Check(status == AVEN_WORKSPACE_OK);
    return result ? std::string(result.get()) : std::string();
  };
  const auto ordinary =
      apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://clear.invalid/ordinary");
  const auto pin =
      apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://clear.invalid/pin");
  apply(AVEN_WORKSPACE_PIN_TAB, pin, nullptr);
  const auto essential =
      apply(AVEN_WORKSPACE_ADD_TAB, {}, "https://clear.invalid/essential");
  apply(AVEN_WORKSPACE_MAKE_ESSENTIAL, essential, nullptr);
  struct Context {
    std::string space, profile;
  } ids;
  aven_core_workspace_visit(
      owner.get(), &ids,
      +[](void* raw, int32_t kind, const char* id, const char*,
          const char* profile, const char*, const char*, const char*,
          uint32_t flags) {
        auto& value = *static_cast<Context*>(raw);
        if (kind == AVEN_WORKSPACE_SPACE && (flags & AVEN_WORKSPACE_SELECTED))
          value.space = id;
        if (kind == AVEN_WORKSPACE_TAB && value.profile.empty())
          value.profile = profile;
      });
  Check(!ids.space.empty() && !ids.profile.empty());
  Child child(aven_core_regular_window_open(owner.get(), nullptr),
              aven_core_regular_window_close);
  Check(static_cast<bool>(child));
  const auto read = [&] {
    std::ifstream input(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(input), {});
  };
  const auto original = read();
  const auto query = [&](AvenCoreRegularWindowHandle requester,
                         const std::string& tab, uint32_t flags,
                         int32_t expected_status, int32_t expected_eligible) {
    int32_t eligible = 37;
    Check(aven_core_workspace_can_clear_tab_in_window(
              owner.get(), requester, ids.space.c_str(), tab.c_str(),
              ids.profile.c_str(), flags, &eligible,
              nullptr) == expected_status &&
          eligible == expected_eligible && read() == original);
  };
  for (auto requester :
       {static_cast<AvenCoreRegularWindowHandle>(nullptr), child.get()}) {
    for (uint32_t flags = 0; flags < 8; ++flags) {
      query(requester, ordinary, flags, AVEN_WORKSPACE_OK, flags == 0 ? 1 : 0);
      query(requester, pin, flags, AVEN_WORKSPACE_OK, 0);
      query(requester, essential, flags, AVEN_WORKSPACE_OK, 0);
    }
    query(requester, ordinary, 8, AVEN_WORKSPACE_INVALID, 0);
    query(requester, ordinary, UINT32_MAX, AVEN_WORKSPACE_INVALID, 0);
    query(requester, "not-a-uuid", 0, AVEN_WORKSPACE_INVALID, 0);
  }
  int32_t eligible = 37;
  Check(aven_core_workspace_can_clear_tab_in_window(
            nullptr, nullptr, ids.space.c_str(), ordinary.c_str(),
            ids.profile.c_str(), 0, &eligible,
            nullptr) == AVEN_WORKSPACE_INVALID &&
        eligible == 0);
  eligible = 37;
  Check(aven_core_workspace_can_clear_tab_in_window(
            owner.get(), child.get(), pin.c_str(), ordinary.c_str(),
            ids.profile.c_str(), 0, &eligible,
            nullptr) == AVEN_WORKSPACE_INVALID &&
        eligible == 0);
  eligible = 37;
  Check(aven_core_workspace_can_clear_tab_in_window(
            owner.get(), child.get(), ids.space.c_str(), ordinary.c_str(),
            pin.c_str(), 0, &eligible, nullptr) == AVEN_WORKSPACE_INVALID &&
        eligible == 0);
  Check(aven_core_workspace_can_clear_tab_in_window(
            owner.get(), nullptr, ids.space.c_str(), ordinary.c_str(),
            ids.profile.c_str(), 0, nullptr,
            nullptr) == AVEN_WORKSPACE_INVALID);
  const auto foreign_file = (root / "Foreign.json").string();
  Owner foreign(
      aven_core_workspace_open(foreign_file.c_str(), nullptr, nullptr),
      aven_core_workspace_close);
  Child foreign_child(aven_core_regular_window_open(foreign.get(), nullptr),
                      aven_core_regular_window_close);
  query(foreign_child.get(), ordinary, 0, AVEN_WORKSPACE_INVALID, 0);
  int32_t close_status = -1;
  constexpr char page[] = "44444444-4444-4444-8444-444444444444";
  String lease(aven_core_regular_window_begin_tab_close(
                   child.get(), ordinary.c_str(), page, &close_status, nullptr),
               aven_core_dispose_string);
  Check(lease && close_status == AVEN_WORKSPACE_OK);
  query(nullptr, ordinary, 0, AVEN_WORKSPACE_BUSY, 0);
  query(child.get(), ordinary, 0, AVEN_WORKSPACE_BUSY, 0);
  Check(aven_core_regular_window_finish_tab_close(
            child.get(), ordinary.c_str(), page, lease.get(), 0, nullptr) ==
        AVEN_WORKSPACE_OK);
  query(child.get(), ordinary, 0, AVEN_WORKSPACE_OK, 1);
  const auto backup = path.string() + ".saved";
  std::filesystem::rename(path, backup);
  Check(std::filesystem::create_directory(path));
  eligible = 37;
  Check(aven_core_workspace_can_clear_tab_in_window(
            owner.get(), child.get(), ids.space.c_str(), ordinary.c_str(),
            ids.profile.c_str(), 0, &eligible, nullptr) == AVEN_WORKSPACE_OK &&
        eligible == 1);
  Check(std::filesystem::remove(path));
  std::filesystem::rename(backup, path);
  Check(read() == original);
  child.reset();
  foreign_child.reset();
  foreign.reset();
  owner.reset();
  std::filesystem::remove_all(root);
}

void CheckFolderSnapshotAndEdits() {
  using String = std::unique_ptr<char, decltype(&aven_core_dispose_string)>;
  using Owner = std::unique_ptr<void, decltype(&aven_core_workspace_close)>;
  using Child = std::unique_ptr<AvenCoreRegularWindow,
                                decltype(&aven_core_regular_window_close)>;
  struct Row {
    int32_t kind;
    std::string id, container, profile, title, url, icon;
    uint32_t flags;
    int32_t has_visited = 0;
    double visited = 0;
    bool operator==(const Row&) const = default;
  };
  struct Snapshot {
    uint64_t revision = 0, rows_revision = 0;
    std::vector<Row> rows;
    bool operator==(const Snapshot&) const = default;
  };
  constexpr char space[] = "10000000-0000-4000-8000-000000000001";
  constexpr char other[] = "10000000-0000-4000-8000-000000000002";
  constexpr char profile[] = "20000000-0000-4000-8000-000000000001";
  constexpr char website[] = "20000000-0000-4000-8000-000000000002";
  constexpr char folder[] = "40000000-0000-4000-8000-000000000001";
  constexpr char empty[] = "40000000-0000-4000-8000-000000000002";
  constexpr char foreign_folder[] = "40000000-0000-4000-8000-000000000003";
  constexpr char first[] = "30000000-0000-4000-8000-000000000001";
  constexpr char second[] = "30000000-0000-4000-8000-000000000002";
  const auto root =
      std::filesystem::temp_directory_path() /
      ("aven-folder-bridge-" +
       std::to_string(
           std::chrono::steady_clock::now().time_since_epoch().count()));
  Check(std::filesystem::create_directory(root));
  const auto read = [](const auto& path) {
    std::ifstream stream(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(stream), {});
  };
  const auto collect = +[](void* raw, int32_t kind, const char* id,
                           const char* container, const char* profile,
                           const char* title, const char* url, const char* icon,
                           uint32_t flags, int32_t has_visited,
                           double visited) {
    Check((has_visited == 0 || has_visited == 1) && std::isfinite(visited));
    static_cast<Snapshot*>(raw)->rows.push_back({kind, id, container, profile,
                                                 title, url, icon, flags,
                                                 has_visited, visited});
  };
  for (const bool from_child : {false, true}) {
    const auto path = root / (from_child ? "Child.json" : "Primary.json");
    {
      std::ofstream stream(path);
      stream << R"json({"version":1,
        "profiles":[{"id":"20000000-0000-4000-8000-000000000001","name":"Personal"},
          {"id":"20000000-0000-4000-8000-000000000002","name":"Website"}],
        "selectedSpaceID":"10000000-0000-4000-8000-000000000001",
        "spaces":[{"id":"10000000-0000-4000-8000-000000000001","name":"Home",
          "symbol":"house.fill","profileID":"20000000-0000-4000-8000-000000000001",
          "pinsCollapsed":true,"selectedTabID":"30000000-0000-4000-8000-000000000005",
          "folders":[{"id":"40000000-0000-4000-8000-000000000001","name":"Folder","collapsed":true,"icon":"📁"},
            {"id":"40000000-0000-4000-8000-000000000002","name":"Empty","collapsed":true}],
          "tabs":[
            {"id":"30000000-0000-4000-8000-000000000001","url":"https://folder.invalid/first","title":"First",
              "pinned":true,"pinnedURL":"https://folder.invalid/home","pinnedTitle":"Saved home",
              "customTitle":"First label","customTitleURL":"https://folder.invalid/first","faviconData":"AQID",
              "lastVisitedAt":1000,"muted":true,"folderID":"40000000-0000-4000-8000-000000000001"},
            {"id":"30000000-0000-4000-8000-000000000003","url":"https://folder.invalid/split","title":"Split member",
              "pinned":true,"folderID":"40000000-0000-4000-8000-000000000001"},
            {"id":"30000000-0000-4000-8000-000000000002","url":"https://website.invalid/second","title":"Second",
              "pinned":true,"profileID":"20000000-0000-4000-8000-000000000002","icon":"⚑",
              "folderID":"40000000-0000-4000-8000-000000000001"},
            {"id":"30000000-0000-4000-8000-000000000004","url":"https://folder.invalid/pane","title":"Pane","pinned":false},
            {"id":"30000000-0000-4000-8000-000000000005","url":"https://folder.invalid/draft","title":"Selected","pinned":false}],
          "splits":[{"id":"60000000-0000-4000-8000-000000000001","layout":"sideBySide",
            "tabIDs":["30000000-0000-4000-8000-000000000003","30000000-0000-4000-8000-000000000004"],
            "anchor":"30000000-0000-4000-8000-000000000004"}]},
          {"id":"10000000-0000-4000-8000-000000000002","name":"Foreign",
            "symbol":"circle.fill","profileID":"20000000-0000-4000-8000-000000000002",
            "selectedTabID":"30000000-0000-4000-8000-000000000006",
            "folders":[{"id":"40000000-0000-4000-8000-000000000003","name":"Secret"}],
            "tabs":[{"id":"30000000-0000-4000-8000-000000000006","url":"https://foreign.invalid/secret",
              "title":"Foreign sentinel","pinned":true,"folderID":"40000000-0000-4000-8000-000000000003"}]}],
        "tabNavigation":["30000000-0000-4000-8000-000000000001",{
          "urls":["https://history.invalid/prior","https://folder.invalid/first"],"selectedIndex":1}]})json";
    }
    const auto file = path.string();
    Owner owner(aven_core_workspace_open(file.c_str(), nullptr, nullptr),
                aven_core_workspace_close);
    Check(static_cast<bool>(owner));
    Child child(aven_core_regular_window_open(owner.get(), nullptr),
                aven_core_regular_window_close);
    Child sibling(aven_core_regular_window_open(owner.get(), nullptr),
                  aven_core_regular_window_close);
    Check(child && sibling);
    Check(aven_core_regular_window_select(sibling.get(),
                                          AVEN_WORKSPACE_SELECT_SPACE, other,
                                          nullptr) == AVEN_WORKSPACE_OK);
    if (from_child) {
      int32_t status = -1;
      String selected(
          aven_core_workspace_apply(owner.get(), AVEN_WORKSPACE_SELECT_SPACE,
                                    other, nullptr, nullptr, &status, nullptr),
          aven_core_dispose_string);
      Check(status == AVEN_WORKSPACE_OK);
    }
    const auto request = from_child ? child.get() : nullptr;
    if (from_child) {
      Snapshot before_roundtrip, after_roundtrip;
      Check(aven_core_workspace_visit_folder_in_window(
                owner.get(), child.get(), space, profile, folder,
                &before_roundtrip.revision, &before_roundtrip.rows_revision,
                &before_roundtrip, collect) == AVEN_WORKSPACE_OK);
      Check(aven_core_regular_window_select(child.get(),
                                            AVEN_WORKSPACE_SELECT_SPACE, other,
                                            nullptr) == AVEN_WORKSPACE_OK);
      Check(aven_core_regular_window_select(child.get(),
                                            AVEN_WORKSPACE_SELECT_SPACE, space,
                                            nullptr) == AVEN_WORKSPACE_OK);
      Check(aven_core_workspace_visit_folder_in_window(
                owner.get(), child.get(), space, profile, folder,
                &after_roundtrip.revision, &after_roundtrip.rows_revision,
                &after_roundtrip, collect) == AVEN_WORKSPACE_OK);
      const auto stale = aven_core_workspace_edit_folder_in_window(
          owner.get(), child.get(), space, profile, folder,
          before_roundtrip.revision, before_roundtrip.rows_revision,
          AVEN_FOLDER_RENAME, "Folder", nullptr);
      std::fprintf(
          stderr,
          "FOLDER_CHILD_ROUNDTRIP global_before=%llu global_after=%llu "
          "rows_before=%llu rows_after=%llu stale_status=%d\n",
          static_cast<unsigned long long>(before_roundtrip.revision),
          static_cast<unsigned long long>(after_roundtrip.revision),
          static_cast<unsigned long long>(before_roundtrip.rows_revision),
          static_cast<unsigned long long>(after_roundtrip.rows_revision),
          stale);
      Check(before_roundtrip.revision == after_roundtrip.revision &&
            before_roundtrip.rows_revision != after_roundtrip.rows_revision &&
            stale == AVEN_WORKSPACE_INVALID);
    }
    const auto rows = [&](AvenCoreRegularWindowHandle window) {
      std::vector<Row> result;
      const auto visitor =
          +[](void* raw, int32_t kind, const char* id, const char* container,
              const char* profile, const char* title, const char* url,
              const char* icon, uint32_t flags) {
            static_cast<std::vector<Row>*>(raw)->push_back(
                {kind, id, container, profile, title, url, icon, flags});
          };
      if (window)
        aven_core_regular_window_visit(window, &result, visitor);
      else
        aven_core_workspace_visit(owner.get(), &result, visitor);
      return result;
    };
    const auto primary_before = rows(nullptr), child_before = rows(child.get()),
               sibling_before = rows(sibling.get());
    const auto unchanged = [&] {
      Check(rows(nullptr) == primary_before &&
            rows(child.get()) == child_before &&
            rows(sibling.get()) == sibling_before);
    };
    const auto query = [&](AvenCoreRegularWindowHandle window,
                           const char* target,
                           const char* expected_space = nullptr,
                           const char* expected_profile = nullptr,
                           int32_t status = AVEN_WORKSPACE_OK) {
      if (!expected_space)
        expected_space = space;
      if (!expected_profile)
        expected_profile = profile;
      Snapshot result;
      result.revision = result.rows_revision = 123;
      const auto bytes = read(path);
      Check(aven_core_workspace_visit_folder_in_window(
                owner.get(), window, expected_space, expected_profile, target,
                &result.revision, &result.rows_revision, &result,
                collect) == status);
      Check(read(path) == bytes);
      if (status != AVEN_WORKSPACE_OK)
        Check(result.rows.empty() && result.revision == 0 &&
              result.rows_revision == 0);
      return result;
    };
    auto current = query(request, folder);
    Check(current.rows.size() == 3);
    Check(current.rows[0].kind == AVEN_WORKSPACE_FOLDER &&
          current.rows[0].id == folder && current.rows[0].container == space &&
          current.rows[0].profile == profile &&
          current.rows[0].title == "Folder" && current.rows[0].icon == "📁" &&
          current.rows[0].flags == AVEN_WORKSPACE_COLLAPSED &&
          current.rows[0].has_visited == 0);
    Check(current.rows[1].id == first && current.rows[1].container == folder &&
          current.rows[1].profile == profile &&
          current.rows[1].title == "First label" &&
          current.rows[1].has_visited == 1 &&
          current.rows[1].visited == 978308200.0);
    Check(current.rows[2].id == second && current.rows[2].profile == website &&
          current.rows[2].has_visited == 0 && current.rows[2].visited == 0 &&
          current.rows[2].icon == "⚑");
    Check(query(request, empty).rows.size() == 1);
    query(request, foreign_folder, space, profile, AVEN_WORKSPACE_INVALID);
    query(request, folder, other, website, AVEN_WORKSPACE_INVALID);
    query(request, folder, space, website, AVEN_WORKSPACE_INVALID);
    query(request, "not-a-uuid", space, profile, AVEN_WORKSPACE_INVALID);
    query(sibling.get(), folder, space, profile, AVEN_WORKSPACE_INVALID);
    Snapshot invalid;
    invalid.rows_revision = 123;
    Check(aven_core_workspace_visit_folder_in_window(
              owner.get(), request, space, profile, folder, nullptr,
              &invalid.rows_revision, &invalid,
              collect) == AVEN_WORKSPACE_INVALID &&
          invalid.rows.empty() && invalid.rows_revision == 0);
    uint64_t zero = 123, zero_rows = 123;
    Check(aven_core_workspace_visit_folder_in_window(
              owner.get(), request, space, profile, folder, &zero, &zero_rows,
              nullptr, nullptr) == AVEN_WORKSPACE_INVALID &&
          zero == 0 && zero_rows == 0);
    zero = 123;
    Check(aven_core_workspace_visit_folder_in_window(
              owner.get(), request, space, profile, folder, &zero, nullptr,
              &invalid, collect) == AVEN_WORKSPACE_INVALID &&
          zero == 0 && invalid.rows.empty());
    struct Reentry {
      AvenCoreWorkspaceHandle owner;
      AvenCoreRegularWindowHandle child;
      const char *space, *profile, *folder;
      int32_t query = -1, edit = -1;
      bool tried = false;
    } reentry{owner.get(), request, space, profile, folder};
    Check(aven_core_workspace_visit_folder_in_window(
              owner.get(), request, space, profile, folder, &zero, &zero_rows,
              &reentry,
              +[](void* raw, int32_t, const char*, const char*, const char*,
                  const char*, const char*, const char*, uint32_t, int32_t,
                  double) {
                auto& r = *static_cast<Reentry*>(raw);
                if (r.tried)
                  return;
                r.tried = true;
                uint64_t revision = 123, rows_revision = 123;
                r.query = aven_core_workspace_visit_folder_in_window(
                    r.owner, r.child, r.space, r.profile, r.folder, &revision,
                    &rows_revision, nullptr,
                    +[](void*, int32_t, const char*, const char*, const char*,
                        const char*, const char*, const char*, uint32_t,
                        int32_t, double) {});
                Check(revision == 0 && rows_revision == 0);
                r.edit = aven_core_workspace_edit_folder_in_window(
                    r.owner, r.child, r.space, r.profile, r.folder, 0, 0,
                    AVEN_FOLDER_RENAME, "Reentrant", nullptr);
              }) == AVEN_WORKSPACE_OK &&
          reentry.tried && reentry.query == AVEN_WORKSPACE_BUSY &&
          reentry.edit == AVEN_WORKSPACE_BUSY);
    Check(query(request, folder) == current);
    unchanged();
    const auto edit = [&](AvenCoreFolderEdit operation, const char* value,
                          uint64_t revision,
                          int32_t expected = AVEN_WORKSPACE_OK) {
      const auto before = read(path);
      String error(nullptr, aven_core_dispose_string);
      char* message = nullptr;
      const auto status = aven_core_workspace_edit_folder_in_window(
          owner.get(), request, space, profile, folder, revision,
          current.rows_revision, operation, value, &message);
      error.reset(message);
      Check(
          status == expected &&
          (expected == AVEN_WORKSPACE_OK ? !error : static_cast<bool>(error)));
      if (expected != AVEN_WORKSPACE_OK)
        Check(read(path) == before && query(request, folder) == current);
      unchanged();
    };
    edit(AVEN_FOLDER_RENAME, " \t ", current.revision, AVEN_WORKSPACE_INVALID);
    edit(AVEN_FOLDER_SET_ICON, "ab", current.revision, AVEN_WORKSPACE_INVALID);
    edit(AVEN_FOLDER_SET_ICON, "", current.revision, AVEN_WORKSPACE_INVALID);
    edit(AVEN_FOLDER_REMOVE_KEEP_PINS, "not-empty", current.revision,
         AVEN_WORKSPACE_INVALID);
    edit(static_cast<AvenCoreFolderEdit>(3), "", current.revision,
         AVEN_WORKSPACE_INVALID);
    edit(AVEN_FOLDER_RENAME, "Renamed", current.revision + 1,
         AVEN_WORKSPACE_INVALID);
    const auto before_scope_refusals = read(path);
    Check(aven_core_workspace_edit_folder_in_window(
              owner.get(), request, space, profile, folder, current.revision,
              current.rows_revision + 1, AVEN_FOLDER_RENAME, "Folder",
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_edit_folder_in_window(
              owner.get(), request, other, website, folder, current.revision,
              current.rows_revision, AVEN_FOLDER_RENAME, "Folder",
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_edit_folder_in_window(
              owner.get(), request, space, website, folder, current.revision,
              current.rows_revision, AVEN_FOLDER_RENAME, "Folder",
              nullptr) == AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_edit_folder_in_window(
              owner.get(), request, space, profile, foreign_folder,
              current.revision, current.rows_revision, AVEN_FOLDER_RENAME,
              "Folder", nullptr) == AVEN_WORKSPACE_INVALID);
    Check(read(path) == before_scope_refusals &&
          query(request, folder) == current);
    const auto original_revision = current.revision;
    const auto original_rows_revision = current.rows_revision;
    edit(AVEN_FOLDER_RENAME, "  Renamed  ", current.revision);
    current = query(request, folder);
    Check(current.rows[0].title == "Renamed" &&
          current.revision != original_revision);
    if (from_child)
      Check(current.rows_revision == original_rows_revision);
    edit(AVEN_FOLDER_RENAME, "Stale", original_revision,
         AVEN_WORKSPACE_INVALID);
    edit(AVEN_FOLDER_SET_ICON, "🧑‍💻", current.revision);
    current = query(request, folder);
    Check(current.rows[0].icon == "🧑‍💻");
    const auto no_op = read(path);
    edit(AVEN_FOLDER_RENAME, "Renamed", current.revision);
    Check(read(path) == no_op && query(request, folder) == current);
    const auto foreign_file =
        (root / (from_child ? "ForeignChild.json" : "ForeignPrimary.json"))
            .string();
    Owner foreign(
        aven_core_workspace_open(foreign_file.c_str(), nullptr, nullptr),
        aven_core_workspace_close);
    Child foreign_child(aven_core_regular_window_open(foreign.get(), nullptr),
                        aven_core_regular_window_close);
    query(foreign_child.get(), folder, space, profile, AVEN_WORKSPACE_INVALID);
    Check(aven_core_workspace_edit_folder_in_window(
              owner.get(), foreign_child.get(), space, profile, folder,
              current.revision, current.rows_revision, AVEN_FOLDER_RENAME,
              "Foreign", nullptr) == AVEN_WORKSPACE_INVALID);
    const auto retired = aven_core_regular_window_open(owner.get(), nullptr);
    Check(retired != nullptr);
    aven_core_regular_window_close(retired);
    query(retired, folder, space, profile, AVEN_WORKSPACE_INVALID);
    current = query(
        request,
        folder);  // Opening/closing a child may update the shared revision.
    for (const auto operation : {AVEN_FOLDER_RENAME, AVEN_FOLDER_SET_ICON,
                                 AVEN_FOLDER_REMOVE_KEEP_PINS}) {
      const auto bytes = read(path);
      const auto backup = path.string() + ".saved";
      std::filesystem::rename(path, backup);
      Check(std::filesystem::create_directory(path));
      const char* value = operation == AVEN_FOLDER_RENAME     ? "Retry"
                          : operation == AVEN_FOLDER_SET_ICON ? "🧪"
                                                              : "";
      Check(aven_core_workspace_edit_folder_in_window(
                owner.get(), request, space, profile, folder, current.revision,
                current.rows_revision, operation, value,
                nullptr) != AVEN_WORKSPACE_OK);
      Check(query(request, folder) == current && read(backup) == bytes);
      unchanged();
      Check(std::filesystem::remove(path));
      std::filesystem::rename(backup, path);
      edit(operation, value, current.revision);
      if (operation != AVEN_FOLDER_REMOVE_KEEP_PINS)
        current = query(request, folder);
    }
    query(request, folder, space, profile, AVEN_WORKSPACE_INVALID);
    Check(query(request, empty).rows[0].title == "Empty");
    const auto final = read(path);
    Check(
        final.find(folder) == std::string::npos &&
        final.find(foreign_folder) != std::string::npos &&
        final.find("Saved home") != std::string::npos &&
        final.find("AQID") != std::string::npos &&
        (final.find(
             R"history("urls":["https://history.invalid/prior","https://folder.invalid/first"])history") !=
             std::string::npos ||
         final.find(
             R"history("urls":["https:\/\/history.invalid\/prior","https:\/\/folder.invalid\/first"])history") !=
             std::string::npos) &&
        final.find("First label") != std::string::npos);
    unchanged();
  }
  std::filesystem::remove_all(root);
}

int main() {
  Check(Resolve(" http://127.0.0.1:8123/first ", AVEN_CORE_PAGE) ==
        "http://127.0.0.1:8123/first");
  Check(Resolve("192.168.0.5", AVEN_CORE_PAGE) == "http://192.168.0.5");
  Check(Resolve("[::1]:8123/first", AVEN_CORE_PAGE) ==
        "http://[::1]:8123/first");
  Resolve("HTTPS://example.org/", AVEN_CORE_PAGE);
  Check(Resolve("native tabs", AVEN_CORE_SEARCH)
            .starts_with("https://duckduckgo.com/"));
  Check(Resolve("caf\xC3\xA9", AVEN_CORE_SEARCH).find("caf%C3%A9") !=
        std::string::npos);

  Resolve("", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("https://user:secret@example.org/", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("javascript:alert(1)", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("chrome://settings/", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("about:blank", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("mailto:test@example.org", AVEN_CORE_INVALID_NAVIGATION);
  Resolve("\xFF", AVEN_CORE_INVALID_NAVIGATION);
  Resolve(nullptr, AVEN_CORE_INVALID_NAVIGATION);

  Check(aven_core_resolve_navigation("example.org", nullptr) == nullptr);
  aven_core_dispose_string(nullptr);
  CheckScopedSplitPolicy();
  CheckTransientGlancePromotion();
  CheckIndependentGlanceSession();
  CheckNewGlanceFromGlance();
  CheckRegularSpaceShortcuts();
  CheckRegularDuplicateTabs();
  CheckRegularBackgroundLinks();
  CheckRegularTabPlacement();
  CheckRendererTabAdoption();
  CheckUnloadedPinReturn();
  CheckRetainedSavedPinClose();
  CheckClearTabEligibility();
  CheckFolderSnapshotAndEdits();
  CheckRequesterScopedTabClose();
  CheckSpaceProfileChange();
  CheckSidebarFavicons();
}
